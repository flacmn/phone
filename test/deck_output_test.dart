// Playing on the Deck (Now playing's speaker button) and a song it hasn't got (owner, 2026-12-03, on the iPhone: "when I
// select the deck as a speaker on a song that isn't on the deck the app breaks and any song I click on says 'None of
// these are on the deck' even after forgetting the connected deck"). A song the Deck lacks plays here instead; coming
// back to the phone doesn't wait on the Deck's answer; forgetting the Deck playing brings the music back here.
import 'dart:convert';
import 'dart:io';

import 'package:flacmn/app/collection.dart';
import 'package:flacmn/sync/receive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// A Deck with one album (p1) that answers `/phone/remote` as MPD would, or a computer offering album c1.
Future<HttpServer> standIn({required bool deck, List<String>? asked}) async {
  var queue = <Object?>[], index = 0, state = 'stop';
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    final res = req.response;
    asked?.add(req.uri.path);
    if (req.uri.path == '/phone/albums') {
      final (id, dir, song) = deck ? ('p1', 'Nina Simone/Pastel Blues', '01 Be My Husband.flac')
          : ('c1', 'Bill Evans/Waltz for Debby', '01 My Foolish Heart.flac');
      res.write(jsonEncode({
        'albums': [
          {'id': id, 'artist': dir.split('/').first, 'title': dir.split('/').last, 'dir': dir,
            'files': [{'path': song, 'size': 100}], 'tracks': [{'path': song, 'title': 'One', 'dur': 200}]},
        ],
      }));
    } else if (deck && req.uri.path == '/phone/remote') {
      if (req.method == 'POST') {
        final body = jsonDecode(await utf8.decodeStream(req)) as Map<String, Object?>;
        if (body['do'] == 'queue') {
          queue = body['songs'] as List;
          index = body['at'] as int;
          state = 'play';
        } else if (body['do'] == 'toggle') {
          state = state == 'play' ? 'pause' : 'play';
        }
      }
      res.write(jsonEncode({'state': state, 'index': index, 'elapsed': 0, 'duration': 200, 'volume': 40,
        'title': '', 'artist': '', 'album_title': '', 'queue': queue}));
    } else {
      res.statusCode = 404;
    }
    await res.close();
  });
  return server;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  late Collection c;
  late HttpServer pi, pc;
  late Computer deckK, pcK;
  final said = <String>[], pcAsked = <String>[];

  setUp(() async {
    said.clear();
    pcAsked.clear();
    final support = Directory.systemTemp.createTempSync('deck-output');
    addTearDown(() => support.deleteSync(recursive: true));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('flacmn_audio'), (call) async => call.method == 'folders'
            ? <String>[]
            : null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), (call) async => support.path);
    File(p.join(support.path, 'pairings.json')).writeAsStringSync(jsonEncode({'pi': 'tok', 'pc': 'tok'}));
    pi = await standIn(deck: true);
    pc = await standIn(deck: false, asked: pcAsked);
    addTearDown(() async {
      await pi.close(force: true);
      await pc.close(force: true);
    });
    deckK = Computer(id: 'pi', name: 'Deck', host: '127.0.0.1', port: pi.port);
    pcK = Computer(id: 'pc', name: 'flacmn on Mac', host: '127.0.0.1', port: pc.port);
    c = Collection(support: support.path);
    await c.rescan();
    final s = c.streamer!
      ..remember(deckK, await SyncClient(deckK, token: 'tok').albums(), deck: true)
      ..remember(pcK, await SyncClient(pcK, token: 'tok').albums());
    s.learn('pi', {'remote': true, 'formats': <String>[]});
    await s.reach('pi', (client) => client.albums());           // answered at home: it can be the output
    await c.receiver.probe();                                     // and answers there now (owner, 2026-12-04)
    await c.rescan();
    final sub = c.notes.listen((n) => said.add(n.text));
    addTearDown(sub.cancel);
  });

  String song(String album) => c.library.albums.firstWhere((a) => a.title == album).tracks.single.path;

  test('a song the Deck hasn\'t got plays on this phone, with a note, not "None of these are on Deck"', () async {
    await c.play([song('Pastel Blues')]);
    expect(await c.playOnDeck(), isTrue);
    expect(c.onDeck, isTrue);
    await c.play([song('Waltz for Debby')]);                      // only on the computer: the Deck can't play it
    await Future<void>.delayed(Duration.zero);
    expect(c.onDeck, isFalse, reason: 'the music comes back here rather than nothing playing');
    // played here: fetched from the computer (the stand-in has no file to give, so the phone says so instead)
    expect(pcAsked.where((x) => x.startsWith('/phone/file')), isNotEmpty);
    expect(said, contains('Not on Deck. Playing here.'));
    expect(said.where((x) => x.contains('None of these')), isEmpty);
  });

  test('back to this phone even when the Deck doesn\'t answer', () async {
    await c.play([song('Pastel Blues')]);
    expect(await c.playOnDeck(), isTrue);
    await pi.close(force: true);                                  // off, or gone from the Wi-Fi
    await c.playHere();
    expect(c.onDeck, isFalse);
  });

  test('forgetting the Deck playing brings the music back here', () async {
    await c.play([song('Pastel Blues')]);
    expect(await c.playOnDeck(), isTrue);
    await c.receiver.forget(deckK);
    expect(c.onDeck, isFalse);
    expect(c.deckRemote, isNull);
  });

  test('a Deck switched off is no longer offered (owner, 2026-12-04: "when a deck is disconnected it doesn\'t still '
      'show as on this wifi")', () async {
    expect(c.deckRemote, isNotNull);                              // there: it answers
    expect(c.receiver.answers(deckK), isTrue);
    await pi.close(force: true);                                  // switched off, or pulled from the network
    await c.receiver.probe();
    expect(c.receiver.answers(deckK), isFalse);
    expect(c.deckRemote, isNull, reason: 'not offered as a speaker once it stops answering');
  });
}
