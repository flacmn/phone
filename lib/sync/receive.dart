/// Receiving albums from desktop flacmn over the home network. The computer serves the albums its user picked to send
/// (docs/receive-from-desktop.md has the protocol); the phone pairs once with a code shown on the computer, then copies
/// each album into its own folder, On My iPhone › flacmn › From flacmn, which the library reads like any other.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../library/custom_tags.dart';
import '../library/labels.dart';
import 'background.dart';

/// A computer running flacmn, found over Bonjour (`_flacmn._tcp`).
/// A phone paired with a player (`GET /phone/phones`): never its token, only an id to unpair it by.
class PairedPhone {
  const PairedPhone({required this.id, required this.device, this.paired, this.you = false});

  factory PairedPhone.fromJson(Map m) => PairedPhone(id: '${m['id']}', device: '${m['device'] ?? 'A phone'}',
      paired: switch (m['paired']) { final num t => DateTime.fromMillisecondsSinceEpoch((t * 1000).round()), _ => null },
      you: m['you'] == true);

  final String id, device;
  final DateTime? paired;
  final bool you;
}

class Computer {
  const Computer({required this.id, required this.name, required this.host, required this.port, this.kind = ''});
  final String id;        // stable across launches (the TXT record's "id"), so pairing is remembered
  final String name;      // as it names itself: "flacmn on Sam's MacBook Air"; shown as [shownName]
  final String host;
  final int port;
  final String kind;      // the TXT record's "kind": "deck" for flacmn deck (since 2026-11-10), "" otherwise

  static Computer fromMap(Map<Object?, Object?> m) => Computer(
      id: m['id'] as String? ?? '${m['host']}:${m['port']}', name: m['name'] as String? ?? 'flacmn',
      host: m['host'] as String, port: m['port'] as int, kind: m['kind'] as String? ?? '');

  /// A computer whose address was typed in (for a Wi-Fi that hides devices from Bonjour). Its pairing is kept by
  /// host, not port: the computer picks a new port each time flacmn opens, and its token stays good on any port.
  factory Computer.typed(String host, int port, {String? name}) =>
      Computer(id: 'addr:$host', name: name ?? '$host:$port', host: host, port: port);

  bool get typed => id.startsWith('addr:');
  String get address => '$host:$port';
}

/// A computer's or a deck's name as the phone shows it: just the machine's ("Sam's MacBook Air", "Sam's flacmn deck
/// pro"; owner, 2026-11-10), without the "flacmn on " desktop flacmn puts before the computer's name, or an older
/// deck's "flacmn deck on ".
String shownName(String name) {
  final m = RegExp(r'^(?:flacmn deck on |flacmn on |albums sent from )(.+)$', caseSensitive: false).firstMatch(name.trim());
  return m == null ? name : m.group(1)!;
}

/// "130.63.220.149:55324" (as flacmn on the computer shows it), also with "http://" in front or "/" behind, or a
/// name such as "alecs-mac.local:55324". Null when it isn't an address and port.
Computer? parseAddress(String text) {
  var t = text.trim();
  t = t.replaceFirst(RegExp(r'^https?://', caseSensitive: false), '');
  t = t.replaceFirst(RegExp(r'/.*$'), '');
  final m = RegExp(r'^([A-Za-z0-9.-]+):(\d{1,5})$').firstMatch(t);
  if (m == null) return null;
  final host = m.group(1)!.toLowerCase(), port = int.parse(m.group(2)!);
  if (port < 1 || port > 65535 || host.startsWith('.') || host.endsWith('.') || host.contains('..')) return null;
  return Computer.typed(host, port);
}

class OfferedFile {
  const OfferedFile(this.path, this.size, {this.sha256});
  final String path;      // inside the album's folder, with forward slashes (may be in a disc subfolder)
  final int size;
  /// The file's SHA-256 (hex), from desktop flacmn since 2026-12-04 ("Checking each file"); null from an older
  /// computer or a deck: then only the size is checked.
  final String? sha256;
}

/// What this phone plays, by codec, as it tells a computer (`plays` in POST /phone/pair and /phone/have, 2026-12-04):
/// an iPhone has no decoder for Ogg Vorbis or Opus, so desktop flacmn converts those to AAC 256 for it; Android's
/// player (Media3) plays them. Monkey's Audio and WavPack neither.
List<String> phonePlays({bool? ios}) => [
      'flac', 'alac', 'aac', 'mp3', 'wav', 'aiff',
      if (!(ios ?? Platform.isIOS)) ...['vorbis', 'opus'],
    ];

/// What this phone is and plays, sent with pairing and with each /phone/have.
Map<String, Object> phoneSays({bool? ios}) => {
      'platform': (ios ?? Platform.isIOS) ? 'ios' : Platform.operatingSystem,
      'plays': phonePlays(ios: ios),
    };

/// An album in the computer's library (`GET /phone/library`), to choose on the phone ("Choosing albums on the phone").
class LibraryAlbum {
  const LibraryAlbum({required this.id, required this.title, required this.artist, this.year = '', this.quality = '',
      this.size = 0, this.cover, this.onPhone = false, this.mixed = false});
  final String id, title, artist, year, quality;
  final int size;           // about, at the size the computer would send it (its Medium)
  final String? cover;      // a path on the computer for a small cover, with the token
  final bool onPhone;       // on the computer's On my phone already
  final bool mixed;

  factory LibraryAlbum.fromJson(Map<Object?, Object?> a) => LibraryAlbum(
      id: '${a['id']}', title: a['title'] as String? ?? '', artist: a['artist'] as String? ?? '',
      year: '${a['year'] ?? ''}', quality: a['quality'] as String? ?? '', size: (a['size'] as num?)?.toInt() ?? 0,
      cover: a['cover'] as String?, onPhone: a['on_phone'] == true, mixed: a['mixed'] == true);
}

/// A file's SHA-256 worked out as its bytes go by (`add`), so a file is checked as it's written, not read again.
class StreamHash {
  StreamHash() {
    _in = sha256.startChunkedConversion(_out);
  }
  final _out = _DigestSink();
  late final ByteConversionSink _in;
  void add(List<int> bytes) => _in.add(bytes);

  /// Every byte of [file] (a ".part" being carried on).
  Future<void> addFile(File file) async {
    await for (final chunk in file.openRead()) {
      add(chunk);
    }
  }
  String close() {
    _in.close();
    return _out.value.toString();
  }
}

class _DigestSink implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}

/// The SHA-256 of each file received with one ("Checking each file"), kept beside them in a hidden
/// `.flacmn-sha256.json` in the album's folder: a file the computer offers again with another hash (its tags fixed
/// in place, the same size) is fetched again, and one received before hashes were sent is left as it is.
class ReceivedHashes {
  ReceivedHashes(this.albumDir);
  final String albumDir;
  static const name = '.flacmn-sha256.json';

  Map<String, String> read() {
    try {
      return Map<String, String>.from(jsonDecode(File(p.join(albumDir, name)).readAsStringSync()) as Map);
    } on Object {
      return {};
    }
  }

  void put(String path, String? hash) {
    final all = read();
    if (hash == null) {
      if (!all.containsKey(path)) return;   // nothing kept for it: no file written for a computer without hashes
      all.remove(path);
    } else {
      all[path] = hash;
    }
    Directory(albumDir).createSync(recursive: true);
    File(p.join(albumDir, name)).writeAsStringSync(jsonEncode(all));
  }
}

/// A song of an album offered by flacmn deck, which lists them so the phone can play the album before it has any of
/// its files (flacmn-pi docs/phone-streaming.md).
class OfferedTrack {
  const OfferedTrack(this.path, this.title, this.dur);
  final String path;      // one of the album's files
  final String title;
  final double dur;
}

class OfferedAlbum {
  const OfferedAlbum({required this.id, required this.artist, required this.title, required this.dir,
      required this.files, this.year = '', this.quality = '', this.format = '', this.colour = '',
      this.tracks = const [], this.label, this.received = false});
  final String id, artist, title;
  final bool received;    // flacmn deck: sent to it (kept on its SD card), not on its drive
  final String dir;       // where it goes, relative to the receiving folder: "Artist/Album"
  final List<OfferedFile> files;
  final String year, quality, format, colour;   // given by flacmn deck, not by desktop flacmn
  final List<OfferedTrack> tracks;              // likewise: the album can be streamed
  final AlbumLabel? label;                      // its source and quality check, when the sender knows them

  int get size => files.fold(0, (s, f) => s + f.size);

  factory OfferedAlbum.fromJson(Map<Object?, Object?> a) => OfferedAlbum(
        id: '${a['id']}', artist: a['artist'] as String? ?? '', title: a['title'] as String? ?? '',
        dir: a['dir'] as String,
        files: [
          for (final f in a['files'] as List)
            OfferedFile((f as Map)['path'] as String, f['size'] as int, sha256: f['sha256'] as String?),
        ],
        year: '${a['year'] ?? ''}', quality: a['quality'] as String? ?? '', format: a['format'] as String? ?? '',
        colour: a['colour'] as String? ?? '',
        tracks: [
          for (final t in a['tracks'] as List? ?? const [])
            OfferedTrack((t as Map)['path'] as String, t['title'] as String? ?? '', (t['dur'] as num?)?.toDouble() ?? 0),
        ],
        label: AlbumLabel.fromOffer(a), received: a['received'] == true);

  Map<String, Object?> toJson() => {
        'id': id, 'artist': artist, 'title': title, 'dir': dir,
        'files': [for (final f in files) {'path': f.path, 'size': f.size, if (f.sha256 != null) 'sha256': f.sha256}],
        'year': year, 'quality': quality, 'format': format, 'colour': colour,
        'tracks': [for (final t in tracks) {'path': t.path, 'title': t.title, 'dur': t.dur}],
        ...?label?.toOffer(),
        if (received) 'received': true,
      };
}

class SyncException implements Exception {
  const SyncException(this.message, {this.unpaired = false, this.status = 0, this.stopped = false,
      this.unreachable = false});
  final String message;
  final bool unreachable; // no way to it connected (flacmn deck off, or not on this Wi-Fi)
  final bool unpaired;    // the computer no longer accepts this phone's token: pair again
  final bool stopped;     // stopped on purpose (Stop, or a song no longer wanted): nothing to say
  final int status;       // the HTTP status, when the computer answered with an error (404: an older computer)
  @override
  String toString() => message;
}

/// A computer's or a Deck's refusal in plain words, not its HTTP code (audit 2026-12-03: "… answered 503").
String answeredWith(String name, int status) {
  final n = shownName(name);
  return switch (status) {
    404 || 405 || 501 => '$n needs updating for this',
    503 => '$n is busy. Try again.',
    507 => 'No room left on $n',
    >= 500 => '$n had a problem. Try again.',
    _ => '$n refused it',
  };
}

/// Why something stopped, in a few plain words for the screen (owner, 2026-12-01: no raw exception text or class
/// names): a [SyncException]'s own message, else what kind of failure it was.
String reasonOf(Object e) {
  if (e is SyncException) return e.message;
  if (e is TimeoutException) return 'timed out';
  if (e is SocketException) return 'no connection';
  if (e is HttpException) return 'connection dropped';
  if (e is FileSystemException) {
    final os = e.osError?.message ?? '';
    return os.isEmpty ? 'file error' : os[0].toLowerCase() + os.substring(1);
  }
  if (e is FormatException) return 'unreadable answer';
  final said = '$e'.replaceFirst(RegExp(r'^[A-Za-z]*(Exception|Error)(: ?)?'), '').trim();
  return said.isEmpty ? 'unknown error' : said;
}

/// A path from the computer, checked before anything is written: relative, no "..", nothing hidden.
String? safeRelative(String path) {
  final parts = path.split('/');
  if (path.isEmpty || path.startsWith('/') || path.contains('\\')) return null;
  for (final part in parts) {
    if (part.isEmpty || part == '.' || part == '..' || part.startsWith('.')) return null;
  }
  return parts.join(p.separator);
}

/// flacmn deck's encrypted port away from home: an address on the internet, and the fingerprint of the player's own
/// certificate (SHA-256 of its DER), given at pairing, which is the only certificate accepted there.
typedef Away = ({String host, int port, String pin});

/// An HTTP client that accepts only the certificate whose SHA-256 is [pin] (no certificate authority: the player
/// made its own).
HttpClient pinnedClient(String pin) {
  final want = pin.toLowerCase();
  return HttpClient(context: SecurityContext(withTrustedRoots: false))
    ..badCertificateCallback = (cert, host, port) => sha256.convert(cert.der).toString() == want;
}

class SyncClient {
  /// To [computer] at its home address, or with [away] to flacmn deck's encrypted port through the home router.
  SyncClient(this.computer, {this.token, HttpClient? http, this.away, Duration? connect})
      : _http = http ?? (away == null ? HttpClient() : pinnedClient(away.pin)) {
    if (connect != null) _http.connectionTimeout = connect;
  }
  final Computer computer;
  final Away? away;
  String? token;
  String? pairedId, pairedName;           // the computer's own id and name, when its pairing answer gives them
  Map<String, Object?>? pairedInfo;       // all of the pairing answer: flacmn deck adds cert_sha256 and away
  final HttpClient _http;

  Uri _uri(String path, [Map<String, String>? query]) => away == null
      ? Uri(scheme: 'http', host: computer.host, port: computer.port, path: path, queryParameters: query)
      : Uri(scheme: 'https', host: away!.host, port: away!.port, path: path, queryParameters: query);

  Future<HttpClientResponse> _send(String method, Uri uri, {Object? json}) async {
    final req = await _http.openUrl(method, uri).timeout(const Duration(seconds: 10));
    if (token != null) req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    if (json != null) {
      final body = utf8.encode(jsonEncode(json));
      req.headers.contentType = ContentType.json;
      req.contentLength = body.length;    // not chunked: flacmn deck's server (Python's) reads by length only
      req.add(body);
    }
    final res = await req.close();
    if (res.statusCode == 401 || res.statusCode == 403) {
      await res.drain<void>();
      throw SyncException(token == null ? 'That code wasn\'t right' : 'Pair with ${shownName(computer.name)} again',
          unpaired: true);
    }
    if (res.statusCode == 429) {           // flacmn deck, after 5 wrong pairing codes, says when to try again
      final wait = retryAfter(res.headers.value('retry-after'));
      await res.drain<void>();
      final again = 'Try again in ${waitWords(wait)}.';
      throw SyncException(token == null ? 'Too many wrong codes. $again' : '${shownName(computer.name)} asked to wait. $again',
          status: 429);
    }
    if (res.statusCode != 200 && res.statusCode != 206) {
      await res.drain<void>();
      throw SyncException(answeredWith(computer.name, res.statusCode), status: res.statusCode);
    }
    return res;
  }

  /// [call], or null when the computer is older and doesn't have that part of the protocol (404), or is flacmn deck,
  /// which doesn't take PUT at all (501).
  static Future<T?> optional<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on SyncException catch (e) {
      if (e.status == 404 || e.status == 405 || e.status == 501) return null;
      rethrow;
    }
  }

  Future<Object?> _json(HttpClientResponse res) async => jsonDecode(await utf8.decodeStream(res));

  /// Swap the code the computer shows for a token, kept for next time.
  Future<String> pair(String code, String device, {Map<String, Object>? says}) async {
    token = null;
    final j = await _json(await _send('POST', _uri('/phone/pair'),
        json: {'code': code.trim(), 'device': device, ...says ?? phoneSays()})) as Map;
    pairedId = j['id'] as String?;
    pairedName = j['name'] as String?;
    pairedInfo = Map<String, Object?>.from(j);
    return token = j['token'] as String;
  }

  /// flacmn deck's id, name, certificate and how it can be reached away from home (`GET /phone/info`), or null
  /// from a computer without it.
  Future<Map<String, Object?>?> info() => optional(() async =>
      Map<String, Object?>.from(await _json(await _send('GET', _uri('/phone/info'))) as Map));

  /// flacmn deck's remote (flacmn-pi docs/phone-remote.md): what its player is doing, or, with [command] ({"do": …}),
  /// what it's doing once that's done.
  Future<Map<String, Object?>> remote([Map<String, Object?>? command]) async => Map<String, Object?>.from(
      await _json(await _send(command == null ? 'GET' : 'POST', _uri('/phone/remote'), json: command)) as Map);

  /// Folders under From flacmn the computer says to take off the phone, from the last [albums] call
  /// (docs/receive-from-desktop.md, "Keeping the phone in step").
  List<String> removals = [];

  /// The computer was still getting albums ready (converting) at the last [albums] call: ask again in a moment.
  bool preparing = false;

  /// The custom tag categories made on the computer, from the last [albums] call; null from one that sends none
  /// (docs/receive-from-desktop.md, "Custom tags").
  List<CustomTag>? customTags;

  Future<List<OfferedAlbum>> albums() async {
    final j = await _json(await _send('GET', _uri('/phone/albums'))) as Map;
    removals = [for (final d in j['remove'] as List? ?? const []) '$d'];
    preparing = j['preparing'] == true;
    customTags = j.containsKey('custom_tags') ? CustomTag.list(j['custom_tags']) : null;
    return [for (final a in j['albums'] as List) OfferedAlbum.fromJson(a as Map)];
  }

  /// Bytes of [album] already in [into] (whole files only), so a second send skips what's there.
  static int present(OfferedAlbum album, String into) {
    final dir = safeRelative(album.dir);
    if (dir == null) return 0;
    final hashes = ReceivedHashes(p.join(into, dir)).read();
    var n = 0;
    for (final f in album.files) {
      final rel = safeRelative(f.path);
      if (rel == null) continue;
      final file = File(p.join(into, dir, rel));
      if (file.existsSync() && file.lengthSync() == f.size && sameHash(hashes[f.path], f.sha256)) n += f.size;
    }
    return n;
  }

  /// A file here is the one offered: the hash kept when it arrived is the one offered now. One received without a
  /// hash (from before 2026-12-04, or a deck) is taken at its size, and isn't read again to hash it.
  static bool sameHash(String? kept, String? offered) => kept == null || offered == null || kept == offered;

  /// Copy [album] into [into]/its dir, up to [parallel] files at once. Each file is written beside its place under a
  /// hidden ".part" name and renamed when complete, so the library never sees half a file; files already there at full
  /// size are skipped, and a ".part" left by a copy that was cut off is carried on from where it stopped (a Range
  /// request; an older computer that sends the whole file again is fine too).
  Future<void> download(OfferedAlbum album, String into,
      {void Function(int done, int total)? progress, bool Function()? cancelled, int parallel = 3}) async {
    final dir = safeRelative(album.dir);
    if (dir == null) throw SyncException('Skipped: unsafe name ${album.dir}');
    final files = <(OfferedFile, File)>[];
    for (final f in album.files) {
      final rel = safeRelative(f.path);
      if (rel == null) throw SyncException('Skipped: unsafe name ${f.path}');
      files.add((f, File(p.join(into, dir, rel))));
    }
    final bg = background;
    if (bg != null) {                           // iOS fetches them all, also with the app suspended
      await bg.queue(jobs(album, into), label: computer.name);
      parallel = files.length;                  // each waited for at once, so each reports as it comes
    }
    final total = album.size;
    final got = <String, int>{};                // bytes of each file so far
    void report() => progress?.call(got.values.fold(0, (s, n) => s + n), total);
    var next = 0;
    Future<void> worker() async {
      while (next < files.length) {
        final (f, dest) = files[next++];
        await _fetch(album, f, dest, (n) {
          got[f.path] = n;
          report();
        }, cancelled, whole: true);
      }
    }
    await Future.wait([for (var i = 0; i < parallel; i++) worker()]);
    labelled(album, into);
  }

  /// Keep what the sender says about [album] (its source, its quality check) beside its files in [into], once it's
  /// there: labels.dart.
  static void labelled(OfferedAlbum album, String into) {
    final dir = safeRelative(album.dir);
    if (dir != null) AlbumLabels.write(p.join(into, dir), album.label);
  }

  /// Fetch one of [album]'s files to [dest] as [download] does (a hidden ".part" beside it, renamed when whole).
  /// [format]: a smaller copy flacmn deck makes first (Streaming quality; its info's `formats`), whose size isn't
  /// known until it answers.
  Future<void> fetch(OfferedAlbum album, OfferedFile f, File dest,
          {void Function(int)? progress, String? format, bool Function()? cancelled}) =>
      _fetch(album, f, dest, progress ?? (_) {}, cancelled, format: format);

  /// [whole]: a copy, not a song streamed (which plays from its part as it grows): iOS's background downloader may
  /// fetch it ([background]).
  Future<void> _fetch(OfferedAlbum album, OfferedFile f, File dest, void Function(int) progress,
      bool Function()? cancelled, {String? format, bool whole = false}) async {
    if (format != null) return _fetchCopy(album, f, dest, format, progress, cancelled);
    // the album's folder, for the hashes kept beside its files (the file may be in a disc folder)
    final rel = safeRelative(f.path), albumDir = rel == null ? dest.parent.path
        : dest.path.substring(0, dest.path.length - rel.length - 1);
    final kept = ReceivedHashes(albumDir);
    if (dest.existsSync() && dest.lengthSync() == f.size && sameHash(kept.read()[f.path], f.sha256)) {
      return progress(f.size);
    }
    // checked by its SHA-256 as it's written; a copy that doesn't match is fetched again once, from the start
    for (var attempt = 1;; attempt++) {
      final got = await _fetchOnce(album, f, dest, progress, cancelled, whole: whole);
      if (f.sha256 == null || got == f.sha256) {
        kept.put(f.path, f.sha256);
        return;
      }
      final part = partOf(dest);
      if (part.existsSync()) part.deleteSync();
      if (attempt >= 2) {
        throw SyncException('${p.basename(f.path)} arrived damaged twice. Receive again to retry.');
      }
      progress(0);
    }
  }

  /// One fetch of [f] into its ".part" (carrying on from what's there), renamed to [dest] only when it's whole and,
  /// when the computer gave one, its SHA-256 matches. The hash of what was received.
  Future<String> _fetchOnce(OfferedAlbum album, OfferedFile f, File dest, void Function(int) progress,
      bool Function()? cancelled, {bool whole = false}) async {
    dest.parent.createSync(recursive: true);
    final part = partOf(dest);
    final hash = StreamHash();
    var from = part.existsSync() ? part.lengthSync() : 0;
    if (from > f.size) from = 0;                // not this file's start: begin again
    if (from == f.size) {
      if (f.sha256 != null) await hash.addFile(part);
      final digest = f.sha256 == null ? '' : hash.close();
      if (f.sha256 == null || digest == f.sha256) part.renameSync(dest.path);
      progress(f.size);
      return digest;
    }
    if (background != null && whole) {
      await _fetchInBackground(background!, album, f, part, from, progress, cancelled);
      return _fetchOnce(album, f, dest, progress, cancelled);   // the part is whole now: checked and renamed there
    }
    final req = await _http.openUrl('GET', _uri('/phone/file', {'album': album.id, 'path': f.path}))
        .timeout(const Duration(seconds: 10));
    if (token != null) req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    if (from > 0) req.headers.set(HttpHeaders.rangeHeader, 'bytes=$from-');
    final res = await _answer(req, answerWait);
    if (res.statusCode == 401 || res.statusCode == 403) {
      await res.drain<void>();
      throw SyncException('Pair with ${shownName(computer.name)} again', unpaired: true);
    }
    if (res.statusCode != 200 && res.statusCode != 206) throw await _refused(res, f);
    if (res.statusCode == 200) from = 0;        // the whole file again
    if (from > 0 && f.sha256 != null) await hash.addFile(part);   // the part already here: its bytes first
    final sink = part.openWrite(mode: from > 0 ? FileMode.append : FileMode.write);
    var got = from;
    progress(got);
    try {
      await for (final chunk in _flowing(res)) {
        if (cancelled?.call() ?? false) throw const SyncException('Stopped', stopped: true);
        sink.add(chunk);
        if (f.sha256 != null) hash.add(chunk);
        got += chunk.length;
        progress(got);
      }
    } finally {
      await sink.close();
    }
    if (got != f.size) {
      if (got > f.size) part.deleteSync();      // not what was listed: start over next time
      throw SyncException('${p.basename(f.path)} cut off. Resumes when flacmn is open.');
    }
    final digest = f.sha256 == null ? '' : hash.close();
    if (f.sha256 == null || digest == f.sha256) part.renameSync(dest.path);
    return digest;
  }

  /// The background downloader, set at start on iOS (Collection), where copies go through it; null elsewhere.
  static BackgroundCopy? background;

  CopyJob _job(OfferedAlbum album, OfferedFile f, File part, int from) => CopyJob(
      part: part.path, url: _uri('/phone/file', {'album': album.id, 'path': f.path}), from: from, pin: away?.pin,
      headers: {if (token != null) HttpHeaders.authorizationHeader: 'Bearer $token'});

  /// [album]'s files not yet here whole, as jobs for the background downloader: each carrying on from its part.
  List<CopyJob> jobs(OfferedAlbum album, String into) {
    final dir = safeRelative(album.dir);
    if (dir == null) return const [];
    final kept = ReceivedHashes(p.join(into, dir)).read();
    return [
      for (final f in album.files)
        if (safeRelative(f.path) case final rel?)
          if (File(p.join(into, dir, rel)) case final dest
              when !(dest.existsSync() && dest.lengthSync() == f.size && sameHash(kept[f.path], f.sha256)))
            if (partOf(dest) case final part)
              if ((part.existsSync() ? part.lengthSync() : 0) case final from when from < f.size)
                _job(album, f, part, from),
    ];
  }

  Future<void> _fetchInBackground(BackgroundCopy bg, OfferedAlbum album, OfferedFile f, File part, int from,
      void Function(int) progress, bool Function()? cancelled) async {
    progress(from);
    try {
      await bg.fetch(_job(album, f, part, from), progress: progress, cancelled: cancelled, label: computer.name);
    } on CopyFailed catch (e) {
      if (e.cancelled && (cancelled?.call() ?? false)) throw const SyncException('Stopped', stopped: true);
      if (e.status == 401 || e.status == 403) {
        throw SyncException('Pair with ${shownName(computer.name)} again', unpaired: true);
      }
      if (e.status != null) throw _refusal(e.status!, f);
      throw SyncException('${p.basename(f.path)} cut off. Resumes when flacmn is open.');
    }
    final got = part.existsSync() ? part.lengthSync() : 0;
    if (got != f.size) {
      if (got > f.size) part.deleteSync();
      throw SyncException('${p.basename(f.path)} cut off. Resumes when flacmn is open.');
    }
  }

  Future<void> _fetchCopy(OfferedAlbum album, OfferedFile f, File dest, String format, void Function(int) progress,
      bool Function()? cancelled) async {
    if (dest.existsSync()) return;
    dest.parent.createSync(recursive: true);
    final part = partOf(dest);
    var from = part.existsSync() ? part.lengthSync() : 0;
    final req = await _http.openUrl('GET', _uri('/phone/file', {'album': album.id, 'path': f.path, 'format': format}))
        .timeout(const Duration(seconds: 10));
    if (token != null) req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    if (from > 0) req.headers.set(HttpHeaders.rangeHeader, 'bytes=$from-');
    final res = await _answer(req, copyWait);   // the player converts the song before it answers
    if (res.statusCode == 401 || res.statusCode == 403) {
      await res.drain<void>();
      throw SyncException('Pair with ${shownName(computer.name)} again', unpaired: true);
    }
    if (res.statusCode == 416) {            // the part is the whole copy already
      await res.drain<void>();
      part.renameSync(dest.path);
      return;
    }
    if (res.statusCode != 200 && res.statusCode != 206) throw await _refused(res, f);
    if (res.statusCode == 200) from = 0;
    final range = res.headers.value(HttpHeaders.contentRangeHeader);
    final size = range != null ? int.tryParse(range.split('/').last) ?? -1 : res.contentLength;
    final sink = part.openWrite(mode: from > 0 ? FileMode.append : FileMode.write);
    var got = from;
    try {
      await for (final chunk in _flowing(res)) {
        if (cancelled?.call() ?? false) throw const SyncException('Stopped', stopped: true);
        sink.add(chunk);
        got += chunk.length;
        progress(got);
      }
    } finally {
      await sink.close();
    }
    if (size >= 0 && got != size) {
      if (got > size) part.deleteSync();
      throw SyncException('${p.basename(f.path)} cut off. Resumes when flacmn is open.');
    }
    part.renameSync(dest.path);
  }

  /// Tell the computer what From flacmn holds, and the albums taken off on the phone (`POST /phone/have`).
  Future<void> have(List<({String dir, int size})> albums, {List<String> removed = const [],
      Map<String, Object>? says}) async =>
      await optional(() async => (await _send('POST', _uri('/phone/have'), json: {
            'albums': [for (final a in albums) {'dir': a.dir, 'size': a.size}],
            if (removed.isNotEmpty) 'removed': removed,
            ...says ?? phoneSays(),         // what it plays: a computer that hadn't heard converts for it from then on
          })).drain<void>());

  /// One page of the computer's library (`GET /phone/library`, "Choosing albums on the phone"), or null from a
  /// computer without it (older, or a deck).
  Future<({List<LibraryAlbum> albums, int total})?> library({int offset = 0, int limit = 500}) =>
      optional(() async {
        final j = await _json(await _send('GET', _uri('/phone/library', {'offset': '$offset', 'limit': '$limit'})))
            as Map;
        return (
          albums: [for (final a in j['albums'] as List) LibraryAlbum.fromJson(a as Map)],
          total: (j['total'] as num?)?.toInt() ?? 0,
        );
      });

  /// The whole library, a page at a time.
  Future<List<LibraryAlbum>?> wholeLibrary({int page = 500}) async {
    final out = <LibraryAlbum>[];
    while (true) {
      final got = await library(offset: out.length, limit: page);
      if (got == null) return out.isEmpty ? null : out;
      out.addAll(got.albums);
      if (got.albums.isEmpty || out.length >= got.total) return out;
    }
  }

  /// Ask the computer for these albums of its library (`POST /phone/want`): it puts them on its On my phone, at the
  /// size it would choose, and gets them ready. How many it took.
  Future<int> want(List<String> ids) async {
    final j = await _json(await _send('POST', _uri('/phone/want'), json: {'albums': ids})) as Map;
    return (j['added'] as num?)?.toInt() ?? 0;
  }

  /// A library album's small cover ([LibraryAlbum.cover]), or null.
  Future<List<int>?> cover(String path) async {
    try {
      final uri = Uri.parse(path);
      final res = await _send('GET', _uri(uri.path, uri.queryParameters));
      final body = <int>[];
      await for (final chunk in res) {
        body.addAll(chunk);
      }
      return body;
    } on Object {
      return null;
    }
  }

  /// Send plays of songs from From flacmn (`POST /phone/plays`). The number the computer hadn't had, or null when it
  /// doesn't take plays.
  Future<int?> plays(List<Map<String, Object>> plays) => optional(() async =>
      ((await _json(await _send('POST', _uri('/phone/plays'), json: {'plays': plays}))) as Map)['added'] as int? ?? 0);

  /// Send this phone's playlists (`PUT /phone/playlists`) and get the computer's after the merge, or null when it
  /// doesn't sync playlists.
  Future<List<Map<String, Object?>>?> playlists(List<Map<String, Object?>> mine) => optional(() async {
        final j = await _json(await _send('PUT', _uri('/phone/playlists'), json: {'playlists': mine})) as Map;
        return [for (final pl in j['playlists'] as List) Map<String, Object?>.from(pl as Map)];
      });

  /// The phones paired with flacmn deck or a flacmn server (`GET /phone/phones`), this one marked `you`; null from an
  /// older player.
  Future<List<PairedPhone>?> phones() => optional(() async {
        final j = await _json(await _send('GET', _uri('/phone/phones'))) as Map;
        return [for (final x in j['phones'] as List) PairedPhone.fromJson(x as Map)];
      });

  /// Unpair a phone from the player (`DELETE /phone/phones?id=`), a lost one; with no [id] this phone itself
  /// (`DELETE /phone/pair`), as it forgets the player. False from an older player.
  Future<bool> unpair([String? id]) async =>
      await optional(() async {
        await (await _send('DELETE', id == null ? _uri('/phone/pair') : _uri('/phone/phones', {'id': id})))
            .drain<void>();
        return true;
      }) ??
      false;

  /// The listening matrix desktop flacmn builds (`GET /phone/matrix`), gzipped as it keeps it, with its ETag. Null
  /// when it hasn't changed since [etag] (304), or the computer has none (404) or doesn't serve one.
  Future<({List<int> body, String etag})?> matrix({String? etag}) async {
    final req = await _http.openUrl('GET', _uri('/phone/matrix')).timeout(const Duration(seconds: 10));
    if (token != null) req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    if (etag != null && etag.isNotEmpty) req.headers.set(HttpHeaders.ifNoneMatchHeader, etag);
    final res = await req.close();
    if (res.statusCode != 200) {
      await res.drain<void>();
      if (res.statusCode == 401 || res.statusCode == 403) {
        throw SyncException('Pair with ${shownName(computer.name)} again', unpaired: true);
      }
      return null;
    }
    final body = <int>[];
    await for (final chunk in res) {
      body.addAll(chunk);
    }
    return (body: body, etag: res.headers.value(HttpHeaders.etagHeader) ?? '');
  }

  void close() => _http.close(force: true);

  /// A file the computer wouldn't send, said plainly. 404: flacmn deck no longer has it, which is how a deck whose
  /// music drive came unplugged answers (owner, 2026-11-02: the deck listed no albums, the phone kept its list, and
  /// every song tapped said only "answered 404").
  Future<SyncException> _refused(HttpClientResponse res, OfferedFile f) async {
    await res.drain<void>();
    return _refusal(res.statusCode, f);
  }

  SyncException _refusal(int status, OfferedFile f) => SyncException(status == 404
      ? '${shownName(computer.name)} doesn\'t have ${p.basenameWithoutExtension(f.path)} any more. If its music drive came '
          'unplugged, plug it back in, then pull down on Albums to read it again.'
      : answeredWith(computer.name, status), status: status);

  /// How long a file's answer may take to start: a song as it is, and a smaller copy, which flacmn deck makes first
  /// (about 20 s for an AAC copy of a song on the Pi, measured 2026-10-31). And how long it may then stop for.
  static var answerWait = const Duration(seconds: 20), copyWait = const Duration(seconds: 120),
      stallWait = const Duration(seconds: 20);       // shorter in tests

  /// A file's answer, or a [SyncException] once [wait] has gone by without one. Without a limit a player that
  /// stopped answering (busy, or dropped off the Wi-Fi mid-request) left the song waiting for it for good: the app
  /// looked frozen on Next or a new song, and Download never ended. The ".part" is kept, so it carries on next time.
  // ---- sending albums to flacmn deck's SD card (flacmn-pi docs/receive-albums.md; home port only)

  /// What flacmn deck already has of [album] ("Artist/Album"): each file's path inside it and its size.
  Future<Map<String, int>> deckHas(String album) async {
    final j = await _json(await _send('GET', _uri('/phone/receive', {'album': album}))) as Map;
    return {
      for (final e in (j['files'] as Map? ?? const {}).entries)
        if (e.value is num) '${e.key}': (e.value as num).toInt(),
    };
  }

  /// Send [file] to flacmn deck as [path] inside [album], its length given: the deck's server (Python's) doesn't
  /// read chunked bodies. False when the deck had it already (same size). Throws [SyncException] with the deck's own
  /// sentence (`error`) when it refuses it. Each on a connection of its own: the deck answers a refusal before
  /// reading the body and then closes the connection, so one isn't used again after it.
  Future<bool> sendFile(String album, String path, File file,
      {void Function(int sent)? progress, bool Function()? cancelled}) async {
    final size = await file.length();
    final req = await _http.openUrl('PUT', _uri('/phone/receive', {'album': album, 'path': path}))
        .timeout(const Duration(seconds: 10));
    if (token != null) req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    req
      ..persistentConnection = false
      ..headers.contentType = ContentType.binary
      ..contentLength = size;
    var sent = 0;
    HttpClientResponse? res;
    try {
      await req.addStream(file.openRead().map((chunk) {
        if (cancelled?.call() ?? false) throw const SyncException('Stopped', stopped: true);
        sent += chunk.length;
        progress?.call(sent);
        return chunk;
      }));
      res = await _answer(req, answerWait);
    } on SyncException {
      rethrow;
    } on Exception {
      // the deck answered before the body was all sent (a refusal) and closed the connection: read its answer
      res = await req.done.timeout(answerWait, onTimeout: () => throw SyncException('${shownName(computer.name)} didn\'t take '
          '${p.basename(path)}'));
    }
    final body = await utf8.decodeStream(res).catchError((Object _) => '');
    Map<Object?, Object?> j;
    try {
      j = jsonDecode(body) as Map;
    } on Object {
      j = const {};
    }
    final name = p.basename(path), why = j['error'] is String ? '${j['error']}' : null;
    switch (res.statusCode) {
      case 200 || 201:
        return j['have'] != true;
      case 401:
        throw SyncException('Pair with ${shownName(computer.name)} again', unpaired: true);
      case 409:
        throw SyncException('Different $name already on ${shownName(computer.name)}${why == null ? '' : ' ($why)'}. '
            'Delete the album there first.', status: 409);
      case 507:
        final free = (j['free'] as num?)?.toInt();
        throw SyncException('Not enough room on ${shownName(computer.name)}'
            '${free == null ? '' : ': ${(free / 1e9).toStringAsFixed(1)} GB free'}.', status: 507);
      case 415:
        return false;                       // a kind of file the deck doesn't keep: left out
      default:
        throw SyncException('${shownName(computer.name)} didn\'t take $name: ${why ?? answeredWith(computer.name, res.statusCode)}',
            status: res.statusCode);
    }
  }

  /// [album] is all there: the deck reads it into its library.
  Future<void> deckDone(String album) async =>
      (await _send('POST', _uri('/phone/receive/done'), json: {'album': album})).drain<void>();

  Future<HttpClientResponse> _answer(HttpClientRequest req, Duration wait) => req.close().timeout(wait,
      onTimeout: () => throw SyncException('${shownName(computer.name)} didn\'t answer in time; trying again'));

  /// [res]'s bytes, or a [SyncException] once none have come for [stallWait].
  Stream<List<int>> _flowing(HttpClientResponse res) => res.timeout(stallWait, onTimeout: (sink) {
        sink
          ..addError(SyncException('${shownName(computer.name)} stopped sending. Resumes when flacmn is open.'))
          ..close();
      });
}

/// The tokens from pairing, one per computer, in a small JSON file in Application Support.
class Pairings {
  Pairings(this.file);
  final String file;

  Map<String, String> _read() {
    try {
      return Map<String, String>.from(jsonDecode(File(file).readAsStringSync()) as Map);
    } on FileSystemException {
      return {};
    } on FormatException {
      return {};
    }
  }

  String? token(String computerId) => _read()[computerId];

  /// The computers paired with, by id (a computer may be kept under two: the one it was found by and its own).
  Iterable<String> get ids => _read().keys;

  /// Forget [token] under every id it's kept by.
  void forgetToken(String token) {
    for (final e in _read().entries) {
      if (e.value == token) save(e.key, null);
    }
  }

  void save(String computerId, String? token) {
    final all = _read();
    if (token == null) {
      all.remove(computerId);
    } else {
      all[computerId] = token;
    }
    Directory(p.dirname(file)).createSync(recursive: true);
    File(file).writeAsStringSync(jsonEncode(all));
  }
}

/// Computers added by typing their address, remembered by host (the newest port wins) in a small JSON file in
/// Application Support, so they're offered again next time beside the ones Bonjour finds.
class TypedComputers {
  TypedComputers(this.file);
  final String file;

  List<Computer> read() {
    try {
      return [
        for (final m in jsonDecode(File(file).readAsStringSync()) as List)
          Computer.typed((m as Map)['host'] as String, m['port'] as int, name: m['name'] as String?),
      ];
    } on FileSystemException {
      return [];
    } on FormatException {
      return [];
    }
  }

  void save(Computer k) => _write([...read().where((x) => x.host != k.host), k]);

  void forget(Computer k) => _write(read().where((x) => x.host != k.host).toList());

  void _write(List<Computer> all) {
    Directory(p.dirname(file)).createSync(recursive: true);
    File(file).writeAsStringSync(jsonEncode([
      for (final k in all) {'host': k.host, 'port': k.port, if (k.name != k.address) 'name': k.name},
    ]));
  }
}

/// Where a file being fetched to [dest] arrives: a hidden ".part" beside it, renamed to [dest] when whole.
File partOf(File dest) => File(p.join(dest.parent.path, '.${p.basename(dest.path)}.part'));

/// A Retry-After header (seconds, or an HTTP date) as a wait; a minute when it's missing or unreadable.
Duration retryAfter(String? header, {DateTime? now}) {
  final v = header?.trim() ?? '';
  final secs = int.tryParse(v);
  if (secs != null) return Duration(seconds: secs < 0 ? 0 : secs);
  try {
    final at = HttpDate.parse(v);
    final d = at.difference(now ?? DateTime.now());
    return d.isNegative ? Duration.zero : d;
  } on FormatException {
    return const Duration(minutes: 1);
  } on HttpException {
    return const Duration(minutes: 1);
  }
}

/// A wait in plain words, rounded up: "a minute", "5 minutes", "2 hours".
String waitWords(Duration d) {
  final m = (d.inSeconds / 60).ceil();
  if (m <= 1) return 'a minute';
  if (m < 120) return '$m minutes';
  return '${(m / 60).ceil()} hours';
}
