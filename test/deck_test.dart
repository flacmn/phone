// flacmn deck from the phone: forgetting a paired deck, sending an album on the phone to the
// deck's SD card (flacmn-pi docs/receive-albums.md) against a stand-in for its server, and the alert when a song
// can't play because the deck can't be reached.
import 'dart:convert';
import 'dart:io';

import 'package:flacmn/app/collection.dart';
import 'package:flacmn/app/screens.dart';
import 'package:flacmn/app/theme.dart';
import 'package:flacmn/sync/receive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'library_test.dart' show flacBytes, write;

/// What the stand-in deck was sent.
class _Deck {
  int free = 1 << 30;
  bool drive = true; // its USB drive is in: it offers its album
  bool deck = true; // false: a computer (desktop flacmn: no /phone/info)
  final playlistPuts = <List<Object?>>[]; // each PUT /phone/playlists' playlists (a computer keeping in step)
}

Future<HttpServer> _deck(_Deck d) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    final res = req.response;
    if (req.headers.value('authorization') != 'Bearer tok') {
      res.statusCode = 401;
    } else if (req.uri.path == '/phone/playlists' && req.method == 'PUT' && !d.deck) {
      d.playlistPuts.add((jsonDecode(await utf8.decodeStream(req)) as Map)['playlists'] as List);
      res.write(jsonEncode({'playlists': []}));
    } else if (req.uri.path == '/phone/info' && d.deck) {
      res.write(
        jsonEncode({
          'id': 'pi',
          'name': 'flacmn deck on flacmn',
          'cert_sha256': '',
          'receive': {'free': d.free},
        }),
      );
    } else if (req.uri.path == '/phone/albums') {
      res.write(
        jsonEncode({
          'albums': [
            if (d.drive)
              {
                'id': 'p1',
                'artist': 'Nina Simone',
                'title': 'Pastel Blues',
                'dir': 'Nina Simone/Pastel Blues',
                'files': [
                  {'path': '01.flac', 'size': 10},
                ],
                'quality': 'lossless',
                'format': 'FLAC 16/44.1',
                'tracks': [
                  {'path': '01.flac', 'title': 'Be My Husband', 'dur': 60},
                ],
              },
          ],
        }),
      );
    } else {
      res.statusCode = 404;
    }
    await res.close();
  });
  return server;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // real connections, to the stand-in deck
  List<String>? folders;
  late Directory tmp;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('deck');
    folders = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flacmn_audio'),
      (call) async => call.method == 'folders'
          ? folders
          : call.method == 'deviceName'
          ? 'iPhone'
          : null,
    );
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Computer at(HttpServer s, {String id = 'pi'}) =>
      Computer(id: id, name: 'flacmn deck on flacmn', host: '127.0.0.1', port: s.port);

  test('forget a paired deck, however it was found: its albums leave the library and its pairing goes', () async {
    final d = _Deck(), server = await _deck(d);
    addTearDown(() => server.close(force: true));
    final docs = p.join(tmp.path, 'Documents'), support = p.join(tmp.path, 'Support');
    write(p.join(docs, 'Mine', 'Own', '01.flac'), flacBytes(tags: {'ALBUM': 'Own', 'ARTIST': 'Me', 'TITLE': 'Two'}));
    folders = [docs];
    final pairings = Pairings(p.join(support, 'pairings.json'))
      ..save('addr:127.0.0.1', 'tok') // paired by its address
      ..save('pi', 'tok'); // and under its own id, from its pairing answer
    final c = Collection(support: support);
    await c.rescan();
    final typed = Computer.typed('127.0.0.1', server.port, name: 'flacmn deck on flacmn');
    final client = SyncClient(typed, token: 'tok');
    addTearDown(client.close);
    c.streamer!.remember(typed, await client.albums());
    await c.rescan();
    expect(c.library.albums.map((a) => a.title), containsAll(['Own', 'Pastel Blues']));
    final cache = Directory(p.dirname(c.library.albums.firstWhere((a) => a.player.isNotEmpty).dir));
    cache.createSync(recursive: true);

    // found again over Bonjour, under the deck's own id: Forget there forgets the deck kept by its address
    final bonjour = at(server);
    expect(c.receiver.paired(bonjour), isTrue);
    await c.receiver.forget(bonjour);
    expect(c.streamer!.players, isEmpty);
    expect([for (final a in c.library.albums) a.title], ['Own']); // the phone's own stay
    expect(pairings.ids, isEmpty);
    expect(c.receiver.paired(bonjour), isFalse); // no Forget left for it on Receive
    expect(cache.existsSync(), isFalse); // the songs kept for streaming went
    expect(jsonDecode(File(p.join(support, 'stream', 'players.json')).readAsStringSync())['players'], isEmpty);

    // and a read of its albums that was under way doesn't bring it back
    c.streamer!.remember(bonjour, await client.albums());
    final reading = c.receiver.readPlayer(bonjour);
    await c.receiver.forget(bonjour);
    await reading;
    expect(c.streamer!.players, isEmpty);
  });

  test(
    'a deck offering no albums (its drive out) is kept, to send albums to; a computer offering none isn\'t',
    () async {
      final d = _Deck()..drive = false, server = await _deck(d);
      addTearDown(() => server.close(force: true));
      final docs = p.join(tmp.path, 'Documents'), support = p.join(tmp.path, 'Support');
      write(p.join(docs, 'Mine', 'Own', '01.flac'), flacBytes(tags: {'ALBUM': 'Own', 'ARTIST': 'Me', 'TITLE': 'One'}));
      folders = [docs];
      Pairings(p.join(support, 'pairings.json')).save('pi', 'tok');
      final c = Collection(support: support);
      await c.rescan();
      await c.receiver.connect(at(server));
      expect(c.streamer!.players.map((k) => k.id), ['pi']);
      expect(c.receiver.player, isTrue);
      final kept = jsonDecode(File(p.join(support, 'stream', 'players.json')).readAsStringSync()) as Map;
      expect((kept['players'] as List).single['albums'], isEmpty);
      // read again (the app coming back): still kept
      await c.receiver.readPlayer(c.streamer!.players.single);
      expect(c.streamer!.players.length, 1);

      // desktop flacmn with nothing to send: no /phone/info, so not a deck
      final m = _Deck()
            ..drive = false
            ..deck = false,
          mac = await _deck(m);
      addTearDown(() => mac.close(force: true));
      Pairings(p.join(support, 'pairings.json')).save('mac', 'tok');
      await c.receiver.connect(Computer(id: 'mac', name: 'Studio Mac', host: '127.0.0.1', port: mac.port));
      expect(c.streamer!.players.map((k) => k.id), ['pi']);
    },
  );

  test(
    'Look again (and Receive opened, and the app back) keeps a computer in step: a like made since goes across',
    () async {
      // likes made after the last copy used to reach the computer only at the next receive
      final m = _Deck()
            ..drive = false
            ..deck = false,
          mac = await _deck(m);
      addTearDown(() => mac.close(force: true));
      final docs = p.join(tmp.path, 'Documents'), support = p.join(tmp.path, 'Support');
      write(p.join(docs, 'Mine', 'Own', '01.flac'), flacBytes(tags: {'ALBUM': 'Own', 'ARTIST': 'Me', 'TITLE': 'One'}));
      folders = [docs];
      Pairings(p.join(support, 'pairings.json')).save('mac', 'tok');
      final c = Collection(support: support);
      await c.rescan();
      await c.receiver.connect(Computer(id: 'mac', name: 'Studio Mac', host: '127.0.0.1', port: mac.port));
      final before = m.playlistPuts.length;
      c.toggleLiked(c.library.albums.single.tracks.single.path);
      await c.receiver.refresh();
      expect(m.playlistPuts.length, before + 1);
      expect(m.playlistPuts.last.cast<Map>().map((pl) => pl['id']), contains('liked')); // Liked songs went with it
    },
  );

  testWidgets('a song from a deck that can\'t be reached brings up flacmn\'s alert', (tester) async {
    final c = Collection();
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: Home(c: c),
      ),
    );
    c.deckUnreachable = 'Couldn\'t reach flacmn deck on flacmn. Check that it\'s on and on this Wi-Fi.';
    c.dismissError(); // anything that tells the screens
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Can\'t play this song'), findsOneWidget);
    expect(find.textContaining('Check that it\'s on'), findsOneWidget);
    expect(c.deckUnreachable, isNull); // said once
    await tester.tap(find.text('OK'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Can\'t play this song'), findsNothing);
  });
}
