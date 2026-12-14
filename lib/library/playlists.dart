/// Playlists: named lists of tracks, kept in one JSON file; the play queue, kept so it survives the app being closed;
/// and what has been played, when. Tracks are absolute paths, except
/// that those in the app's own Documents folder are stored relative to it, because iOS moves the app's folder when the
/// app is updated.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'rules.dart';

class Playlist {
  Playlist(this.name, [List<String>? tracks, this.id, this.computer, int? updated, Map<String, Mark>? marks])
      : tracks = tracks ?? [],
        marks = marks ?? {},
        updated = updated ?? nowSeconds();
  String name;
  final List<String> tracks;    // absolute paths; a track may no longer exist (moved, or its folder forgotten)
  String? id;                   // its id on desktop flacmn, once synced with it
  String? computer;             // that computer's id
  int updated;                  // when it last changed, seconds since 1970 (the newer edit wins when syncing)
  final Map<String, Mark> marks;  // Liked songs only: each song's last like or unlike, and when (merged song by song)
}

/// A like or an unlike of a song, and when (seconds since 1970).
typedef Mark = ({bool liked, int at});

/// How long an unlike is remembered (so a sync with a computer that still likes the song doesn't bring it back).
const keepUnliked = 180 * 86400;

/// Note on Liked songs that [path] was just liked or unliked; unlikes older than [keepUnliked] are forgotten.
void mark(Playlist liked, String path, bool yes, [int? at]) {
  final now = at ?? nowSeconds();
  liked.marks[path] = (liked: yes, at: now);
  liked.marks.removeWhere((s, m) => m.liked ? !liked.tracks.contains(s) : now - m.at >= keepUnliked);
}

/// Liked songs (owner, 2026-11-25): the playlist with this id, always there and first, never renamed or deleted; a
/// heart on a song puts it at the top (liked) or takes it out. It syncs with every computer under the same id
/// (docs/receive-from-desktop.md, "Liked songs"), so it has no `computer`.
const likedId = 'liked', likedName = 'Liked songs';

bool isLikedList(Playlist pl) => pl.id == likedId;

/// [lists] with Liked songs first (made empty, as never changed, when it isn't there).
List<Playlist> withLiked(List<Playlist> lists) {
  final liked = lists.where(isLikedList).firstOrNull ?? Playlist(likedName, [], likedId, null, 0);
  liked
    ..name = likedName
    ..computer = null;
  return [liked, ...lists.where((pl) => !isLikedList(pl))];
}

/// A synced playlist deleted on the phone, kept until the computer has heard (so it doesn't come back).
typedef DeletedPlaylist = ({String id, String computer, int updated});

int nowSeconds() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

const _docsTag = 'docs:', _streamTag = 'stream:';

/// The cache of songs streamed from flacmn deck (Application Support/stream), set once it's known. Its songs are
/// stored relative to it, as the Documents folder's are, because the app's folders move when the app is updated.
String streamCache = '';

String _stored(String t, String docs) => p.isWithin(docs, t)
    ? '$_docsTag${p.relative(t, from: docs)}'
    : streamCache.isNotEmpty && p.isWithin(streamCache, t) ? '$_streamTag${p.relative(t, from: streamCache)}' : t;
String _read(String t, String docs) => t.startsWith(_docsTag)
    ? p.join(docs, t.substring(_docsTag.length))
    : t.startsWith(_streamTag) && streamCache.isNotEmpty ? p.join(streamCache, t.substring(_streamTag.length)) : t;

/// Write [json] to [file] whole: a crash mid-write leaves the old file.
void _write(String file, Object json) {
  Directory(p.dirname(file)).createSync(recursive: true);
  final tmp = File('$file.tmp');
  tmp.writeAsStringSync(jsonEncode(json));
  tmp.renameSync(file);
}

List<Playlist> loadPlaylists(String file, {required String docs}) => loadPlaylistFile(file, docs: docs).playlists;

/// The playlists, and the synced ones deleted on the phone that the computer hasn't heard about yet.
({List<Playlist> playlists, List<DeletedPlaylist> deleted}) loadPlaylistFile(String file, {required String docs}) {
  try {
    final j = jsonDecode(File(file).readAsStringSync()) as Map<String, Object?>;
    return (
      playlists: withLiked([
        for (final pl in j['playlists'] as List)
          Playlist((pl as Map)['name'] as String, [for (final t in pl['tracks'] as List) _read(t as String, docs)],
              pl['id'] as String?, pl['computer'] as String?, pl['updated'] as int? ?? 0, {
                for (final MapEntry(:key, :value) in ((pl['marks'] as Map?) ?? const {}).entries)
                  _read(key as String, docs): (liked: (value as List)[0] == 1, at: (value[1] as num).toInt()),
              }),
      ]),
      deleted: [
        for (final d in j['deleted'] as List? ?? const [])
          (id: (d as Map)['id'] as String, computer: d['computer'] as String, updated: d['updated'] as int),
      ],
    );
  } on FileSystemException {
    return (playlists: withLiked([]), deleted: []);   // none made yet
  } on Object {                     // unreadable: put it aside rather than let the next save write over it
    _setAside(file);
    return (playlists: withLiked([]), deleted: []);
  }
}

void _setAside(String file) {
  try {
    File(file).renameSync('$file.unreadable-${DateTime.now().millisecondsSinceEpoch}');
  } on FileSystemException {
    // gone already
  }
}

void savePlaylists(String file, List<Playlist> lists, {required String docs, List<DeletedPlaylist> deleted = const []}) =>
    _write(file, {
      'version': 1,
      'playlists': [
        for (final pl in lists)
          {
            'name': pl.name, 'tracks': [for (final t in pl.tracks) _stored(t, docs)], 'updated': pl.updated,
            if (pl.id != null) 'id': pl.id, if (pl.computer != null) 'computer': pl.computer,
            if (pl.marks.isNotEmpty)
              'marks': {for (final MapEntry(:key, :value) in pl.marks.entries) _stored(key, docs): [value.liked ? 1 : 0, value.at]},
          },
      ],
      if (deleted.isNotEmpty)
        'deleted': [for (final d in deleted) {'id': d.id, 'computer': d.computer, 'updated': d.updated}],
    });

/// The play queue as it was left: its tracks, which one was playing and how far into it (seconds); whether it was
/// shuffled, with the order to go back to when shuffle goes off ([order]: null when not shuffled); and the repeat
/// mode (0 off, 1 the queue, 2 the song). Files from before 2026-12-04 have none of the last three.
typedef SavedQueue = ({List<String> tracks, int index, double position, List<String>? order, int repeat});

SavedQueue? loadQueue(String file, {required String docs}) {
  try {
    final j = jsonDecode(File(file).readAsStringSync()) as Map<String, Object?>;
    final tracks = [for (final t in j['tracks'] as List) _read(t as String, docs)];
    if (tracks.isEmpty) return null;
    final order = j['order'] as List?;
    return (tracks: tracks, index: (j['index'] as int).clamp(0, tracks.length - 1),
        position: (j['position'] as num).toDouble(),
        order: order == null ? null : [for (final t in order) _read(t as String, docs)],
        repeat: ((j['repeat'] as int?) ?? 0).clamp(0, 2));
  } on Object {                     // none saved yet, or unreadable: start with an empty queue
    return null;
  }
}

void saveQueue(String file, SavedQueue q, {required String docs}) => _write(file, {
      'version': 1, 'index': q.index, 'position': q.position,
      'tracks': [for (final t in q.tracks) _stored(t, docs)],
      if (q.order != null) 'order': [for (final t in q.order!) _stored(t, docs)],
      if (q.repeat != 0) 'repeat': q.repeat,
    });

/// One song played: which, and when.
typedef Play = ({String path, DateTime at});

/// How many plays the history keeps, the newest.
const historyLength = 2000;

/// Songs played, oldest first.
List<Play> loadHistory(String file, {required String docs}) {
  try {
    final j = jsonDecode(File(file).readAsStringSync()) as Map<String, Object?>;
    return [
      for (final e in j['plays'] as List)
        (path: _read((e as List)[0] as String, docs), at: DateTime.fromMillisecondsSinceEpoch((e[1] as int) * 1000)),
    ];
  } on FileSystemException {
    return [];                      // nothing played yet
  } on Object {
    _setAside(file);
    return [];
  }
}

void saveHistory(String file, List<Play> plays, {required String docs}) => _write(file, {
      'version': 1,
      'plays': [for (final e in plays) [_stored(e.path, docs), e.at.millisecondsSinceEpoch ~/ 1000]],
    });

// ---- M3U (feature audit 2026-12-04, §3 D: playlists in and out as M3U8)

/// A song as an M3U line gives it: where it was, and what its `#EXTINF` said (artist and title, seconds; -1 unknown).
typedef M3uEntry = ({String location, String artist, String title, int seconds});

/// An M3U file's text: UTF-8 (an .m3u8, or an .m3u written as UTF-8), else Latin-1 (an old .m3u); a BOM is dropped.
String decodeM3u(List<int> bytes) {
  String t;
  try {
    t = utf8.decode(bytes);
  } on FormatException {
    t = latin1.decode(bytes);
  }
  return t.startsWith('﻿') ? t.substring(1) : t;
}

/// The songs an M3U or M3U8 lists, in order. `#EXTINF:<seconds>[ attributes],<Artist> - <Title>` goes with the next
/// location; other `#` lines are skipped.
List<M3uEntry> parseM3u(String text) {
  final out = <M3uEntry>[];
  var artist = '', title = '', seconds = -1;
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('#')) {
      if (line.toUpperCase().startsWith('#EXTINF:')) {
        final rest = line.substring(8), comma = rest.indexOf(',');
        final head = comma < 0 ? rest : rest.substring(0, comma);
        final name = comma < 0 ? '' : rest.substring(comma + 1).trim();
        seconds = int.tryParse(RegExp(r'^\s*(-?\d+)').firstMatch(head)?.group(1) ?? '') ?? -1;
        final dash = name.indexOf(' - ');
        (artist, title) = dash < 0 ? ('', name) : (name.substring(0, dash).trim(), name.substring(dash + 3).trim());
      }
      continue;
    }
    out.add((location: line, artist: artist, title: title, seconds: seconds));
    artist = title = '';
    seconds = -1;
  }
  return out;
}

/// [location]'s parts, folded for matching: a file:// URL or a percent-encoded path decoded ([decode]), Windows
/// backslashes and drive letters, "." and ".." gone. Null for a web address.
List<String>? _locationParts(String location, {bool decode = false}) {
  var s = location.trim();
  final url = RegExp(r'^file:', caseSensitive: false).hasMatch(s);
  if (url) {
    s = s.substring(5).replaceFirst(RegExp(r'^//(localhost)?', caseSensitive: false), '');
  } else if (RegExp(r'^[a-z][a-z0-9+.-]+://', caseSensitive: false).hasMatch(s)) {
    return null;                                         // http(s), rtsp: not a file
  }
  if (url || decode) {
    try {
      s = Uri.decodeFull(s);
    } on ArgumentError {
      // a stray "%": keep it as written
    }
  }
  return [
    for (final part in s.replaceAll(r'\', '/').split('/'))
      if (part.isNotEmpty && part != '.' && part != '..' && !RegExp(r'^[a-zA-Z]:$').hasMatch(part)) plainName(part),
  ];
}

String _stem(String name) {
  final dot = name.lastIndexOf('.');
  return dot > 0 ? name.substring(0, dot) : name;
}

/// A song in the library an M3U line may name: its absolute path, who it's by and its title.
typedef M3uSong = ({String path, String artist, String title});

/// Finds an M3U's songs in the library: by the end of their path (a playlist written relative to the music folder,
/// to the playlist's own folder, or with a computer's absolute path all end in the same "Artist/Album/01 - Song.flac"),
/// then by the `#EXTINF` artist and title. A song in another format (the desktop's AAC copy of a FLAC) matches by name
/// without its extension.
class M3uMatcher {
  M3uMatcher(Iterable<M3uSong> songs) {
    for (final s in songs) {
      final parts = [for (final x in p.split(s.path)) if (x != p.separator) plainName(x)];
      if (parts.isEmpty) continue;
      final song = (path: s.path, parts: parts);
      (_byStem[_stem(parts.last)] ??= []).add(song);
      (_byName['${plainName(s.artist)}\u0000${plainName(s.title)}'] ??= []).add(s.path);
      (_byTitle[plainName(s.title)] ??= []).add(s.path);
    }
  }

  final _byStem = <String, List<({String path, List<String> parts})>>{};
  final _byName = <String, List<String>>{}, _byTitle = <String, List<String>>{};

  /// The library's song for [e], or null when it isn't on this phone.
  String? find(M3uEntry e) =>
      _byPath(e, _locationParts(e.location)) ??
      (e.location.contains('%') ? _byPath(e, _locationParts(e.location, decode: true)) : null) ??
      _byTags(e);

  String? _byPath(M3uEntry e, List<String>? want) {
    if (want == null || want.isEmpty) return null;
    final cands = _byStem[_stem(want.last)];
    if (cands == null) return null;
    var best = <({String path, List<String> parts})>[];
    var top = 0;
    for (final c in cands) {
      var k = 1;                                         // the name matches; then how many folders above it
      while (k < want.length && k < c.parts.length && want[want.length - 1 - k] == c.parts[c.parts.length - 1 - k]) {
        k++;
      }
      final score = k * 2 + (want.last == c.parts.last ? 1 : 0);      // the same extension breaks a tie
      if (score > top) {
        top = score;
        best = [c];
      } else if (score == top) {
        best.add(c);
      }
    }
    // a folder matched too: the first (the phone's own copy comes before a deck's); else only the file's name, which
    // many albums share ("01.flac"): kept when it's the one song so named, and the #EXTINF doesn't say otherwise
    if (top >= 4) return best.first.path;
    final named = e.title.isEmpty ? best : best.where((c) => _tagsAgree(e, c.path)).toList();
    return named.length == 1 || (named.isNotEmpty && e.title.isNotEmpty) ? named.first.path : null;
  }

  bool _tagsAgree(M3uEntry e, String path) => _byTitle[plainName(e.title)]?.contains(path) ?? false;  // the title

  String? _byTags(M3uEntry e) {
    if (e.title.isEmpty) return null;
    if (e.artist.isNotEmpty) return _byName['${plainName(e.artist)}\u0000${plainName(e.title)}']?.first;
    final t = _byTitle[plainName(e.title)];
    return t != null && t.length == 1 ? t.first : null;    // a title alone, only when one song has it
  }
}

/// A song's path in an exported M3U: its album folder as the computer offered it ("Artist/Album/01 - Song.flac") for
/// one received from desktop flacmn ([into]) or streamed from a deck ([stream], under one folder per deck), else
/// relative to the music folder it's in ([folders], the app's own first), else as it is. Always with "/".
String m3uPath(String abs, {required List<String> folders, String into = '', String stream = ''}) {
  String rel(String from) => p.split(p.relative(abs, from: from)).join('/');
  if (into.isNotEmpty && p.isWithin(into, abs)) return rel(into);
  if (stream.isNotEmpty && p.isWithin(stream, abs)) {
    final parts = p.split(p.relative(abs, from: stream));
    return parts.length > 1 ? parts.skip(1).join('/') : parts.join('/');
  }
  String? root;
  for (final f in folders) {
    if (p.isWithin(f, abs) && (root == null || f.length > root.length)) root = f;
  }
  return root == null ? abs : rel(root);
}

/// An exported playlist's text: `#EXTM3U`, its name, and per song `#EXTINF:<seconds>,<Artist> - <Title>` and its
/// path. A song no longer in the library ([song] null) keeps its path, without `#EXTINF`. Written as UTF-8 (.m3u8).
String m3uText(String name, List<({String path, M3uSong? song, double seconds})> songs) {
  String one(String s) => s.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
  final b = StringBuffer('#EXTM3U\n#PLAYLIST:${one(name)}\n');
  for (final s in songs) {
    if (s.song case final t?) {
      b.write('#EXTINF:${s.seconds.round()},${t.artist.isEmpty ? one(t.title) : '${one(t.artist)} - ${one(t.title)}'}\n');
    }
    b.write('${s.path}\n');
  }
  return b.toString();
}

/// A playlist's name from an M3U's file name ("Road trip.m3u8" is "Road trip").
String m3uName(String file) {
  var n = p.basename(file);
  for (final ext in ['.m3u8', '.m3u']) {
    if (n.toLowerCase().endsWith(ext)) n = n.substring(0, n.length - ext.length);
  }
  return n.trim();
}

/// A file name for [name]'s export: what Files and Windows refuse becomes "-".
String m3uFileName(String name) {
  final n = name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '-').trim();
  return '${n.isEmpty || n.startsWith('.') ? 'Playlist' : n}.m3u8';
}
