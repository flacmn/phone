/// The music library: albums found in the folders the user picked, with tags, quality and cover, cached between runs.
/// The same rules as flacmn deck's library.py: an album is a folder of audio files, and "CD1" / "Disc 2" style
/// subfolders fold into their parent album. FLAC headers are read here in Dart; other formats go through
/// [OtherReader] (on iOS, the platform's own metadata reader), or are listed from their file names.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'flac.dart';
import 'gain.dart';
import 'rules.dart';

const cacheVersion =
    9; // raised whenever the cached fields change (9: ReplayGain, genres and compilations; 7: each song's disc)

class Track {
  const Track(
    this.path,
    this.title,
    this.dur, {
    this.fmt = '',
    this.quality = '',
    this.artist = '',
    this.disc = 0,
    this.loudness,
  });
  final String path; // relative to the music root, with forward slashes
  final String title;
  final double dur;
  final String fmt; // this file's own format, e.g. "FLAC 24/96" (an album can mix them)
  final String quality; // "lossless", "hires" or "lossy"
  final String artist; // the song's own artist when it isn't the album's (a compilation, a guest); "" otherwise
  final int disc; // its disc (DISCNUMBER, or a "Disc 2"/"CD2" folder); 0 when not known
  final Loudness? loudness; // its ReplayGain tags (gain.dart); null when it has none

  /// Who the song is by: its own artist, or else its album's.
  String by(Album album) => artist.isEmpty ? album.artist : artist;

  Map<String, Object?> toJson() => {
    'path': path,
    'title': title,
    'dur': dur,
    'fmt': fmt,
    'q': quality,
    if (artist.isNotEmpty) 'artist': artist,
    if (disc != 0) 'disc': disc,
    if (loudness != null) 'rg': loudness!.toJson(),
  };
  Track under(String root) =>
      Track(p.join(root, path), title, dur, fmt: fmt, quality: quality, artist: artist, disc: disc, loudness: loudness);
  factory Track.fromJson(Map<String, Object?> j) => Track(
    j['path'] as String,
    j['title'] as String,
    (j['dur'] as num).toDouble(),
    fmt: j['fmt'] as String? ?? '',
    quality: j['q'] as String? ?? '',
    artist: j['artist'] as String? ?? '',
    disc: j['disc'] as int? ?? 0,
    loudness: Loudness.fromJson(j['rg']),
  );
}

/// Where an album's cover is: a file, bytes inside a FLAC file, or a tag the platform reader can fetch.
class Cover {
  const Cover.file(this.path) : kind = 'file', offset = 0, length = 0;
  const Cover.flac(this.path, this.offset, this.length) : kind = 'flac';
  const Cover.tag(this.path) : kind = 'tag', offset = 0, length = 0;
  final String kind, path; // path relative to the music root
  final int offset, length;

  List<Object> toJson() => kind == 'flac' ? [kind, path, offset, length] : [kind, path];
  Cover under(String root) => switch (kind) {
    'flac' => Cover.flac(p.join(root, path), offset, length),
    'tag' => Cover.tag(p.join(root, path)),
    _ => Cover.file(p.join(root, path)),
  };
  static Cover fromJson(List<Object?> j) => switch (j[0]) {
    'flac' => Cover.flac(j[1] as String, j[2] as int, j[3] as int),
    'tag' => Cover.tag(j[1] as String),
    _ => Cover.file(j[1] as String),
  };
}

class Album {
  Album({
    required this.dir,
    required this.artist,
    required this.title,
    required this.year,
    required this.quality,
    required this.fmt,
    required this.rate,
    required this.colour,
    required this.size,
    this.cover,
    this.tracks = const [],
    this.added = 0,
    this.trace = '',
    this.player = '',
    this.genres = const [],
  });
  final String dir; // relative to the music root
  final String artist, title, year;
  final String quality; // "lossless", "hires" or "lossy"
  final String fmt; // e.g. "FLAC 16/44.1"
  final String rate; // e.g. "~900 kbps"
  final String colour; // "#rrggbb", from the cover
  final int size; // bytes of audio
  final int added; // when its files arrived on the phone: their newest status-change time, seconds since 1970
  final String trace; // the scope's colour, "#rrggbb" picked from the cover as desktop flacmn does; "" for none
  final Cover? cover;
  final List<Track> tracks;
  final String player; // the flacmn deck it streams from ("flacmn deck on flacmn"); "" when it's on the phone
  final List<String> genres; // its songs' GENRE values, each once, in the order first met; none for a streamed album

  double get total => tracks.fold(0.0, (s, t) => s + t.dur);

  /// The same album with its paths made absolute, for a library combined from several folders.
  Album under(String root) => Album(
    dir: p.join(root, dir),
    artist: artist,
    title: title,
    year: year,
    quality: quality,
    fmt: fmt,
    rate: rate,
    colour: colour,
    size: size,
    cover: cover?.under(root),
    tracks: [for (final t in tracks) t.under(root)],
    added: added,
    trace: trace,
    player: player,
    genres: genres,
  );

  Map<String, Object?> toJson() => {
    'dir': dir,
    'artist': artist,
    'title': title,
    'year': year,
    'quality': quality,
    'fmt': fmt,
    'rate': rate,
    'colour': colour,
    'size': size,
    'cover': cover?.toJson(),
    'tracks': [for (final t in tracks) t.toJson()],
    'added': added,
    'trace': trace,
    if (genres.isNotEmpty) 'genres': genres,
  };
  factory Album.fromJson(Map<String, Object?> j) => Album(
    dir: j['dir'] as String,
    artist: j['artist'] as String,
    title: j['title'] as String,
    year: j['year'] as String,
    quality: j['quality'] as String,
    fmt: j['fmt'] as String,
    rate: j['rate'] as String,
    colour: j['colour'] as String,
    size: j['size'] as int,
    added: j['added'] as int? ?? 0,
    trace: j['trace'] as String? ?? '',
    genres: [for (final g in j['genres'] as List? ?? const []) g as String],
    cover: j['cover'] == null ? null : Cover.fromJson(j['cover'] as List<Object?>),
    tracks: [for (final t in j['tracks'] as List) Track.fromJson(t as Map<String, Object?>)],
  );
}

/// Reads a file that isn't FLAC (MP3, AAC, ALAC, WAV, AIFF). On the phone this is the platform's metadata reader.
typedef OtherReader = Future<AudioMeta?> Function(String path);

/// A cover's colour from its image bytes: on the phone the image is decoded by Flutter and passed to
/// [coverColourFromRgba]. Null when it can't be read.
typedef ColourReader = Future<String?> Function(Uint8List image);

/// The scope's colour from a cover's image bytes (on the phone, [scopeColourFromRgba] on Flutter's decoding).
typedef TraceReader = Future<String?> Function(Uint8List image);

/// The cover embedded in a file that isn't FLAC (on the phone, through the platform reader).
typedef ArtworkReader = Future<Uint8List?> Function(String path);

class Library {
  Library(this.root, List<Album> albums, {this.changed = 0, this.cloud = const [], this.unplayable = const []})
    : albums = _sorted(albums) {
    for (var ai = 0; ai < this.albums.length; ai++) {
      byDir[this.albums[ai].dir] = ai;
      for (var ti = 0; ti < this.albums[ai].tracks.length; ti++) {
        byUri[this.albums[ai].tracks[ti].path] = (ai, ti);
      }
    }
  }

  final String root;
  final List<Album> albums;
  final int changed; // albums added, re-read or removed on the last scan
  final List<String> cloud; // songs still in iCloud (absolute paths): only a placeholder is on the phone so far
  /// Album folders (as their album's `dir`) none of whose songs this phone can play: Ogg Vorbis on an iPhone,
  /// damaged or empty files. Left out of [albums] (they'd show, then sit at 0:00), and said on Home.
  final List<String> unplayable;
  final Map<String, (int, int)> byUri = {};
  final Map<String, int> byDir = {}; // album folder -> its index; indices change from one scan to the next

  /// Several folders' libraries as one, with every path made absolute (root "").
  static Library combine(List<Library> parts) => Library(
    '',
    [
      for (final l in parts)
        for (final a in l.albums) a.under(l.root),
    ],
    changed: parts.fold(0, (s, l) => s + l.changed),
    cloud: [for (final l in parts) ...l.cloud],
    unplayable: [
      for (final l in parts)
        for (final d in l.unplayable) p.join(l.root, d),
    ],
  );

  // Each album's sort key is worked out once, not in every comparison ([artistOrderKey], [titleOrderKey]): the same
  // order as [compareArtistOrder] and [compareTitleOrder], about 20 times sooner for 2,000 albums.
  static List<Album> _sorted(List<Album> albums) {
    final keys = [for (final a in albums) artistOrderKey(a.artist, a.year, a.title)];
    final idx = List.generate(albums.length, (i) => i);
    idx.sort((i, j) {
      final c = compareArtistOrderKeys(keys[i], keys[j]);
      return c != 0 ? c : i.compareTo(j); // stable, as Python's sorted is
    });
    return [for (final i in idx) albums[i]];
  }

  List<int>? _titleOrder;

  /// Album indices A to Z by title (the Albums screen's order); the library itself stays in artist order. Worked out
  /// once per library (a scan makes a new one), so the screen can ask on every build.
  List<int> titleOrder() {
    if (_titleOrder != null) return _titleOrder!;
    final keys = [for (final a in albums) titleOrderKey(a.title, a.artist)];
    final idx = List.generate(albums.length, (i) => i);
    idx.sort((i, j) {
      final c = compareTitleOrderKeys(keys[i], keys[j]);
      return c != 0 ? c : i.compareTo(j);
    });
    return _titleOrder = List.unmodifiable(idx);
  }

  List<int>? _recent;

  /// Album indices, the most recently added first (copied in, received from a computer, or in a newly picked folder).
  List<int> recentlyAdded([int n = 20]) {
    _recent ??= List.generate(albums.length, (i) => i)
      ..sort((i, j) {
        final c = albums[j].added.compareTo(albums[i].added);
        return c != 0 ? c : i.compareTo(j);
      });
    return _recent!.take(n).toList();
  }

  List<int>? _yearOrder;

  /// Album indices by year, the newest first, then A to Z; undated albums last.
  List<int> yearOrder() {
    if (_yearOrder != null) return _yearOrder!;
    final rank = List<int>.filled(albums.length, 0);
    for (final (n, i) in titleOrder().indexed) {
      rank[i] = n;
    }
    final years = [for (final a in albums) _yearOf(a) ?? -1];
    final idx = List.generate(albums.length, (i) => i)
      ..sort((i, j) {
        final c = years[j].compareTo(years[i]);
        return c != 0 ? c : rank[i].compareTo(rank[j]);
      });
    return _yearOrder = List.unmodifiable(idx);
  }

  List<(String, List<int>)>? _decades;

  /// Albums under their decade ("1990s"), the newest first, then "No year": [yearOrder] with headings.
  List<(String, List<int>)> decades() {
    if (_decades != null) return _decades!;
    final out = <(String, List<int>)>[];
    for (final i in yearOrder()) {
      final y = _yearOf(albums[i]);
      final name = y == null ? 'No year' : '${y - y % 10}s';
      if (out.isEmpty || out.last.$1 != name) out.add((name, []));
      out.last.$2.add(i);
    }
    return _decades = out;
  }

  List<(String, List<int>)>? _genres;

  /// Each genre A to Z (one however the tags capitalise it, named as first met), with its albums A to Z. An album with
  /// several genres is under each.
  List<(String, List<int>)> genres() {
    if (_genres != null) return _genres!;
    final groups = <String, (String, List<int>)>{};
    for (final i in titleOrder()) {
      for (final g in albums[i].genres) {
        groups.putIfAbsent(plainName(g), () => (g, <int>[])).$2.add(i);
      }
    }
    final keys = {for (final k in groups.keys) k: natural(k)};
    final names = groups.keys.toList()..sort((a, b) => compareNatural(keys[a]!, keys[b]!));
    return _genres = [for (final k in names) groups[k]!];
  }

  List<(int, int)>? _songOrder;

  /// Every song as (album, track), A to Z by title (as [titleOrder] sorts albums), then by artist. Worked out the first
  /// time it's asked for, each song's key once.
  List<(int, int)> songOrder() {
    if (_songOrder != null) return _songOrder!;
    final songs = <(int, int)>[], keys = <TitleOrderKey>[];
    for (var ai = 0; ai < albums.length; ai++) {
      final a = albums[ai];
      for (var ti = 0; ti < a.tracks.length; ti++) {
        songs.add((ai, ti));
        keys.add(titleOrderKey(a.tracks[ti].title, a.tracks[ti].by(a)));
      }
    }
    final idx = List.generate(songs.length, (i) => i)
      ..sort((i, j) {
        final c = compareTitleOrderKeys(keys[i], keys[j]);
        return c != 0 ? c : i.compareTo(j);
      });
    return _songOrder = List.unmodifiable([for (final i in idx) songs[i]]);
  }

  int get songCount => albums.fold(0, (n, a) => n + a.tracks.length);

  List<(String, List<int>)>? _artistsByCount;

  /// [artists], those with the most albums first; ties in the library's order.
  List<(String, List<int>)> artistsByCount() {
    if (_artistsByCount != null) return _artistsByCount!;
    final all = artists();
    final idx = List.generate(all.length, (i) => i)
      ..sort((i, j) {
        final c = all[j].$2.length.compareTo(all[i].$2.length);
        return c != 0 ? c : i.compareTo(j);
      });
    return _artistsByCount = [for (final i in idx) all[i]];
  }

  List<(String, List<int>)>? _artists;

  /// One entry per artist, however the tags capitalise or accent the name (Bjork and Björk), named as most of its
  /// albums spell it, in the library's order, Various Artists last (after Z, not under V).
  List<(String, List<int>)> artists() {
    if (_artists != null) return _artists!;
    final groups = <String, List<int>>{};
    for (var i = 0; i < albums.length; i++) {
      groups.putIfAbsent(plainName(albums[i].artist), () => []).add(i);
    }
    final out = <(String, List<int>)>[];
    for (final idx in groups.values) {
      final counts = <String, int>{};
      for (final i in idx) {
        counts[albums[i].artist] = (counts[albums[i].artist] ?? 0) + 1;
      }
      var best = counts.keys.first; // ties go to the spelling seen first, as Counter.most_common does
      counts.forEach((k, v) {
        if (v > counts[best]!) best = k;
      });
      out.add((best, idx));
    }
    final various = out.indexWhere((e) => e.$1 == variousArtists);
    if (various >= 0) out.add(out.removeAt(various));
    return _artists = out;
  }

  List<String>? _albumText, _artistText, _genreText;
  List<List<String>>? _songText;
  String? _searched; // the last query, and what it found: a rebuild asks again with the same words
  ({List<(String, List<int>)> artists, List<int> albums, List<(int, int)> songs})? _found;

  /// Artists, albums and songs that have every word of [query] somewhere in their names, however either is
  /// capitalised or accented ("beat abb" finds The Beatles' Abbey Road; "bjork" finds Björk). Albums match on their
  /// title, artist, year and genres; songs on their title, artist and album. "genre:jazz" (or `genre:"hip hop"`), as
  /// on desktop flacmn, keeps to albums with that genre, their songs and their artists. In the library's order, songs
  /// up to [songs].
  ({List<(String, List<int>)> artists, List<int> albums, List<(int, int)> songs}) search(
    String query, {
    int songs = 100,
  }) {
    if (_found != null && _searched == '$songs\u0000$query') return _found!;
    final genreWords = <String>[];
    final rest = plainName(query).replaceAllMapped(_genreTerm, (m) {
      final w = (m.group(1) ?? m.group(2) ?? '').trim();
      if (w.isNotEmpty) genreWords.add(w);
      return ' ';
    });
    final words = rest.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty && genreWords.isEmpty) return (artists: const [], albums: const [], songs: const []);
    bool all(String text) => words.every(text.contains);
    final gt = _genreText ??= [for (final a in albums) plainName(a.genres.join('\n'))];
    bool genre(int ai) => genreWords.every(gt[ai].contains);
    final at = _albumText ??= [
      for (final a in albums) plainName('${a.title} ${a.artist} ${a.year} ${a.genres.join(' ')}'),
    ];
    // a song's words are its title, artist and album folded one by one (the same words: a space stops a word, and
    // nothing folds across one), so an album's artist and title are folded once for all its songs, not per song
    final plain = <String, String>{};
    String fold(String s) => plain[s] ??= plainName(s);
    final st = _songText ??= [
      for (final a in albums)
        if ((fold(a.title), fold(a.artist)) case (final title, final artist))
          [for (final t in a.tracks) '${plainName(t.title)} ${t.artist.isEmpty ? artist : fold(t.artist)} $title'],
    ];
    final hits = <(int, int)>[];
    for (var ai = 0; ai < albums.length && hits.length < songs; ai++) {
      if (genreWords.isNotEmpty && !genre(ai)) continue;
      for (var ti = 0; ti < st[ai].length && hits.length < songs; ti++) {
        if (all(st[ai][ti])) hits.add((ai, ti));
      }
    }
    final names = artists(), art = _artistText ??= [for (final ar in names) plainName(ar.$1)];
    _searched = '$songs\u0000$query';
    return _found = (
      artists: [
        for (var i = 0; i < names.length; i++)
          if (all(art[i]) && (genreWords.isEmpty || names[i].$2.any(genre))) names[i],
      ],
      albums: [
        for (var i = 0; i < albums.length; i++)
          if (all(at[i]) && genre(i)) i,
      ],
      songs: hits,
    );
  }

  /// Read the albums in [root]. Walking the folders, checking each album against the cache and reading FLAC headers
  /// happen on a background isolate, so the screen keeps drawing; other formats and covers are read here, through
  /// the platform. The cache holds paths relative to [root], so it still fits when the folder moves (the app's own
  /// Documents folder does, when the app is updated).
  static Future<Library> scan(
    String root, {
    String? cachePath,
    OtherReader? other,
    ColourReader? colour,
    TraceReader? trace,
    ArtworkReader? artwork,
    void Function(int n, int total)? progress,
  }) async {
    final found = await _findInBackground(root, cachePath);
    final cache = found.cache;
    final keys = found.dirs.keys.toList()..sort();
    final albums = <Album>[], unplayable = <String>[];
    final out = <String, Object?>{};
    var changed = 0;
    for (var n = 0; n < keys.length; n++) {
      final adir = keys[n], files = found.dirs[adir]!;
      final rel = _rel(adir, root), sig = found.sigs[adir]!;
      final hit = cache[rel] as Map<String, Object?>?;
      Album a;
      final fresh = hit != null && hit['sig'] == sig;
      if (fresh) {
        a = Album.fromJson(hit['album'] as Map<String, Object?>);
        out[rel] = hit; // kept as it was read: no need to turn the album back into JSON
      } else {
        a = await readAlbum(
          root,
          adir,
          files,
          other: other,
          colour: colour,
          trace: trace,
          artwork: artwork,
          flac: (f) => found.flac.containsKey(f) ? found.flac[f] : readFlac(f),
        );
        out[rel] = {'sig': sig, 'album': a.toJson()};
        changed++;
      }
      // let the screen draw; albums read from the cache take a few microseconds each, so they yield less often
      if (progress != null && (fresh ? n % 64 == 63 : n % 4 == 3)) await Future<void>.delayed(Duration.zero);
      (cantPlay(a) ? unplayable.add(a.dir) : albums.add(a));
      progress?.call(n + 1, keys.length);
    }
    final gone = cache.keys.where((k) => !out.containsKey(k)).length;
    // written only when something changed: a launch or a refresh with nothing new leaves the file as it is
    if (cachePath != null && (changed > 0 || gone > 0 || !found.cached)) {
      await _writeCacheInBackground(cachePath, root, out);
    }
    return Library(root, albums, changed: changed + gone, cloud: found.cloud, unplayable: unplayable);
  }
}

// "genre:jazz", or quoted for words with a space: `genre:"hip hop"`, also with an iPhone keyboard's curly quotes
/// An album's year as a number ("1995", or "1995-03-01" from a streamed album), or null.
int? _yearOf(Album a) => int.tryParse(a.year.length > 4 ? a.year.substring(0, 4) : a.year);

final _genreTerm = RegExp(r'\bgenre:(?:["\u201C\u201D]([^"\u201C\u201D]*)["\u201C\u201D]?|(\S*))');

/// An album none of whose songs could be read: no length, and a format with nothing known about it ("OGG", where a
/// file read says "FLAC 16/44.1" or "MP3 320"). The platform reads every format it can play and a FLAC header is read
/// here, so these are formats this phone can't play, or damaged files.
bool cantPlay(Album a) => a.tracks.isNotEmpty && a.tracks.every((t) => t.dur <= 0 && !t.fmt.contains(' '));

/// What the background part of a scan finds: album folder -> its audio files, each album's signature, the cache as it
/// was on disk, songs still in iCloud, and the FLAC headers of every album the cache doesn't cover.
class _Found {
  const _Found(this.dirs, this.sigs, this.cache, this.cloud, this.flac, {this.cached = false});
  final Map<String, List<String>> dirs;
  final Map<String, String> sigs;
  final Map<String, Object?> cache;
  final List<String> cloud;
  final Map<String, AudioMeta?> flac;
  final bool cached; // a cache of this version was on disk and read
}

// Only strings go into these closures, so nothing else is copied to the isolate.
Future<_Found> _findInBackground(String root, String? cachePath) => Isolate.run(() => _find(root, cachePath));

Future<void> _writeCacheInBackground(String cachePath, String root, Map<String, Object?> albums) =>
    Isolate.run(() => _writeCache(cachePath, root, albums));

_Found _find(String root, String? cachePath) {
  var cache = <String, Object?>{};
  var cached = false;
  if (cachePath != null && File(cachePath).existsSync()) {
    try {
      final c = jsonDecode(File(cachePath).readAsStringSync()) as Map<String, Object?>;
      if (c['version'] == cacheVersion) {
        cache = c['albums'] as Map<String, Object?>;
        cached = true;
      }
    } on Object {
      // unreadable, or not the shape this version writes: every album read again
      cache = {};
    }
  }
  final cloud = <String>[];
  final images = <String, List<String>>{};
  final dirs = albumDirs(root, cloud: cloud, images: images);
  final sigs = <String, String>{};
  final flac = <String, AudioMeta?>{};
  for (final MapEntry(key: adir, value: files) in dirs.entries) {
    final sig = sigs[adir] = signature(files, adir, images: images[adir]);
    final hit = cache[_rel(adir, root)] as Map<String, Object?>?;
    if (hit != null && hit['sig'] == sig) continue;
    for (final f in files) {
      if (!f.toLowerCase().endsWith('.flac')) continue;
      try {
        flac[f] = readFlac(f);
      } on FileSystemException {
        flac[f] = null; // unreadable: listed by its file name
      }
    }
  }
  return _Found(dirs, sigs, cache, cloud, flac, cached: cached);
}

void _writeCache(String cachePath, String root, Map<String, Object?> albums) {
  Directory(p.dirname(cachePath)).createSync(recursive: true);
  final tmp = File('$cachePath.tmp');
  tmp.writeAsStringSync(
    jsonEncode({
      'version': cacheVersion,
      'root': root,
      'scanned': DateTime.now().millisecondsSinceEpoch / 1000,
      'albums': albums,
    }),
  );
  tmp.renameSync(cachePath);
}

/// "Song.flac" when [name] is iCloud's placeholder for a file that isn't downloaded yet (".Song.flac.icloud").
String? iCloudPlaceholder(String name) {
  if (!name.startsWith('.') || !name.endsWith('.icloud') || name.length <= 8) return null;
  return name.substring(1, name.length - 7);
}

/// Album folder -> its audio files (absolute paths). Disc subfolders join their parent; hidden files and folders
/// (including macOS's "._" files) are skipped. Songs that are only an iCloud placeholder so far go into [cloud]; each
/// folder's own images (as [signature] looks for them) into [images], so the signature needn't list it again.
Map<String, List<String>> albumDirs(String root, {List<String>? cloud, Map<String, List<String>>? images}) {
  final found = <String, List<String>>{};
  void walk(String dir) {
    final List<FileSystemEntity> entries;
    try {
      entries = Directory(dir).listSync(followLinks: false);
    } on FileSystemException {
      return;
    }
    final files = <String>[], subdirs = <String>[], pictures = <String>[];
    for (final e in entries) {
      final name = p.basename(e.path);
      if (e is File && imageExt.hasMatch(name) && !name.startsWith('.')) pictures.add(e.path);
      if (name.startsWith('.')) {
        final real = iCloudPlaceholder(name);
        if (real != null && audioExt.contains(p.extension(real).toLowerCase())) cloud?.add(p.join(dir, real));
        continue;
      }
      if (e is Directory) {
        subdirs.add(e.path);
      } else if (e is File && audioExt.contains(p.extension(name).toLowerCase())) {
        files.add(e.path);
      }
    }
    images?[dir] = pictures;
    if (files.isNotEmpty) {
      final key = discDir.hasMatch(p.basename(dir)) && dir != root ? p.dirname(dir) : dir;
      found.putIfAbsent(key, () => []).addAll(files);
    }
    subdirs.sort((a, b) => compareNatural(natural(p.basename(a)), natural(p.basename(b))));
    subdirs.forEach(walk);
  }

  walk(root);
  return found;
}

/// Changes when an album's audio files or its folder's images change (names, sizes, modification times). Names are
/// taken inside the album's folder, so the signature stays the same when the folder above it moves.
/// [images] are the folder's own images when [albumDirs] has just listed them; otherwise it's listed here.
String signature(List<String> files, String adir, {List<String>? images}) {
  if (images == null) {
    images = <String>[];
    try {
      for (final e in Directory(adir).listSync(followLinks: false)) {
        final name = p.basename(e.path);
        if (e is File && imageExt.hasMatch(name) && !name.startsWith('.')) images.add(e.path);
      }
    } on FileSystemException {
      // the folder went away mid-scan: the files' own stats decide
    }
  }
  final buf = StringBuffer();
  for (final path in [
    ...([...files]..sort()),
    ...([...images]..sort()),
  ]) {
    final st = File(path).statSync();
    buf.write('${_relative(path, adir)}\u0000${st.size}\u0000${st.modified.millisecondsSinceEpoch ~/ 1000}\n');
  }
  return sha1.convert(utf8.encode(buf.toString())).toString();
}

Future<Album> readAlbum(
  String root,
  String adir,
  List<String> files, {
  OtherReader? other,
  ColourReader? colour,
  TraceReader? trace,
  ArtworkReader? artwork,
  AudioMeta? Function(String path) flac = readFlac,
}) async {
  // the platform reads other formats on its own threads, so an album's files are asked for together, not one by one
  bool isFlac(String path) => path.toLowerCase().endsWith('.flac');
  final metas = files.every(isFlac)
      ? [for (final path in files) flac(path) ?? AudioMeta.empty]
      : [
          for (final m in await Future.wait([
            for (final path in files)
              isFlac(path) ? Future.value(flac(path)) : (other?.call(path) ?? Future.value(null)),
          ]))
            m ?? AudioMeta.empty,
        ];
  // ReplayGain tags in files that aren't FLAC, which the platforms' readers don't give (gain.dart)
  for (var i = 0; i < files.length; i++) {
    if (isFlac(files[i])) continue;
    final g = readGainTags(files[i]);
    if (g.isNotEmpty) metas[i] = AudioMeta(info: metas[i].info, tags: {...g, ...metas[i].tags}, pic: metas[i].pic);
  }
  final order = List.generate(files.length, (i) => i);
  int disc(int i) {
    final n = leadingNumber(metas[i].tags['DISCNUMBER']);
    return n != 0 ? n : _discFromPath(files[i], adir);
  }

  // each song's disc, number and name worked out once, not in every comparison
  final discs = [for (var i = 0; i < files.length; i++) disc(i)];
  final numbers = [for (final m in metas) leadingNumber(m.tags['TRACKNUMBER'])];
  final fileKeys = [for (final f in files) natural(p.basename(f))];
  order.sort((i, j) {
    var c = discs[i].compareTo(discs[j]);
    if (c != 0) return c;
    c = numbers[i].compareTo(numbers[j]);
    if (c != 0) return c;
    c = compareNatural(fileKeys[i], fileKeys[j]);
    return c != 0 ? c : i.compareTo(j);
  });
  final fs = [for (final i in order) files[i]];
  final ms = [for (final i in order) metas[i]];
  final ds = [for (final i in order) discs[i]];

  final m0 = ms.firstWhere((m) => m.info != null, orElse: () => AudioMeta.empty);
  final tg = ms.firstWhere((m) => m.tags.containsKey('ALBUM'), orElse: () => m0).tags;
  final info = m0.info;
  final ext = p.extension(fs.first).replaceFirst('.', '').toUpperCase();
  final size = fs.fold(0, (s, f) => s + File(f).lengthSync());
  final total = ms.fold(0.0, (s, m) => s + (m.info?.dur ?? 0));
  final sr = info?.sr ?? 0, bps = info?.bps ?? 0, kbps = info?.kbps ?? 0, codec = info?.codec ?? '';

  Cover? cover;
  final names = <String>[];
  try {
    names.addAll(Directory(adir).listSync(followLinks: false).map((e) => p.basename(e.path)));
  } on FileSystemException {
    // no listing: no cover file
  }
  final keys = {for (final n in names) n: natural(n)}; // each name's key once, not in every comparison
  names.sort((a, b) => compareNatural(keys[a]!, keys[b]!));
  var coverDir = adir;
  var named = names.where(coverNames.hasMatch).toList();
  if (named.isEmpty) named.addAll(names.where((n) => imageExt.hasMatch(n) && !n.startsWith('.')));
  // none beside the discs: a cover kept in the first disc's folder (CD1/folder.jpg) is the album's
  if (named.isEmpty && p.dirname(fs.first) != adir) {
    try {
      final inDisc =
          Directory(p.dirname(fs.first))
              .listSync(followLinks: false)
              .map((e) => p.basename(e.path))
              .where((n) => coverNames.hasMatch(n) || (imageExt.hasMatch(n) && !n.startsWith('.')))
              .toList()
            ..sort();
      if (inDisc.isNotEmpty) (coverDir, named) = (p.dirname(fs.first), inDisc);
    } on FileSystemException {
      // no listing: no cover file
    }
  }
  if (named.isNotEmpty) {
    cover = Cover.file(_rel(p.join(coverDir, named.first), root));
  } else {
    for (var i = 0; i < fs.length; i++) {
      final pic = ms[i].pic;
      if (pic != null) {
        cover = Cover.flac(_rel(fs[i], root), pic.offset, pic.length);
        break;
      }
    }
    if (cover == null && !fs.first.toLowerCase().endsWith('.flac')) cover = Cover.tag(_rel(fs.first, root));
  }
  String? col, tr;
  if (cover != null && (colour != null || trace != null)) {
    final bytes = cover.kind == 'tag' ? await artwork?.call(p.join(root, cover.path)) : loadCoverBytes(root, cover);
    if (bytes != null) {
      col = await colour?.call(bytes);
      tr = await trace?.call(bytes);
    }
  }
  final parts = _rel(adir, root).split('/');
  final title = tg['ALBUM'] ?? parts.last;
  final artist = albumArtist(tg['ALBUMARTIST'], [
    for (final m in ms) m.tags,
  ], orElse: () => tg['ARTIST'] ?? (parts.length > 1 ? parts[parts.length - 2] : 'Unknown artist'));
  final genres = <String>[], seenGenres = <String>{};
  for (final m in ms) {
    for (final g in genresOf(m.tags['GENRE'])) {
      if (seenGenres.add(plainName(g))) genres.add(g);
    }
  }
  final year = tg['DATE'] ?? tg['YEAR'] ?? '';
  final plainArtist = plainName(artist);
  return Album(
    dir: _rel(adir, root),
    artist: artist,
    title: title,
    year: year.length > 4 ? year.substring(0, 4) : year,
    quality: qualityOf(ext, sr: sr, bps: bps, kbps: kbps, codec: codec),
    fmt: formatLabel(ext, sr: sr, bps: bps, kbps: kbps, codec: codec),
    rate: rateLabel(size, total),
    colour: col ?? fallbackColour(title),
    size: size,
    cover: cover,
    trace: tr ?? '',
    genres: genres,
    added: fs.fold(0, (t, f) => math.max(t, File(f).statSync().changed.millisecondsSinceEpoch ~/ 1000)),
    tracks: [for (var i = 0; i < fs.length; i++) _track(root, fs[i], ms[i], plainArtist, ds[i])],
  );
}

/// Who an album is listed under: its ALBUMARTIST ("Various Artists" however a compilation spells it), else Various
/// Artists for a compilation (COMPILATION=1 on a song, or songs by several artists none of whom is on more than half
/// of them, as desktop flacmn files one), else [orElse] (the first song's ARTIST, or the folder).
/// A guest ("Artist feat. Guest") counts as the artist, so an album of duets isn't a compilation. A compilation's songs
/// then each keep their own artist ([Track.artist]).
String albumArtist(String? named, List<Map<String, String>> songs, {required String Function() orElse}) {
  if (named != null && named.trim().isNotEmpty) return isVarious(named) ? variousArtists : named;
  if (songs.any((t) => const {'1', 'true', 'yes'}.contains(t['COMPILATION']?.trim().toLowerCase()))) {
    return variousArtists;
  }
  final counts = <String, int>{};
  var n = 0;
  for (final t in songs) {
    final a = t['ARTIST']?.trim() ?? '';
    if (a.isEmpty) continue;
    n++;
    counts.update(plainName(a.replaceFirst(_guest, '')), (v) => v + 1, ifAbsent: () => 1);
  }
  if (counts.length >= 2 && counts.values.reduce(math.max) * 2 <= n) return variousArtists;
  return orElse();
}

final _guest = RegExp(r'\s*[(\[]?\b(feat\.?|ft\.|featuring)\s.*$', caseSensitive: false);

Track _track(String root, String path, AudioMeta m, String plainAlbumArtist, [int disc = 0]) {
  final ext = p.extension(path).replaceFirst('.', '').toUpperCase();
  final i = m.info;
  final (sr, bps, kbps, codec) = (i?.sr ?? 0, i?.bps ?? 0, i?.kbps ?? 0.0, i?.codec ?? '');
  final artist = m.tags['ARTIST']?.trim() ?? '';
  return Track(
    _rel(path, root),
    m.tags['TITLE'] ?? cleanTrackName(p.basename(path)),
    i?.dur ?? 0,
    fmt: formatLabel(ext, sr: sr, bps: bps, kbps: kbps, codec: codec),
    quality: qualityOf(ext, sr: sr, bps: bps, kbps: kbps, codec: codec),
    artist: plainName(artist) == plainAlbumArtist ? '' : artist,
    disc: disc,
    loudness: Loudness.fromTags(m.tags),
  );
}

/// A cover's image bytes, or null. A "tag" cover (inside an MP3 or M4A) is fetched by the platform reader instead.
Uint8List? loadCoverBytes(String root, Cover? cover) {
  if (cover == null || cover.kind == 'tag') return null;
  try {
    final f = File(p.join(root, cover.path));
    if (cover.kind == 'file') return f.readAsBytesSync();
    final r = f.openSync();
    try {
      r.setPositionSync(cover.offset);
      return r.readSync(cover.length);
    } finally {
      r.closeSync();
    }
  } on FileSystemException {
    return null;
  }
}

int _discFromPath(String path, String adir) {
  final sub = p.relative(p.dirname(path), from: adir);
  if (!discDir.hasMatch(sub)) return 0;
  return int.parse(RegExp(r'\d+').firstMatch(sub)!.group(0)!);
}

String _rel(String path, String root) => _relative(path, root).split(p.separator).join('/');

/// [path] relative to [dir], as `p.relative` gives it. A path found by listing [dir] is [dir], a separator and the
/// rest, so the rest is cut off as it is, 30 times sooner (a scan asks for every song); anything else, or anything
/// `p.relative` would tidy (a "." or ".." part, a doubled separator), goes to `p.relative` itself.
String _relative(String path, String dir) {
  final sep = p.separator;
  final under = dir.endsWith(sep) ? dir : '$dir$sep';
  if (dir.isEmpty || !p.isAbsolute(dir) || !path.startsWith(under)) return p.relative(path, from: dir);
  final rest = path.substring(under.length);
  if (rest.isEmpty ||
      rest.startsWith(sep) ||
      rest.contains('$sep$sep') ||
      rest.endsWith(sep) ||
      rest == '.' ||
      rest == '..' ||
      rest.startsWith('.$sep') ||
      rest.startsWith('..$sep') ||
      rest.contains('$sep.$sep') ||
      rest.contains('$sep..$sep') ||
      rest.endsWith('$sep.') ||
      rest.endsWith('$sep..')) {
    return p.relative(path, from: dir);
  }
  return rest;
}
