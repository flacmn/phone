// flacmn deck as the output: DeckRemote against a stand-in deck following flacmn-pi docs/phone-remote.md, and the
// streamer's naming of songs both ways.
import 'dart:convert';
import 'dart:io';

import 'package:flacmn/app/deck_remote.dart';
import 'package:flacmn/sync/receive.dart';
import 'package:flacmn/sync/stream.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const songs = ['01 Be My Husband.flac', '02 Nobody.flac', '03 Sinnerman.flac'];

/// A deck that keeps a queue and a place, as MPD would, and answers `/phone/remote`.
Future<(HttpServer, List<Map<String, Object?>>)> deck() async {
  final asked = <Map<String, Object?>>[];
  var queue = <Map<String, Object?>>[], index = 0, state = 'stop', volume = 40, elapsed = 0.0;
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    final res = req.response;
    if (req.headers.value('authorization') != 'Bearer tok') {
      res.statusCode = 401;
    } else if (req.uri.path == '/phone/albums') {
      res.write(
        jsonEncode({
          'albums': [
            {
              'id': 'p1',
              'artist': 'Nina Simone',
              'title': 'Pastel Blues',
              'dir': 'Nina Simone/Pastel Blues',
              'files': [
                for (final s in songs) {'path': s, 'size': 100},
              ],
              'tracks': [
                for (final s in songs) {'path': s, 'title': p.basenameWithoutExtension(s), 'dur': 200},
              ],
            },
          ],
        }),
      );
    } else if (req.uri.path == '/phone/remote') {
      if (req.method == 'POST') {
        final body = jsonDecode(await utf8.decodeStream(req)) as Map<String, Object?>;
        asked.add(body);
        switch (body['do']) {
          case 'queue':
            queue = [for (final x in body['songs'] as List) Map<String, Object?>.from(x as Map)];
            index = body['at'] as int;
            elapsed = (body['position'] as num?)?.toDouble() ?? 0;
            state = 'play';
          case 'toggle':
            state = state == 'play' ? 'pause' : 'play';
          case 'next':
            index++;
          case 'index':
            index = body['index'] as int;
          case 'volume':
            volume = body['volume'] as int;
          case 'album':
            res.statusCode = 404;
            res.write(jsonEncode({'detail': "the deck doesn't have that album"}));
            return res.close();
        }
      }
      res.write(
        jsonEncode({
          'state': state,
          'index': index,
          'elapsed': elapsed,
          'duration': 200,
          'volume': volume,
          'album': queue.isEmpty ? null : queue[index]['album'],
          'path': queue.isEmpty ? null : queue[index]['path'],
          'title': '',
          'artist': '',
          'album_title': '',
          'queue': queue,
        }),
      );
    } else {
      res.statusCode = 404;
    }
    await res.close();
  });
  return (server, asked);
}

void main() {
  HttpOverrides.global = null;
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('deck'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('the queue goes to the deck, and its answers name the library\'s songs', () async {
    final (server, asked) = await deck();
    addTearDown(() => server.close(force: true));
    final k = Computer(id: 'pi', name: 'flacmn deck', host: '127.0.0.1', port: server.port);
    final s = Streamer(p.join(tmp.path, 'stream'), token: (_) => 'tok')
      ..remember(k, await SyncClient(k, token: 'tok').albums(), deck: true);
    final [a] = s.albums();
    // the library's paths and the deck's names for them, both ways
    final named = [for (final t in a.tracks) s.songOn('pi', t.path)!];
    expect(named.map((x) => x.path), songs);
    expect(named.every((x) => x.album == 'p1'), isTrue);
    expect(s.pathOf('pi', 'p1', songs[1]), a.tracks[1].path);
    expect(s.songOn('other', a.tracks[0].path), isNull); // another deck's songs aren't this one's

    final r = DeckRemote(s, 'pi');
    addTearDown(r.dispose);
    await r.queue(named, 1, position: 30);
    expect(r.error, isNull);
    expect(asked.last, {
      'do': 'queue',
      'at': 1,
      'position': 30.0,
      'songs': [
        for (final x in named) {'album': 'p1', 'path': x.path},
      ],
    });
    expect(r.state!.playing, isTrue);
    expect(r.state!.index, 1);
    expect([for (final q in r.state!.queue) s.pathOf('pi', q.album!, q.path!)], [for (final t in a.tracks) t.path]);
    expect(r.elapsed, greaterThanOrEqualTo(30));

    final pausing = r.toggle(); // shown at once, the queue kept
    expect(r.state!.playing, isFalse);
    expect(r.state!.queue, hasLength(a.tracks.length));
    await pausing;
    expect(r.state!.playing, isFalse);
    await r.index(2);
    expect(r.state!.index, 2);
    await r.setVolume(70);
    expect(r.volume, 70);
    expect(asked.map((x) => x['do']), ['queue', 'toggle', 'index', 'volume']);
  });

  test('a deck that refuses or isn\'t there says so in words', () async {
    final (server, _) = await deck();
    final k = Computer(id: 'pi', name: 'flacmn deck', host: '127.0.0.1', port: server.port);
    final s = Streamer(p.join(tmp.path, 'stream'), token: (_) => 'tok')
      ..remember(k, await SyncClient(k, token: 'tok').albums(), deck: true);
    final r = DeckRemote(s, 'pi');
    addTearDown(r.dispose);
    final [a] = s.albums();
    await r.play(a);
    expect(r.error, contains('Not on the Deck any more'));
    await server.close(force: true);
    await r.next();
    expect(r.error, contains('off, or not on this Wi-Fi'));
  });

  test('a read that goes unanswered now and then isn\'t said; one that keeps failing is, once', () async {
    final (server, _) = await deck();
    final k = Computer(id: 'pi', name: 'flacmn deck', host: '127.0.0.1', port: server.port);
    final s = Streamer(p.join(tmp.path, 'stream'), token: (_) => 'tok')
      ..remember(k, await SyncClient(k, token: 'tok').albums(), deck: true);
    final r = DeckRemote(s, 'pi');
    addTearDown(r.dispose);
    await r.readNow();
    expect(r.error, isNull);
    await server.close(force: true);
    await r.readNow();
    await r.readNow();
    expect(r.error, isNull, reason: 'two in a row: a moment\'s hold-up');
    await r.readNow();
    expect(r.error, contains('off, or not on this Wi-Fi'));
  });
}
