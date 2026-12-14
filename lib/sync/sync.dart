/// Keeping the phone in step with desktop flacmn (docs/receive-from-desktop.md, "Keeping the phone in step"): what
/// From flacmn holds, taking albums off it, the plays and the playlists to send, and putting the computer's playlists
/// back together with the songs only the phone has. Plain functions over files and lists, so they're tested without
/// a phone; `Receiver.sync` runs them.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

import '../library/playlists.dart';
import 'receive.dart';

/// The albums in [into] (From flacmn), as "Artist/Album" with the bytes of their files ("." files, such as a copy
/// still arriving, left out).
List<({String dir, int size})> heldAlbums(String into) {
  final out = <({String dir, int size})>[];
  final root = Directory(into);
  if (!root.existsSync()) return out;
  bool shown(FileSystemEntity e) => !p.basename(e.path).startsWith('.');
  for (final artist in root.listSync().whereType<Directory>().where(shown)) {
    for (final album in artist.listSync().whereType<Directory>().where(shown)) {
      var size = 0;
      for (final f in album.listSync(recursive: true).whereType<File>()) {
        if (!p.split(p.relative(f.path, from: album.path)).any((part) => part.startsWith('.'))) size += f.lengthSync();
      }
      out.add((dir: '${p.basename(artist.path)}/${p.basename(album.path)}', size: size));
    }
  }
  return out..sort((a, b) => a.dir.compareTo(b.dir));
}

/// Delete these albums ("Artist/Album") from [into], and an artist folder left empty. Only inside [into]: a name that
/// would leave it is skipped. Returns how many were deleted.
int removeAlbums(String into, List<String> dirs) {
  var n = 0;
  for (final d in dirs) {
    final rel = safeRelative(d);
    if (rel == null) continue;
    final dir = Directory(p.join(into, rel));
    if (!dir.existsSync()) continue;
    dir.deleteSync(recursive: true);
    n++;
    final artist = dir.parent;
    if (p.isWithin(into, artist.path) && artist.existsSync() && artist.listSync().every(_hidden)) {
      artist.deleteSync(recursive: true);
    }
  }
  return n;
}

bool _hidden(FileSystemEntity e) => p.basename(e.path).startsWith('.');

/// A song in [into] as the computer names it: its album's folder ("Artist/Album") and its path inside it; null for a
/// song elsewhere on the phone.
({String dir, String path})? songOf(String path, String into) {
  if (!p.isWithin(into, path)) return null;
  final parts = p.split(p.relative(path, from: into));
  if (parts.length < 3) return null;
  return (dir: '${parts[0]}/${parts[1]}', path: parts.skip(2).join('/'));
}

String pathOf(String into, String dir, String path) => p.joinAll([into, ...dir.split('/'), ...path.split('/')]);

/// The plays of songs from From flacmn newer than [since] (seconds), and the newest one's time.
({List<Map<String, Object>> plays, int newest}) playsSince(List<Play> history, String into, int since) {
  final out = <Map<String, Object>>[];
  var newest = since;
  for (final e in history) {
    final at = e.at.millisecondsSinceEpoch ~/ 1000;
    final s = songOf(e.path, into);
    if (s == null || at <= since) continue;
    out.add({'dir': s.dir, 'path': s.path, 'at': at});
    if (at > newest) newest = at;
  }
  return (plays: out, newest: newest);
}

/// The phone's playlists to send to [computer]: those synced with it, and new ones with songs from From flacmn, each
/// with only those songs; then the synced ones deleted here.
List<Map<String, Object?>> playlistsToSend(
  List<Playlist> mine,
  List<DeletedPlaylist> deleted,
  String into,
  String computer,
) {
  final out = <Map<String, Object?>>[];
  for (final pl in mine) {
    final songs = [for (final t in pl.tracks) ?songOf(t, into)];
    final ours = isLikedList(pl) || (pl.computer == computer && pl.id != null); // Liked songs goes to every computer
    if (!ours && (pl.id != null || songs.isEmpty)) continue; // another computer's, or only the phone's songs
    out.add({
      if (ours) 'id': pl.id,
      'name': pl.name,
      'updated': pl.updated,
      'tracks': [
        for (final s in songs) {'dir': s.dir, 'path': s.path},
      ],
      if (isLikedList(pl)) // each like and unlike, with its time: the computer merges song by song
        'marks': [
          for (final MapEntry(:key, :value) in pl.marks.entries)
            if (songOf(key, into) case final s?) {'dir': s.dir, 'path': s.path, 'liked': value.liked, 'at': value.at},
        ],
    });
  }
  for (final d in deleted.where((d) => d.computer == computer)) {
    out.add({'id': d.id, 'deleted': true, 'updated': d.updated});
  }
  return out;
}

/// Bring the computer's playlists ([theirs], after its merge) into the phone's. A synced playlist takes the computer's
/// name and songs, keeping in place the songs only the phone has (not from From flacmn); one made here and just sent
/// gets its id (matched by name); one new from the computer is added; one the computer no longer has is deleted here.
void applyPlaylists(List<Playlist> mine, List<Map<String, Object?>> theirs, String into, String computer) {
  final seen = <String>{};
  for (final t in theirs) {
    final id = '${t['id']}';
    seen.add(id);
    final tracks = [
      for (final s in t['tracks'] as List? ?? const []) pathOf(into, '${(s as Map)['dir']}', '${s['path']}'),
    ];
    final name = '${t['name'] ?? ''}';
    final updated = (t['updated'] as num?)?.toInt() ?? nowSeconds();
    if (id == likedId) {
      // one Liked songs on the phone, merged with each computer's; its name kept. The computer has already merged the
      // phone's marks song by song (its answer is the result), so it decides every song it knows (in its list or its
      // marks); the rest (the phone's own, another computer's) keep their place
      var liked = mine.where(isLikedList).firstOrNull;
      if (liked == null) mine.insert(0, liked = Playlist(likedName, [], likedId, null, 0));
      final marks = <String, Mark>{
        for (final m in t['marks'] as List? ?? const [])
          pathOf(into, '${(m as Map)['dir']}', '${m['path']}'): (
            liked: m['liked'] == true,
            at: (m['at'] as num).toInt(),
          ),
      };
      final known = {...tracks, ...marks.keys};
      final merged = mergeTracks(liked.tracks, tracks, (s) => !known.contains(s));
      liked.marks.addAll(marks);
      // newest liked first (stable: songs with no mark keep their order, after the rest)
      final pos = {for (final (i, s) in merged.indexed) s: i};
      int when(String s) => liked!.marks[s]?.at ?? 0;
      merged.sort((a, b) => when(a) != when(b) ? when(b).compareTo(when(a)) : pos[a]!.compareTo(pos[b]!));
      liked
        ..updated = updated
        ..tracks.clear()
        ..tracks.addAll(merged);
      continue;
    }
    var pl =
        mine.where((x) => x.computer == computer && x.id == id).firstOrNull ??
        mine.where((x) => x.id == null && x.name == name && x.tracks.any((s) => songOf(s, into) != null)).firstOrNull;
    if (pl == null) {
      mine.add(Playlist(name, tracks, id, computer, updated));
      continue;
    }
    final merged = mergeTracks(pl.tracks, tracks, (s) => songOf(s, into) == null);
    pl
      ..id = id
      ..computer = computer
      ..name = name
      ..updated = updated
      ..tracks.clear()
      ..tracks.addAll(merged);
  }
  mine.removeWhere((x) => x.computer == computer && x.id != null && !isLikedList(x) && !seen.contains(x.id));
}

/// [incoming] (songs both sides have, in the other side's order), with this side's own songs ([onlyHere]) kept, each
/// after the song it followed here. The same rule as the computer's `phonesync.merge_tracks`.
List<String> mergeTracks(List<String> here, List<String> incoming, bool Function(String) onlyHere) {
  final out = [...incoming];
  var pos = 0;
  for (final t in here) {
    if (!onlyHere(t)) {
      final i = out.indexOf(t);
      if (i >= 0) pos = i + 1;
    } else {
      out.insert(pos++, t);
    }
  }
  return out;
}
