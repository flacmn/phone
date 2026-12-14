// Keeping the phone in step with desktop flacmn (docs/receive-from-desktop.md, "Keeping the phone in step"): resuming
// a cut-off copy, what From flacmn holds and taking albums off it, the plays and playlists sent, and the computer's
// playlists brought back.
import 'dart:convert';
import 'dart:io';

import 'package:flacmn/library/playlists.dart';
import 'package:flacmn/sync/receive.dart';
import 'package:flacmn/sync/sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// A computer serving one album of [files], answering Range requests; [ranges] records each one asked for.
Future<HttpServer> serve(Map<String, List<int>> files, List<String> ranges, {List<String> remove = const []}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    final res = req.response;
    if (req.uri.path == '/phone/albums') {
      res.write(
        jsonEncode({
          'albums': [
            {
              'id': 'a1',
              'artist': 'Nina Simone',
              'title': 'Pastel Blues',
              'dir': 'Nina Simone/Pastel Blues',
              'files': [
                for (final e in files.entries) {'path': e.key, 'size': e.value.length},
              ],
            },
          ],
          'remove': remove,
        }),
      );
    } else if (req.uri.path == '/phone/file') {
      final bytes = files[req.uri.queryParameters['path']]!;
      final range = req.headers.value('range');
      if (range != null) {
        ranges.add(range);
        final from = int.parse(range.substring(6, range.length - 1));
        res.statusCode = 206;
        res.add(bytes.sublist(from));
      } else {
        res.add(bytes);
      }
    } else {
      res.statusCode = 404;
    }
    await res.close();
  });
  return server;
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('sync'));
  tearDown(() => tmp.deleteSync(recursive: true));

  Computer at(HttpServer s) => Computer(id: 'mac', name: 'flacmn on a Mac', host: '127.0.0.1', port: s.port);

  test('a cut-off copy carries on from where it stopped; files come three at a time', () async {
    final song = List.generate(50000, (i) => i % 251);
    final files = {
      '01.flac': song,
      '02.flac': List.filled(3000, 2),
      '03.flac': List.filled(2000, 3),
      'cover.jpg': [9],
    };
    final ranges = <String>[];
    final server = await serve(files, ranges, remove: ['Nina Simone/Old (AAC 256)']);
    addTearDown(() => server.close(force: true));
    final client = SyncClient(at(server), token: 'tok');
    addTearDown(client.close);
    final [album] = await client.albums();
    expect(client.removals, ['Nina Simone/Old (AAC 256)']);
    final dir = Directory(p.join(tmp.path, 'Nina Simone', 'Pastel Blues'))..createSync(recursive: true);
    File(p.join(dir.path, '.01.flac.part')).writeAsBytesSync(song.sublist(0, 20000)); // left by a copy cut off
    var last = 0;
    await client.download(album, tmp.path, progress: (done, _) => last = done);
    expect(ranges, ['bytes=20000-']); // only the rest was asked for
    expect(File(p.join(dir.path, '01.flac')).readAsBytesSync(), song);
    expect(last, album.size);
    expect(dir.listSync().where((e) => p.basename(e.path).startsWith('.')), isEmpty);
  });

  test('what From flacmn holds, and taking albums off it (never outside it)', () {
    void album(String dir, int bytes) {
      final d = Directory(p.join(tmp.path, dir))..createSync(recursive: true);
      File(p.join(d.path, '01.flac')).writeAsBytesSync(List.filled(bytes, 1));
      File(p.join(d.path, '.02.flac.part')).writeAsBytesSync([1, 2]); // still arriving: not counted
    }

    album('Nina Simone/Pastel Blues', 100);
    album('Nina Simone/Pastel Blues (AAC 256)', 30);
    album('Aphex Twin/Drukqs', 50);
    expect(heldAlbums(tmp.path), [
      (dir: 'Aphex Twin/Drukqs', size: 50),
      (dir: 'Nina Simone/Pastel Blues', size: 100),
      (dir: 'Nina Simone/Pastel Blues (AAC 256)', size: 30),
    ]);
    final outside = Directory(p.join(tmp.parent.path, '${p.basename(tmp.path)}-keep'))..createSync();
    addTearDown(() => outside.deleteSync(recursive: true));
    expect(
      removeAlbums(tmp.path, [
        'Aphex Twin/Drukqs',
        'Nina Simone/Pastel Blues (AAC 256)',
        '../${p.basename(outside.path)}',
        'Nobody/Here',
      ]),
      2,
    );
    expect(outside.existsSync(), isTrue);
    expect(Directory(p.join(tmp.path, 'Aphex Twin')).existsSync(), isFalse); // left empty: gone too
    expect([for (final a in heldAlbums(tmp.path)) a.dir], ['Nina Simone/Pastel Blues']);
  });

  test('plays of songs from From flacmn, newer than the last report', () {
    final into = p.join(tmp.path, 'From flacmn');
    DateTime t(int s) => DateTime.fromMillisecondsSinceEpoch(s * 1000);
    final history = <Play>[
      (path: p.join(into, 'Nina Simone', 'Pastel Blues', '01.flac'), at: t(100)),
      (path: p.join(tmp.path, 'Elsewhere', 'x.flac'), at: t(150)), // not one the computer sent
      (path: p.join(into, 'Nina Simone', 'Pastel Blues', 'CD2', '03.flac'), at: t(200)),
    ];
    final r = playsSince(history, into, 100);
    expect(r.plays, [
      {'dir': 'Nina Simone/Pastel Blues', 'path': 'CD2/03.flac', 'at': 200},
    ]);
    expect(r.newest, 200);
    expect(playsSince(history, into, 200).plays, isEmpty);
  });

  test('playlists both ways: sent with their From flacmn songs, brought back keeping the phone-only songs', () {
    final into = p.join(tmp.path, 'From flacmn');
    String sent(String name) => p.join(into, 'Nina Simone', 'Pastel Blues', name);
    final own = p.join(tmp.path, 'Own', 'x.flac'); // a song only the phone has
    final synced = Playlist('Late night', [sent('01.flac'), own, sent('02.flac')], 'p1', 'mac', 50);
    final fresh = Playlist('On the train', [sent('02.flac')]);
    final phoneOnly = Playlist('Phone songs', [own]);
    final other = Playlist('From the other Mac', [sent('01.flac')], 'p9', 'other', 50);
    final mine = [synced, fresh, phoneOnly, other];
    final out = playlistsToSend(mine, [(id: 'p2', computer: 'mac', updated: 60)], into, 'mac');
    expect(out, [
      {
        'id': 'p1',
        'name': 'Late night',
        'updated': 50,
        'tracks': [
          {'dir': 'Nina Simone/Pastel Blues', 'path': '01.flac'},
          {'dir': 'Nina Simone/Pastel Blues', 'path': '02.flac'},
        ],
      },
      {
        'name': 'On the train',
        'updated': fresh.updated,
        'tracks': [
          {'dir': 'Nina Simone/Pastel Blues', 'path': '02.flac'},
        ],
      },
      {'id': 'p2', 'deleted': true, 'updated': 60},
    ]);
    applyPlaylists(
      mine,
      [
        {
          'id': 'p1',
          'name': 'Later',
          'updated': 70,
          'tracks': [
            {'dir': 'Nina Simone/Pastel Blues', 'path': '02.flac'},
            {'dir': 'Nina Simone/Pastel Blues', 'path': '01.flac'},
          ],
        },
        {
          'id': 'p3',
          'name': 'On the train',
          'updated': 71,
          'tracks': [
            {'dir': 'Nina Simone/Pastel Blues', 'path': '02.flac'},
          ],
        },
        {
          'id': 'p4',
          'name': 'Made on the Mac',
          'updated': 72,
          'tracks': [
            {'dir': 'Nina Simone/Pastel Blues', 'path': '01.flac'},
          ],
        },
      ],
      into,
      'mac',
    );
    expect((synced.name, synced.updated), ('Later', 70));
    expect(synced.tracks, [sent('02.flac'), sent('01.flac'), own]);
    expect((fresh.id, fresh.computer), ('p3', 'mac')); // the one made here now has its id
    expect(mine.map((x) => x.name), ['Later', 'On the train', 'Phone songs', 'From the other Mac', 'Made on the Mac']);
    applyPlaylists(mine, [], into, 'mac'); // deleted on the computer: gone here too
    expect(mine.map((x) => x.name), ['Phone songs', 'From the other Mac']);
  });

  test('Liked songs: one on the phone, sent to every computer and merged with each, never renamed or deleted', () {
    final into = p.join(tmp.path, 'From flacmn');
    String sent(String name) => p.join(into, 'Nina Simone', 'Pastel Blues', name);
    final own = p.join(tmp.path, 'Own', 'x.flac');
    final mine = withLiked([]);
    mine.first.tracks.addAll([sent('01.flac'), own]);
    mine.first.updated = 40;
    for (final computer in ['mac', 'other']) {
      expect(playlistsToSend(mine, [], into, computer), [
        {
          'id': 'liked',
          'name': 'Liked songs',
          'updated': 40,
          'tracks': [
            {'dir': 'Nina Simone/Pastel Blues', 'path': '01.flac'},
          ],
          'marks': [],
        },
      ]);
    }
    applyPlaylists(
      mine,
      [
        {
          'id': 'liked',
          'name': 'Hearts',
          'updated': 70,
          'tracks': [
            {'dir': 'Nina Simone/Pastel Blues', 'path': '02.flac'},
            {'dir': 'Nina Simone/Pastel Blues', 'path': '01.flac'},
          ],
        },
      ],
      into,
      'mac',
    );
    expect((mine.single.name, mine.single.computer, mine.single.updated), ('Liked songs', null, 70));
    expect(mine.single.tracks, [
      sent('02.flac'),
      sent('01.flac'),
      own,
    ], reason: 'the phone-only song kept in its place');
    applyPlaylists(mine, [], into, 'mac'); // a computer that doesn't list it: kept
    expect(mine.single.tracks, hasLength(3));
    // marks: sent for the computer's songs, and the computer's answer decides each song it knows
    mark(mine.single, sent('02.flac'), false, 80);
    mine.single.tracks.remove(sent('02.flac'));
    expect(playlistsToSend(mine, [], into, 'mac').single['marks'], [
      {'dir': 'Nina Simone/Pastel Blues', 'path': '02.flac', 'liked': false, 'at': 80},
    ]);
    applyPlaylists(
      mine,
      [
        {
          'id': 'liked',
          'updated': 90,
          'tracks': [
            {'dir': 'Nina Simone/Pastel Blues', 'path': '03.flac'},
          ],
          'marks': [
            {'dir': 'Nina Simone/Pastel Blues', 'path': '01.flac', 'liked': false, 'at': 85},
            {'dir': 'Nina Simone/Pastel Blues', 'path': '03.flac', 'liked': true, 'at': 86},
          ],
        },
      ],
      into,
      'mac',
    );
    expect(mine.single.tracks, [
      sent('03.flac'),
      own,
    ], reason: '01 unliked on the computer later, 03 liked there, newest first');
    expect(mine.single.marks[sent('01.flac')], (liked: false, at: 85));
    final none = <Playlist>[];
    applyPlaylists(
      none,
      [
        {'id': 'liked', 'name': 'Liked songs', 'updated': 0, 'tracks': []},
      ],
      into,
      'mac',
    );
    expect(none.map((x) => (x.id, x.computer)), [('liked', null)]);
  });

  test('playlist ids, times and deletions survive a restart', () {
    final file = p.join(tmp.path, 'playlists.json');
    savePlaylists(
      file,
      [
        Playlist('Late night', ['/m/1.flac'], 'p1', 'mac', 50),
      ],
      docs: tmp.path,
      deleted: [(id: 'p2', computer: 'mac', updated: 60)],
    );
    final back = loadPlaylistFile(file, docs: tmp.path);
    final [liked, pl] = back.playlists;
    expect(liked.id, 'liked');
    expect((pl.name, pl.id, pl.computer, pl.updated), ('Late night', 'p1', 'mac', 50));
    mark(liked, p.join(tmp.path, 'x.flac'), false, 7);
    savePlaylists(file, back.playlists, docs: tmp.path);
    expect(loadPlaylistFile(file, docs: tmp.path).playlists.first.marks, {
      p.join(tmp.path, 'x.flac'): (liked: false, at: 7),
    });
    expect(back.deleted, [(id: 'p2', computer: 'mac', updated: 60)]);
  });

  test('songs only on one side keep their place (the computer\'s rule)', () {
    bool here(String s) => s.startsWith('x') || s.startsWith('y');
    expect(mergeTracks(['a', 'x', 'b'], ['b', 'a'], here), ['b', 'a', 'x']);
    expect(mergeTracks(['x', 'a', 'b'], ['a', 'b'], here), ['x', 'a', 'b']);
    expect(mergeTracks(['a', 'x', 'y', 'b'], ['a'], here), ['a', 'x', 'y']);
  });
}
