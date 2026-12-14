/// Streaming from flacmn deck (the Pi; flacmn-pi docs/phone-streaming.md, "The phone side"). A paired player
/// offers every album on its drive with its songs listed, so they join the phone's library, marked as on the player,
/// and play straight away. iOS's engine plays local files, so a song is fetched into a cache in Application Support
/// just before it plays (the one playing first, then the next ones while it plays); the queue, playlists, play counts
/// and gapless playback work as for the phone's own songs. The album lists are kept (players.json), so the app opens
/// without waiting for the network. The cache is capped, the songs used longest ago going first.
///
/// Away from home (flacmn-pi docs/phone-streaming.md, "Away from home"; no server of any kind) the phone goes straight
/// to the player through the home router: its encrypted port at the home's internet address (or its IPv6 address),
/// accepting only the certificate the player gave at pairing. What the player says about reaching it ([info]: its
/// certificate, the address, the owner's explanation) is learned at home and kept.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../library/labels.dart';
import '../library/library.dart';
import '../library/rules.dart';
import 'receive.dart';

/// Streaming quality, the most a song is streamed at (Settings): the player sends a smaller copy of songs above it,
/// made with ffmpeg as they're asked for (flacmn-pi docs/phone-streaming.md). Songs already at or below it come as
/// they are.
enum StreamQuality {
  original('Original', 'As the file'),
  cd('CD quality', 'FLAC 16 bit 44.1 kHz at most'),
  aac256('AAC 256 kbps', 'Away: 2 MB/min'),
  aac128('AAC 128 kbps', 'Away: 1 MB/min');

  const StreamQuality(this.label, this.detail);
  final String label, detail;

  /// The copy to ask for, for an album of this quality ("lossless", "hires", "lossy"), or null for the file itself.
  /// At [home] AAC gives way to CD quality: the deck's Wi-Fi brings a FLAC as fast as it plays many times over, and
  /// AAC saves nothing there (measured 2026-10-31). Away, a deck that lists it sends AAC as ADTS while it makes it
  /// ([Streamer] asks for "aac256-adts"): see [asked].
  String? copyFor(String quality, {bool home = false}) => switch (this) {
        original => null,
        cd => quality == 'hires' ? 'cd' : null,
        aac256 || aac128 when home => quality == 'hires' ? 'cd' : null,
        aac256 || aac128 => quality == 'lossy' ? null : name,
      };

  static StreamQuality parse(Object? s) => values.firstWhere((q) => q.name == s, orElse: () => original);

  /// The format to put in `format=` for copy [c] ([copyFor]), given the player's `formats`: AAC as ADTS where the
  /// player sends it as it's made (flacmn-pi since 2026-11-10: it plays within a second, where the .m4a, made whole
  /// first, took 12 to 15 s on a Pi 4 for a 5-minute song), else as it's named; null when the player can't make it.
  static String? asked(String? c, Object? formats) {
    if (c == null || formats is! List) return null;
    if (c.startsWith('aac') && formats.contains('$c-adts')) return '$c-adts';
    return formats.contains(c) ? c : null;
  }
}

/// Whether a computer's `/phone/info` (or pairing answer) is flacmn deck's: the deck's has its certificate, the way
/// in from away, the copies it makes or whether it takes albums (flacmn-pi `phone.py`, `info`); desktop flacmn has
/// no `/phone/info` at all (null).
bool isDeckInfo(Map<String, Object?>? info) =>
    info != null && const ['receive', 'formats', 'away', 'cert_sha256'].any(info.containsKey);

/// Where one of the cache's files comes from.
typedef StreamedFile = ({String player, OfferedAlbum album, OfferedFile file});

class Streamer {
  Streamer(this.dir, {required this.token, this.cap = 2 * 1024 * 1024 * 1024, this.http});
  final String dir;                                 // the cache: Application Support/stream
  final String? Function(String playerId) token;    // from pairing (pairings.json)
  int cap;                                          // bytes of songs kept (Settings › Streaming cache)
  final HttpClient Function()? http;                // tests' stand-in
  void Function(bool busy)? onBusy;                 // fetching started (true) or all done (false): iOS background time
  void Function(String path)? onArriving;           // a song's start is here: it can play while the rest comes

  final _players = <String, ({Computer computer, List<OfferedAlbum> albums})>{};
  final _where = <String, StreamedFile>{};          // a cached file's path -> where it comes from
  final _albums = <String, ({String player, OfferedAlbum album})>{};     // a streamed album's folder -> its source
  final _fetching = <String, Future<void>>{};
  final _jobs = <String, _Job>{};                   // the fetches under way, to stop those no longer wanted ([only])
  final _traces = <String, String>{};               // album as offered ("Artist/Album") -> the scope's colour, read here
  final _info = <String, Map<String, Object?>>{};   // player -> its /phone/info: cert_sha256, away {status, public, …}
  final _last = <String, Away?>{};                  // player -> the way that reached it last (null: at home)
  final _down = <String, DateTime>{};               // player -> when no way to it connected, until one does
  StreamQuality _quality = StreamQuality.original;

  /// Told when a player goes out of reach or answers again ([isDown]): the lists leave its albums out meanwhile.
  void Function()? onReach;

  void _up(String id) {
    if (_down.remove(id) != null) onReach?.call();
  }

  /// The cache sizes offered in Settings, in GB.
  static const caps = [1, 2, 5, 10, 20];

  int get capGB => (cap / (1 << 30)).round();
  set capGB(int gb) {
    cap = gb * (1 << 30);
    _save();
  }

  /// Whether a player was last reached at home (on its Wi-Fi): songs are fetched further ahead then, so the queue
  /// keeps playing after leaving home.
  bool get atHome => _last.entries.any((e) => e.value == null && _players.containsKey(e.key));

  StreamQuality get quality => _quality;
  set quality(StreamQuality q) {
    _quality = q;
    _save();
  }

  String get _file => p.join(dir, 'players.json');

  /// The players and their albums as last seen.
  void load() {
    try {
      final j = jsonDecode(File(_file).readAsStringSync()) as Map;
      for (final pl in j['players'] as List) {
        final k = (pl as Map)['computer'] as Map;
        final computer = Computer(id: k['id'] as String, name: k['name'] as String, host: k['host'] as String,
            port: k['port'] as int);
        _players[computer.id] =
            (computer: computer, albums: [for (final a in pl['albums'] as List) OfferedAlbum.fromJson(a as Map)]);
      }
      for (final e in (j['traces'] as Map? ?? const {}).entries) {
        _traces[_traceKey('${e.key}')] = '${e.value}';
      }
      _quality = StreamQuality.parse(j['quality']);
      if (j['cache'] case final num gb when caps.contains(gb.toInt())) cap = gb.toInt() * (1 << 30);
      for (final e in (j['info'] as Map? ?? const {}).entries) {
        _info['${e.key}'] = Map<String, Object?>.from(e.value as Map);
      }
    } on Object {
      // none yet, or unreadable: the players fill it again when next seen
    }
  }

  void saveTraces() => _save();

  /// The scope's colour read from streamed album [albumDir]'s cover, "" when it has none, null before it's been read.
  String? traceOf(String albumDir) => _traces[_traceKey(albumDir)];

  void setTrace(String albumDir, String trace) => _traces[_traceKey(albumDir)] = trace;

  /// A streamed album's colour is kept by the album's folder as the player offers it ("Artist/Album"), not by where
  /// it's cached: iOS moves the app's folder when the app is installed again (each build), and the player's id may
  /// change with the way it was found, so a colour kept by its full path was lost and the album showed purple until
  /// its cover was read again. Colours kept the old way (`…/stream/<player>/Artist/Album`) are read the new way.
  String _traceKey(String albumDir) {
    final rel = _albums[albumDir]?.album.dir;
    if (rel != null || !p.isAbsolute(albumDir)) return rel ?? albumDir;
    final parts = p.split(albumDir), at = parts.indexOf('stream');
    return at >= 0 && at + 2 < parts.length ? p.joinAll(parts.sublist(at + 2)).replaceAll(p.separator, '/') : albumDir;
  }

  void _save() {
    Directory(dir).createSync(recursive: true);
    final tmp = File('$_file.tmp')
      ..writeAsStringSync(jsonEncode({
        'players': [
          for (final pl in _players.values)
            {
              'computer': {'id': pl.computer.id, 'name': pl.computer.name, 'host': pl.computer.host,
                  'port': pl.computer.port},
              'albums': [for (final a in pl.albums) a.toJson()],
            },
        ],
        'traces': _traces,
        'quality': _quality.name,
        'cache': capGB,
        'info': {for (final e in _info.entries) if (_players.containsKey(e.key)) e.key: e.value},
      }));
    tmp.renameSync(_file);
  }

  bool isPlayer(String id) => _players.containsKey(id);

  /// The paired player [k] is, however it was found: by its id, else its name (Bonjour's and the one typed in differ
  /// in id), else its address.
  Computer? playerFor(Computer k) {
    final all = players.toList();
    return all.where((x) => x.id == k.id).firstOrNull ?? all.where((x) => x.name == k.name).firstOrNull ??
        all.where((x) => x.host == k.host && x.port == k.port).firstOrNull;
  }

  Iterable<Computer> get players => _players.values.map((pl) => pl.computer);

  /// The players this phone is paired with now (it holds a token for them): only their albums are in the library
  /// (owner, 2026-12-04: "with no deck paired, albums not on the phone should not show up").
  Iterable<Computer> get paired => players.where((k) => token(k.id) != null);

  /// A player's albums, just read from it. Only albums with their songs listed can be streamed. With [deck] (its
  /// `/phone/info` says it's flacmn deck: [isDeckInfo]) it's kept with none at all: a deck whose drive is out, or with
  /// only an SD card, is still there to send albums to (owner, 2026-11-09). Otherwise a computer offering none
  /// (desktop flacmn) isn't a player.
  void remember(Computer k, List<OfferedAlbum> albums, {bool deck = false}) {
    final streamable = [for (final a in albums) if (a.tracks.isNotEmpty) a];
    if (streamable.isEmpty && !deck) return;
    // the same player reached another way (by its address, then over Bonjour) is kept once
    _players.removeWhere((id, pl) => id != k.id && pl.computer.name == k.name);
    _players[k.id] = (computer: k, albums: streamable);
    _save();
  }

  /// What [id] says about itself (its pairing answer or `/phone/info`): the certificate and the way in from outside.
  void learn(String id, Map<String, Object?>? info) {
    if (info == null || !isDeckInfo(info) || !_players.containsKey(id)) return;
    _up(id);                              // new ways to it, maybe: tried again at once
    _info[id] = {'cert_sha256': info['cert_sha256'], 'away': info['away'], 'formats': info['formats'],
        'receive': info['receive'], 'remote': info['remote']};
    _save();
  }

  /// Whether player [id] takes albums sent from the phone onto its SD card (its info has `receive`; flacmn-pi
  /// docs/receive-albums.md), as it last said.
  bool receives(String id) => _info[id]?['receive'] is Map;

  /// Whether player [id] can be driven from the phone at home (its info has `remote`; flacmn-pi docs/phone-remote.md),
  /// as it last said.
  bool hasRemote(String id) => _info[id]?['remote'] == true;

  /// Whether player [id] answered at home (not through the router) the last time it was reached this session.
  bool reachedAtHome(String id) => _last.containsKey(id) && _last[id] == null;

  /// Whether player [id] answered from outside (away from home) the last time it was reached this session.
  bool reachedAway(String id) => _last[id] != null;

  /// Whether the last try to reach player [id] found no way to it: its albums are shown out of reach and a song from
  /// it fails at once for a while ([downFor]) rather than waiting again (audit 2026-12-03). Cleared once it answers.
  bool isDown(String id) => _down.containsKey(id);

  /// How long a failed reach is trusted before a song from that player tries again.
  static const downFor = Duration(seconds: 30);

  /// Why away from home doesn't work for player [id], in a few words, from what it last said about its router (flacmn-pi
  /// `Reach.status`), or null when it's set up (or it hasn't said).
  String? awayProblem(String id) => switch (awayStatus(id)?.status) {
        'shared' => 'the internet address is shared (CGNAT)',
        'two_routers' => 'behind two routers',
        'no_router' => 'the router didn\'t open a port',
        'off' => 'away from home is off',
        'checking' => 'still asking the router',
        _ => null,
      };

  /// A client to player [id] at its home address (the remote works at home only), or null if it's been forgotten.
  SyncClient? homeClient(String id, {Duration connect = const Duration(seconds: 4)}) {
    final pl = _players[id];
    return pl == null ? null : SyncClient(pl.computer, token: token(id), http: http?.call(), connect: connect);
  }

  /// Album [albumId] as player [id] offers it, or null.
  OfferedAlbum? offered(String id, String albumId) =>
      _players[id]?.albums.where((a) => a.id == albumId).firstOrNull;

  /// [album] on player [id], to play it there (the remote's Play on flacmn deck): the album as the player offers it
  /// and, given [track], that song's path inside it. A streamed album is the player's own; one on the phone is matched
  /// by its artist and title, the song by its place in the album when both list the same number of songs. Null when
  /// the player doesn't have it.
  ({OfferedAlbum album, String? path})? onPlayer(String id, Album album, {Track? track}) {
    final src = _albums[album.dir];
    final OfferedAlbum? a = src != null
        ? (src.player == id ? src.album : null)
        : _players[id]?.albums.where((x) => plainName(x.artist) == plainName(album.artist) &&
            plainName(x.title) == plainName(album.title)).firstOrNull;
    if (a == null) return null;
    String? path;
    if (track != null) {
      if (src != null) {
        path = p.relative(track.path, from: album.dir).split(p.separator).join('/');
      } else {
        final i = album.tracks.indexWhere((t) => t.path == track.path);
        if (i >= 0 && a.tracks.length == album.tracks.length) path = a.tracks[i].path;
      }
      if (path != null && !a.tracks.any((t) => t.path == path)) path = null;
    }
    return (album: a, path: path);
  }

  /// Song [path] of the library (streamed from player [id], or the phone's own copy of an album it has) as player
  /// [id] names it, to queue it there, or null when the player doesn't have it.
  ({String album, String path})? songOn(String id, String path, {Album? album, Track? track}) {
    final w = _where[path];
    if (w != null) return w.player == id ? (album: w.album.id, path: w.file.path) : null;
    if (album == null || track == null) return null;
    final on = onPlayer(id, album, track: track);
    return on?.path == null ? null : (album: on!.album.id, path: on.path!);
  }

  /// The library's path of player [id]'s song [path] in its album [albumId] (where it's cached when streamed), or null.
  String? pathOf(String id, String albumId, String path) {
    final a = offered(id, albumId), rel = a == null ? null : safeRelative(a.dir), r = safeRelative(path);
    return rel == null || r == null ? null : p.join(_root(id), rel, r);
  }

  /// The room left for albums on player [id]'s SD card, in bytes, as it last said (its info's `receive.free`), or null.
  int? freeOn(String id) => switch (_info[id]?['receive']) { {'free': final num n} => n.toInt(), _ => null };

  /// Whether player [id] has an album by [artist] called [title] on its own drive (one sent to it before is sent
  /// again: the deck skips what it has, so a send that was cut off is finished).
  bool offers(String id, String artist, String title) =>
      _players[id]?.albums.any((a) => !a.received && plainName(a.artist) == plainName(artist) &&
          plainName(a.title) == plainName(title)) ?? false;

  /// Player [id]'s Tailscale name and addresses, as it last said (none when Tailscale doesn't run on it).
  List<String> tailnet(String id) => switch (_info[id]?['away']) {
        {'tailnet': final List t} => [for (final x in t) if (x is String && x.isNotEmpty) x],
        _ => const [],
      };

  /// The player's own explanation of whether it can be reached away from home, as it last said it, or null.
  ({String status, String message})? awayStatus(String id) {
    final a = _info[id]?['away'];
    if (a is! Map) return null;
    return (status: '${a['status'] ?? ''}', message: '${a['message'] ?? ''}');
  }

  /// The ways to the player from outside: the home's internet address, then the player's IPv6 address, then its
  /// Tailscale name and addresses (flacmn-pi `tailnet_addresses`), each on the encrypted port. None before the player has said (an older player, or away from home switched off).
  List<Away> awayRoutes(String id) {
    final pin = '${_info[id]?['cert_sha256'] ?? ''}', a = _info[id]?['away'];
    if (pin.isEmpty || a is! Map) return [];
    final port = (a['port'] as num?)?.toInt() ?? 8781, public = a['public'], ipv6 = a['ipv6'];
    return [
      if (public is String && public.contains(':'))
        if (int.tryParse(public.substring(public.lastIndexOf(':') + 1)) case final pp?)
          (host: public.substring(0, public.lastIndexOf(':')).replaceAll(RegExp(r'^\[|\]$'), ''), port: pp, pin: pin),
      if (ipv6 is String && ipv6.isNotEmpty) (host: ipv6, port: port, pin: pin),
      // the player's own Tailscale name and addresses, when the owner runs Tailscale on it and on this phone: the way
      // in where the router can't be opened (a shared address, two routers); straight to the player, still pinned
      for (final t in a['tailnet'] as List? ?? const [])
        if (t is String && t.isNotEmpty) (host: t, port: port, pin: pin),
    ];
  }

  /// [call] with a client to player [id]: at home first, then from outside; the way that worked last time is tried
  /// first, and home is given 4 s when there's another way. With [awayOnly] only from outside (Test away from
  /// home). An answer from the player (a [SyncException]) is final; a way that doesn't connect gives way to the next.
  Future<T> reach<T>(String id, Future<T> Function(SyncClient client) call,
      {bool awayOnly = false, bool Function()? stopped, bool fast = false}) async {
    final pl = _players[id];
    if (pl == null) throw const SyncException('Deck forgotten.');
    final away = awayRoutes(id);
    SyncException outOfReach() {
      final was = _down.containsKey(id);
      _down[id] = DateTime.now();
      if (!was) onReach?.call();
      final name = shownName(pl.computer.name), why = awayProblem(id);
      // the cause as the player last told it (audit 2026-12-03: "Address updates when you're home" was wrong where the
      // provider shares one address between homes, which never works away)
      return SyncException(away.isEmpty
          ? 'Can\'t reach $name: off, or not on its Wi-Fi.${why == null ? '' : ' Away: $why.'}'
          : why != null ? 'Can\'t reach $name away from home: $why.'
          : 'Can\'t reach $name: off, or its home address changed. It updates when you\'re home.', unreachable: true);
    }
    // tried a moment ago and no way connected: say so at once rather than wait again (a queue of its songs failed song
    // by song); [downFor] later, or once the app comes back to the front, it's tried again
    final downAt = _down[id];
    if (fast && downAt != null && DateTime.now().difference(downAt) < downFor) throw outOfReach();
    final routes = <Away?>[if (!awayOnly) null, ...away];
    if (routes.isEmpty) throw SyncException('${shownName(pl.computer.name)}: no away address yet.');
    if (_last.containsKey(id) && routes.remove(_last[id])) routes.insert(0, _last[id]);
    for (final r in routes) {
      final client = SyncClient(pl.computer, token: token(id), away: r, http: r == null ? http?.call() : null,
          // at home a deck that's on answers in well under a second: 5 s, so one that's off says so soon (owner,
          // 2026-11-09), 4 s when there's another way to try
          connect: Duration(seconds: r != null ? 10 : away.isNotEmpty ? 4 : 5));
      try {
        final v = await call(client);
        _last[id] = r;
        _up(id);
        return v;
      } on SyncException {
        _up(id);                          // it answered: reached, whatever it said
        rethrow;
      } on Exception {
        // not this way: the next, unless it was cut off on purpose ([only])
        if (stopped?.call() ?? false) throw const SyncException('Stopped', stopped: true);
      } finally {
        client.close();
      }
    }
    throw outOfReach();
  }

  /// Bonjour found [k]: a known player's newer address (and it's on this Wi-Fi: worth trying again at once).
  void seen(Computer k) {
    _up(k.id);
    final pl = _players[k.id];
    if (pl == null || (pl.computer.host == k.host && pl.computer.port == k.port)) return;
    _players[k.id] = (computer: k, albums: pl.albums);
    _save();
  }

  /// Forget a player: its albums leave the library and its cached songs are deleted.
  void forget(String id) {
    if (_players.remove(id) == null) return;
    _info.remove(id);
    _save();
    try {
      Directory(_root(id)).deleteSync(recursive: true);
    } on FileSystemException {
      // nothing cached
    }
  }

  /// Where player [id]'s songs are cached: its songs' paths start here (plays and playlists sent back to it).
  String rootOf(String id) => _root(id);

  String _root(String id) => p.join(dir, sha1.convert(utf8.encode(id)).toString().substring(0, 12));

  /// The players' albums for the library, with their songs' paths in the cache, except those [skip] says the phone
  /// already has (by their folder, relative as in Receive: "Artist/Album").
  List<Album> albums({bool Function(String dir)? skip}) {
    _where.clear();
    _albums.clear();
    final out = <Album>[];
    for (final pl in _players.values) {
      if (token(pl.computer.id) == null) continue;   // not paired (any more): its albums aren't offered here
      for (final a in pl.albums) {
        final rel = safeRelative(a.dir);
        if (rel == null) continue;
        final adir = p.join(_root(pl.computer.id), rel);
        final names = {for (final t in a.tracks) t.path};
        Cover? cover;
        for (final f in a.files) {
          final r = safeRelative(f.path);
          if (r == null) continue;
          _where[p.join(adir, r)] = (player: pl.computer.id, album: a, file: f);
          if (cover == null && !names.contains(f.path) && imageExt.hasMatch(f.path)) cover = Cover.file(p.join(adir, r));
        }
        _albums[adir] = (player: pl.computer.id, album: a);
        albumLabels.streamed(adir, a.label);
        if (skip?.call(a.dir) ?? false) continue;
        out.add(Album(
          dir: adir, artist: a.artist, title: a.title, year: a.year, quality: a.quality, fmt: a.format, rate: '',
          colour: a.colour, size: a.size, cover: cover, trace: _traces[a.dir] ?? '', player: pl.computer.name,
          tracks: [
            for (final t in a.tracks)
              if (safeRelative(t.path) case final r?) Track(p.join(adir, r), t.title, t.dur, fmt: a.format, quality: a.quality),
          ],
        ));
      }
    }
    return out;
  }

  /// Whether [path] is one of the players' files (fetched before it plays).
  bool streamed(String path) => _where.containsKey(path);

  /// A streamed album's source: the player and the album as it offers it.
  ({Computer computer, OfferedAlbum album})? source(String albumDir) {
    final s = _albums[albumDir];
    final pl = s == null ? null : _players[s.player];
    return pl == null ? null : (computer: pl.computer, album: s!.album);
  }

  /// Where a streamed file is once its album has been received into [into] (From flacmn), or null.
  String? receivedAs(String path, String into) {
    final w = _where[path];
    final dir = w == null ? null : safeRelative(w.album.dir), rel = w == null ? null : safeRelative(w.file.path);
    return dir == null || rel == null ? null : p.join(into, dir, rel);
  }

  /// Where a streamed album is once received into [into], or null.
  String? receivedDir(String albumDir, String into) {
    final rel = safeRelative(_albums[albumDir]?.album.dir ?? '');
    return rel == null ? null : p.join(into, rel);
  }

  /// The copy of streamed song [path] to fetch at the Streaming quality (one its player can make), or null for the
  /// file itself.
  String? _copy(StreamedFile w, {required bool home}) {
    if (!_isSong(w.file.path)) return null;
    return StreamQuality.asked(_quality.copyFor(w.album.quality, home: home), _info[w.player]?['formats']);
  }

  /// The file that plays for [path]: the song itself when it's cached whole (whatever the setting: it costs nothing),
  /// else the smaller copy the Streaming quality asks for, kept beside it ("01 Song.aac128.m4a"): the one for home
  /// or for away, whichever is here, else the one for the way the player was reached last.
  String file(String path) {
    final w = _where[path];
    if (w == null || File(path).existsSync()) return path;
    final atHome = _copyFile(path, _copy(w, home: true)), away = _copyFile(path, _copy(w, home: false));
    if (File(atHome).existsSync()) return atHome;
    if (File(away).existsSync()) return away;
    final m4a = _copyFile(path, _quality.copyFor(w.album.quality));    // made whole, by a deck from before
    if (m4a.endsWith('.m4a') && File(m4a).existsSync()) return m4a;
    return _last[w.player] == null ? atHome : away;
  }

  String _copyFile(String path, String? c) => c == null
      ? path
      : '${p.withoutExtension(path)}.$c.${c == 'cd' ? 'flac' : c.endsWith('-adts') ? 'aac' : 'm4a'}';

  /// Whether [path] is here whole: a song of the phone's own, or a streamed one cached.
  bool here(String path) => !_where.containsKey(path) || File(file(path)).existsSync();

  /// Whether [path] can play now: here whole, or a FLAC arriving with enough of its start here ([partial]).
  bool playable(String path) => here(path) || partial(path) != null;

  /// Where streamed FLAC (or ADTS AAC copy) [path] is arriving, once its header and the first few seconds are here,
  /// so the engine can play it while the rest comes (flacmn-pi docs/phone-streaming.md: a song used to start only
  /// once it was whole, several seconds for a FLAC over the deck's Wi-Fi). Null when it's whole, or not far enough
  /// along.
  String? partial(String path) {
    final job = _jobs[path];
    return job != null && job.started.isCompleted && job.dest != null && !here(path) ? partOf(File(job.dest!)).path : null;
  }

  /// Fetch [path] as [fetch] does, done once it can start playing: when it's whole, or for a FLAC or an ADTS copy,
  /// when [partial].
  Future<void> ready(String path) {
    final whole = fetch(path, fast: false), job = _jobs[path];
    return job == null ? whole : Future.any([whole, job.started.future]);
  }

  /// How a streamed song that's cached as a smaller copy was sent ("AAC 128"), or null.
  String? sentAs(String path) {
    final f = file(path);
    if (f == path) return null;
    final c = p.extension(p.withoutExtension(f)).substring(1);
    return c == 'cd' ? 'FLAC 16/44.1' : 'AAC ${RegExp(r'\d+').firstMatch(c)?[0] ?? ''}'.trim();
  }

  /// Fetch [path] from its player unless it's here already (or isn't streamed), as the Streaming quality asks.
  /// Throws [SyncException] with what to say when the player can't be reached.
  /// [fast] (songs fetched ahead): refused at once while the Deck was out of reach a moment ago; a song played
  /// ([ready]) always tries.
  Future<void> fetch(String path, {bool fast = true}) {
    final w = _where[path];
    if (w == null) return Future.value();
    final f = File(file(path));
    if (f.existsSync()) {
      try {
        f.setLastModifiedSync(DateTime.now());    // just used: the last to go when the cache is trimmed
      } on FileSystemException {
        // kept by its arrival time instead
      }
      return Future.value();
    }
    if (_fetching[path] case final under?) {
      if (!(_jobs[path]?.stopped ?? false)) return under;
      // stopped ([only]) but wanted again before it has wound down: fetched afresh once it has, carrying on its .part
      return under.then<void>((_) {}, onError: (Object _) {}).then((_) => fetch(path, fast: fast));
    }
    if (_fetching.isEmpty) onBusy?.call(true);
    final job = _jobs[path] = _Job(path);
    return _fetching[path] = _get(path, w, job, fast: fast).whenComplete(() {
      _fetching.remove(path);             // a block: returning the removed future would wait on itself
      _jobs.remove(path);
      if (_fetching.isEmpty) onBusy?.call(false);
    });
  }

  /// The copy is chosen once the way to the player is known: at home or away ([StreamQuality.copyFor]).
  Future<void> _get(String path, StreamedFile w, _Job job, {bool fast = true}) => reach(w.player, fast: fast, (client) {
        job.client = client;
        final copy = _copy(w, home: client.away == null);
        final dest = File(job.dest = _copyFile(path, copy));
        Timer? again;
        void check() {
          again = null;
          if (job.started.isCompleted || job.stopped || _jobs[path] != job) return;
          final part = partOf(dest), start = audioStart(part);
          if (start != null && part.existsSync() && part.lengthSync() >= start + startBytesOf(dest.path)) {
            job.started.complete();
            onArriving?.call(path);
          } else {
            again = Timer(const Duration(milliseconds: 100), check);   // what came may not be written yet
          }
        }
        void progress(int got) {
          if (got > 0) job.arrived = true;
          if (again == null && !job.started.isCompleted && got >= startBytesOf(dest.path) && arrivesPlaying(dest.path)) {
            check();
          }
        }
        // a fetch cut off once the song was coming isn't the Deck out of reach (owner, 2026-12-09: "Couldn't find deck
        // comes up every time I click a new song even though the song starts playing"): said as a cut, and the next
        // song isn't refused at once ([reach]'s fast)
        return client.fetch(w.album, w.file, dest, format: copy, progress: progress, cancelled: () => job.stopped)
            .catchError((Object e) => throw job.stopped
                ? const SyncException('Stopped', stopped: true)
                : SyncException('${shownName(client.computer.name)} stopped sending ${p.basename(w.file.path)}. Try again.'),
                test: (e) => e is! SyncException && job.arrived);
      }, stopped: () => job.stopped);

  /// Stop fetching the songs not in [wanted] (owner, 2026-10-30: streaming crawled after skipping through songs
  /// quickly, because every song skipped past went on downloading, and being converted on the player, alongside the
  /// one wanted). Their connections are closed, which tells the player to stop converting; what arrived is kept
  /// (".part") and carries on if the song is wanted again. Covers are left alone.
  void only(Iterable<String> wanted) {
    final keep = wanted.toSet();
    for (final job in _jobs.values) {
      if (job.stopped || keep.contains(job.song) || !_isSong(job.song)) continue;
      job.stopped = true;
      job.client?.close();
    }
  }

  /// Copy the songs of [albumDir] already in the cache to [dest] (a download from the album's page), so they aren't
  /// fetched again.
  /// Copied without blocking: a hi-res album copied synchronously held the screen still.
  Future<void> copyCached(String albumDir, String dest) async {
    final s = _albums[albumDir];
    if (s == null) return;
    for (final f in s.album.files) {
      final r = safeRelative(f.path);
      if (r == null) continue;
      final from = File(p.join(albumDir, r)), to = File(p.join(dest, r));
      try {
        if (!await from.exists() || await from.length() != f.size || await to.exists()) continue;
        await to.parent.create(recursive: true);
        final part = partOf(to);
        await from.copy(part.path);
        await part.rename(to.path);
      } on FileSystemException {
        // fetched from the player instead
      }
    }
  }

  /// Keep the cached songs under [cap], those used longest ago going first; never those in [keep] (the songs around
  /// the one playing). Covers stay: they're small, and the library shows them. A song's ".part", left when it was
  /// skipped past ([only]), counts and goes as its song does.
  void trim(Set<String> keep) {
    final files = <(File, FileStat)>[];
    var total = 0;
    try {
      for (final e in Directory(dir).listSync(recursive: true)) {
        if (e is! File || !_isSong(_partOf(e.path) ?? e.path)) continue;
        if (p.basename(e.path).startsWith('.') && _partOf(e.path) == null) continue;
        final st = e.statSync();
        files.add((e, st));
        total += st.size;
      }
    } on FileSystemException {
      return;
    }
    if (total <= cap) return;
    final held = {...keep, for (final k in keep) file(k)};
    files.sort((a, b) => a.$2.modified.compareTo(b.$2.modified));
    for (final (f, st) in files) {
      if (total <= cap) break;
      final song = _partOf(f.path) ?? f.path;
      if (held.contains(song) || _jobs.values.any((j) => j.dest == song)) continue;
      try {
        f.deleteSync();
        total -= st.size;
      } on FileSystemException {
        // tried again next time
      }
    }
  }

  /// The file a hidden ".name.part" is arriving as, or null for any other file.
  static String? _partOf(String path) {
    final name = p.basename(path);
    return name.startsWith('.') && name.endsWith('.part') && name.length > 6
        ? p.join(p.dirname(path), name.substring(1, name.length - 5)) : null;
  }

  bool _isSong(String path) => p.basename(path) != 'players.json' && !imageExt.hasMatch(path) &&
      !path.endsWith('.tmp');
}

/// Bytes of a FLAC's audio to have before it starts playing while the rest arrives: about 10 s at CD quality, 3 s of
/// 24/96 (the engine wants 2 s before it starts). The deck's Wi-Fi brings it in a fraction of a second, and the engine
/// waits if it runs dry.
const startBytes = 1024 * 1024;

/// Bytes of an ADTS AAC copy to have before it starts: 4 s at 256 kbps, 8 s at 128 kbps. The deck makes AAC about
/// 20 times as fast as it plays (a Pi 4, 2026-11-10), so the rest comes well ahead of the engine.
const aacStartBytes = 128 * 1024;

/// Whether a song fetched to [path] can play while it arrives: a FLAC, or AAC as ADTS (an .m4a's index comes last).
bool arrivesPlaying(String path) => path.endsWith('.flac') || path.endsWith('.aac');

int startBytesOf(String path) => path.endsWith('.aac') ? aacStartBytes : startBytes;

/// Where the audio begins in a FLAC ([flacAudioStart]) or in an ADTS copy from flacmn deck: after its ID3 tag, which
/// holds the gapless note the engine needs (priming and length, `iTunSMPB`); null until that's all here.
int? audioStart(File f) => f.path.endsWith('.aac.part') || f.path.endsWith('.aac') ? id3End(f) : flacAudioStart(f);

/// The end of the ID3v2 tag [f] starts with, or null when it doesn't start with one or it isn't all here.
int? id3End(File f) {
  RandomAccessFile? r;
  try {
    r = f.openSync();
    final len = r.lengthSync();
    if (len < 10) return null;
    final h = r.readSync(10);
    if (String.fromCharCodes(h.sublist(0, 3)) != 'ID3') return null;
    final end = 10 + (h[6] << 21 | h[7] << 14 | h[8] << 7 | h[9]);
    return end <= len ? end : null;
  } on FileSystemException {
    return null;
  } finally {
    r?.closeSync();
  }
}

/// Where a FLAC's audio begins: after "fLaC" and its metadata blocks (a cover picture can make these large), or null
/// when [f] isn't a FLAC or doesn't hold all of them yet.
int? flacAudioStart(File f) {
  RandomAccessFile? r;
  try {
    r = f.openSync();
    final len = r.lengthSync();
    if (len < 4 || String.fromCharCodes(r.readSync(4)) != 'fLaC') return null;
    var at = 4;
    while (true) {
      if (at + 4 > len) return null;
      r.setPositionSync(at);
      final h = r.readSync(4);
      at += 4 + (h[1] << 16 | h[2] << 8 | h[3]);
      if (h[0] & 0x80 != 0) return at <= len ? at : null;    // the last block
    }
  } on FileSystemException {
    return null;
  } finally {
    r?.closeSync();
  }
}

/// A fetch under way: the song, and the client fetching it, closed to stop it.
class _Job {
  _Job(this.song);
  final String song;
  final started = Completer<void>();                // a FLAC's start is here ([Streamer.partial])
  SyncClient? client;
  String? dest;                                     // where it goes: the song, or the copy for the way it's fetched
  bool stopped = false;
  bool arrived = false;                   // some of the song came: the Deck was reached
}
