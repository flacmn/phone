// Streaming against the real flacmn deck server (piplayer/phone.py in flacmn-pi), not a stand-in. Skipped unless
// FLACMN_PI is set: run `python -m piplayer.phone --music <folder> --port 18780` on a folder with one album of FLAC
// songs and a cover.jpg, then
//   FLACMN_PI=127.0.0.1:18780 FLACMN_PI_CODE=<the code it prints> flutter test test/pi_stream_test.dart
import 'dart:io';

import 'package:flacmn/sync/receive.dart';
import 'package:flacmn/sync/stream.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  final where = Platform.environment['FLACMN_PI'], code = Platform.environment['FLACMN_PI_CODE'];

  test('pair with flacmn deck, list its albums as streamable, fetch songs whole and resume one cut off', () async {
    final tmp = Directory.systemTemp.createTempSync('pi');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final k = parseAddress(where!)!;
    final client = SyncClient(k);
    addTearDown(client.close);
    final token = await client.pair(code!, 'Test iPhone');
    final albums = await client.albums();
    expect(albums, isNotEmpty);
    // the parts of the desktop's protocol the player doesn't have are left out quietly
    await client.have([]);
    // plays and playlists of its songs it keeps (flacmn-pi phonesync.py)
    final song = {'dir': albums.first.dir, 'path': albums.first.tracks.first.path};
    expect(
      await client.plays([
        {...song, 'at': 1792000000},
      ]),
      1,
    );
    expect(
      await client.plays([
        {...song, 'at': 1792000000},
      ]),
      0,
    );
    final lists = await client.playlists([
      {
        'name': 'Late night',
        'updated': 1792000000,
        'tracks': [song],
      },
    ]);
    expect(lists!.single['name'], 'Late night');
    expect(
      await client.playlists([
        {'id': lists.single['id'], 'deleted': true, 'updated': 1792000001},
      ]),
      isEmpty,
    );
    // the phones paired, this one marked
    final phones = await client.phones();
    expect(phones!.where((x) => x.you).single.device, 'Test iPhone');
    expect(albums.every((a) => a.tracks.isNotEmpty && a.quality.isNotEmpty && a.format.isNotEmpty), isTrue);

    final s = Streamer(p.join(tmp.path, 'stream'), token: (_) => token);
    s.remember(k, albums);
    final a = s.albums().first;
    expect(a.player, isNotEmpty);
    expect(a.tracks.length, albums.first.tracks.length);
    expect(a.cover, isNotNull);
    for (final t in a.tracks) {
      await s.fetch(t.path);
    }
    final sizes = {for (final f in albums.first.files) f.path: f.size};
    for (final t in a.tracks) {
      expect(File(t.path).lengthSync(), sizes[p.basename(t.path)]);
    }

    // a song cut off half way carries on with a Range request and comes out the same
    final first = File(a.tracks.first.path), whole = first.readAsBytesSync();
    first.deleteSync();
    File(p.join(first.parent.path, '.${p.basename(first.path)}.part'))
        .writeAsBytesSync(whole.sublist(0, whole.length ~/ 2));
    await s.fetch(first.path);
    expect(first.readAsBytesSync(), whole);

    // away from home: the encrypted port, its certificate pinned from the pairing answer. Run here, the router
    // isn't asked, so the port is reached on this computer (FLACMN_PI_AWAY, default 8781).
    final info = client.pairedInfo!;
    expect('${info['cert_sha256']}', hasLength(64));
    final port = int.parse(Platform.environment['FLACMN_PI_AWAY'] ?? '8781');
    s.learn(k.id, {
      ...info,
      'away': {...(info['away'] as Map), 'public': '127.0.0.1:$port', 'port': port},
    });
    expect(await s.reach(k.id, (c) async => (await c.albums()).length, awayOnly: true), albums.length);
    final second = File(a.tracks.last.path)..deleteSync();
    await s.reach(
      k.id,
      (c) => c.fetch(albums.first, albums.first.files.firstWhere((f) => f.path == p.basename(second.path)), second),
      awayOnly: true,
    );
    expect(second.lengthSync(), sizes[p.basename(second.path)]);
    s.learn(k.id, {
      ...info,
      'cert_sha256': '00' * 32,
      'away': {'public': '127.0.0.1:$port', 'port': port},
    });
    await expectLater(s.reach(k.id, (c) => c.albums(), awayOnly: true), throwsA(isA<SyncException>()));
  }, skip: where == null || code == null ? 'set FLACMN_PI and FLACMN_PI_CODE to run against flacmn deck' : null);

  // flacmn-pi: CD quality and AAC as ADTS are sent as the deck makes them (chunked), so a song
  // starts within a second instead of after the whole conversion. Needs a second code (FLACMN_PI_CODE2: each code
  // pairs one phone) and the away port as above.
  final code2 = Platform.environment['FLACMN_PI_CODE2'];
  test('copies sent as they\'re made: they start before they\'re whole, and come out whole', () async {
    final tmp = Directory.systemTemp.createTempSync('pi');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final k = parseAddress(where!)!;
    final client = SyncClient(k);
    addTearDown(client.close);
    final token = await client.pair(code2!, 'Test iPhone 2');
    final albums = await client.albums(), info = client.pairedInfo!;
    expect(info['formats'], containsAll(['cd', 'aac256-adts', 'aac128-adts']));
    final album = albums.first, f = album.files.first;

    // CD quality at home: a FLAC whose header already has the song's length
    final cd = File(p.join(tmp.path, 'a.cd.flac'));
    int? firstAt;
    final sw = Stopwatch()..start();
    await client.fetch(album, f, cd, format: 'cd', progress: (n) => firstAt ??= n > 0 ? sw.elapsedMilliseconds : null);
    final head = cd.readAsBytesSync();
    expect(String.fromCharCodes(head.sublist(0, 4)), 'fLaC');
    final v = head.sublist(18, 26).fold<int>(0, (a, b) => a << 8 | b);
    expect(v & ((1 << 36) - 1), greaterThan(0));
    // ignore: avoid_print
    print('cd: first bytes after $firstAt ms, whole after ${sw.elapsedMilliseconds} ms, ${head.length} bytes');

    // away: the phone asks for ADTS, and plays it once its tag and 128 KiB are here
    final port = int.parse(Platform.environment['FLACMN_PI_AWAY'] ?? '8781');
    final s = Streamer(p.join(tmp.path, 'stream'), token: (_) => token)
      ..remember(Computer(id: k.id, name: k.name, host: '127.0.0.1', port: 1), albums) // home doesn't answer
      ..learn(k.id, {
        ...info,
        'away': {...(info['away'] as Map), 'public': '127.0.0.1:$port', 'port': port},
      })
      ..quality = StreamQuality.aac256;
    final arriving = <String>[];
    s.onArriving = arriving.add;
    final a = s.albums().firstWhere((x) => x.title == album.title), path = a.tracks.first.path;
    await s.ready(path);
    await s.fetch(path);
    expect(s.file(path), endsWith('.aac256-adts.aac'));
    expect(s.sentAs(path), 'AAC 256');
    expect(String.fromCharCodes(File(s.file(path)).readAsBytesSync().sublist(0, 3)), 'ID3');
    expect(arriving, [path]);
  }, skip: where == null || code2 == null ? 'set FLACMN_PI and FLACMN_PI_CODE2 to run against flacmn deck' : null);
}
