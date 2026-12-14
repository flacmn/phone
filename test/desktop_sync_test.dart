// The phone's sync against the real desktop flacmn (its phone link, gui/phonelink.py in flacmn-desktop), not a
// stand-in. Skipped unless FLACMN_DESKTOP is set: run the link on a small library with the code 123456, two albums on
// the phone (Ann/Alpha, Bob/Beta), "Old/Gone (AAC 256)" to remove and a playlist "Desk list" with Alpha 01, a song
// not sent and Beta 02; then
//   FLACMN_DESKTOP=127.0.0.1:8877 FLACMN_DESKTOP_DATA=<its data folder> flutter test test/desktop_sync_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:flacmn/library/playlists.dart';
import 'package:flacmn/sync/receive.dart';
import 'package:flacmn/sync/sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  final where = Platform.environment['FLACMN_DESKTOP'], data = Platform.environment['FLACMN_DESKTOP_DATA'];

  test(
    'receive, resume, remove, report, plays and playlists with desktop flacmn',
    () async {
      final tmp = Directory.systemTemp.createTempSync('desk');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final into = p.join(tmp.path, 'From flacmn');
      final k = parseAddress(where!)!;
      final client = SyncClient(k);
      addTearDown(client.close);
      await client.pair('123456', 'Test iPhone');
      final albums = await client.albums();
      expect([for (final a in albums) a.dir], ['Ann/Alpha', 'Bob/Beta']);
      expect(client.removals, ['Old/Gone (AAC 256)']);

      // a copy of Alpha's first song cut off half way, as if the Wi-Fi dropped
      final alpha = albums.first, first = alpha.files.firstWhere((f) => f.path.endsWith('.flac'));
      final whole = await () async {
        final c = SyncClient(k, token: client.token);
        final t = Directory.systemTemp.createTempSync('whole');
        await c.download(OfferedAlbum(id: alpha.id, artist: '', title: '', dir: 'x/y', files: [first]), t.path);
        final b = File(p.join(t.path, 'x', 'y', first.path)).readAsBytesSync();
        c.close();
        t.deleteSync(recursive: true);
        return b;
      }();
      final dir = Directory(p.join(into, 'Ann', 'Alpha'))..createSync(recursive: true);
      File(p.join(dir.path, '.${first.path}.part')).writeAsBytesSync(whole.sublist(0, whole.length ~/ 2));
      for (final a in albums) {
        await client.download(a, into);
      }
      expect(File(p.join(dir.path, first.path)).readAsBytesSync(), whole); // resumed, and whole

      Directory(p.join(into, 'Old', 'Gone (AAC 256)')).createSync(recursive: true);
      expect(removeAlbums(into, client.removals), 1);
      await client.have(heldAlbums(into));
      final onPhone = jsonDecode(File(p.join(data!, 'on-phone.json')).readAsStringSync()) as Map;
      expect(onPhone['remove'], isEmpty); // the computer knows it's gone
      expect(
        [for (final a in (onPhone['have'] as Map)['Test iPhone'] as List) (a as Map)['dir']],
        ['Ann/Alpha', 'Bob/Beta'],
      );

      final song = p.join(into, 'Ann', 'Alpha', first.path);
      final played = playsSince([(path: song, at: DateTime.fromMillisecondsSinceEpoch(1792000000000))], into, 0);
      expect(await client.plays(played.plays), 1);
      expect(await client.plays(played.plays), 0); // not counted twice

      final beta1 = p.join(into, 'Bob', 'Beta', albums[1].files.firstWhere((f) => f.path.endsWith('.flac')).path);
      final own = p.join(tmp.path, 'Own', 'mine.flac');
      final mine = [
        Playlist('On the train', [beta1, own]),
      ];
      final theirs = await client.playlists(playlistsToSend(mine, [], into, 'mac'));
      applyPlaylists(mine, theirs!, into, 'mac');
      expect(mine.map((x) => x.name), ['On the train', 'Desk list']);
      expect(mine.first.id, isNotNull); // the computer gave it an id
      expect(mine.first.tracks, [beta1, own]);
      expect(mine.last.tracks.map(p.basename), ['01.flac', '02.flac']); // the song not sent stays on the computer
      final desk = jsonDecode(File(p.join(data, 'playlists.json')).readAsStringSync()) as Map;
      expect([for (final pl in desk['playlists'] as List) (pl as Map)['name']], ['Desk list', 'On the train']);
    },
    skip: where == null || data == null
        ? 'set FLACMN_DESKTOP and FLACMN_DESKTOP_DATA to run against desktop flacmn'
        : false,
  );
}
