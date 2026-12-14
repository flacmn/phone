/// Sending albums on the phone to flacmn deck, kept on its own SD card (owner, 2026-11-09: "Give users the option to
/// send the albums to the onboard sd card"; flacmn-pi docs/receive-albums.md). The deck's phone service takes each
/// file with a PUT (its length given: the deck's server doesn't read chunked bodies), says what it has already, so a
/// cut-off send carries on where it stopped, and reads the album into its library once told it's done. At home only:
/// the deck doesn't take albums on its away port.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

import 'receive.dart';

/// The kinds of file the deck keeps (docs/receive-albums.md): audio, images, cue sheets, rip logs, notes and booklets.
final sendable = RegExp(r'\.(flac|m4a|mp3|wav|aif|aiff|ogg|opus|wv|ape|dsf|jpg|jpeg|png|webp|cue|log|txt|pdf)$',
    caseSensitive: false);

/// One folder name as the deck takes it, cleaned as desktop flacmn's `names.folder_component`: no separators or
/// characters a file system refuses, never "." or ".." or a leading dot, at most 150 characters.
String folderComponent(String name) {
  var s = name.replaceAll('/', '-').replaceAll(RegExp(r'[\x00-\x1f<>:"|?*\\]'), '_').trim();
  s = s.replaceFirst(RegExp(r'\.+$'), '').replaceFirst(RegExp(r'^[. ]+'), '').replaceAll(RegExp(r'\s+'), ' ');
  if (s.length > 150) s = s.substring(0, 150);
  return s.isEmpty ? '_' : s;
}

/// The album's folder on the deck: "Artist/Album".
String deckAlbum(String artist, String title) => '${folderComponent(artist)}/${folderComponent(title)}';

/// What to send of the album in [dir] whose songs are [tracks]: its songs, and beside them (in its folder and in each
/// folder holding songs: a disc's) its covers, scans, cue sheets and logs, and the labels file the phone keeps
/// (`.flacmn.json`). Each as (its path inside the album, with "/", the file). Hidden files and half-copied ones are
/// left out.
List<(String, File)> albumFiles(String dir, Iterable<String> tracks) {
  final out = <String, File>{};
  void add(String path) {
    final rel = p.split(p.relative(path, from: dir)).join('/');
    if (rel.startsWith('..') || p.isAbsolute(rel)) return;
    if (rel.split('/').any((x) => x.startsWith('.') && x != '.flacmn.json')) return;
    out[rel] = File(path);
  }
  final folders = {dir};
  for (final t in tracks) {
    if (!p.isWithin(dir, t)) continue;
    add(t);
    folders.add(p.dirname(t));
  }
  for (final f in folders) {
    try {
      for (final e in Directory(f).listSync()) {
        if (e is! File) continue;
        final name = p.basename(e.path);
        if (name == '.flacmn.json' && f == dir || !name.startsWith('.') && sendable.hasMatch(name)) add(e.path);
      }
    } on FileSystemException {
      // only the songs, then
    }
  }
  final list = [for (final e in out.entries) (e.key, e.value)]..sort((a, b) => a.$1.compareTo(b.$1));
  return list;
}

/// Send [files] to the deck as [album] ("Artist/Album") through [client], skipping those it has at the same size,
/// then tell it the album is done. [progress] has bytes sent (or skipped) of the whole.
Future<void> sendAlbum(SyncClient client, String album, List<(String, File)> files,
    {void Function(int done, int total)? progress, bool Function()? cancelled}) async {
  final sizes = {for (final (rel, f) in files) rel: await f.length()};
  final total = sizes.values.fold(0, (a, b) => a + b);
  final have = await client.deckHas(album);
  var done = 0;
  progress?.call(0, total);
  for (final (rel, f) in files) {
    if (cancelled?.call() ?? false) throw const SyncException('Stopped', stopped: true);
    final size = sizes[rel]!;
    if (have[rel] != size) {
      final before = done;
      await client.sendFile(album, rel, f, cancelled: cancelled, progress: (n) => progress?.call(before + n, total));
    }
    done += size;
    progress?.call(done, total);
  }
  await client.deckDone(album);
}
