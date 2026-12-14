// flacmn deck from the phone (owner, 2026-11-09): forgetting a paired deck, sending an album on the phone to the
// deck's SD card (flacmn-pi docs/receive-albums.md) against a stand-in for its server, and the alert when a song
// can't play because the deck can't be reached.
import 'dart:convert';
import 'dart:io';

import 'package:flacmn/app/collection.dart';
import 'package:flacmn/app/screens.dart';
import 'package:flacmn/app/theme.dart';
import 'package:flacmn/sync/receive.dart';
import 'package:flacmn/sync/send.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'library_test.dart' show flacBytes, write;

/// What the stand-in deck was sent.
class _Deck {
  final puts = <String, List<int>>{};           // "Artist/Album/path" -> bytes
  final lengths = <String, int?>{};             // the Content-Length each PUT gave
  final chunked = <String>[];                   // PUTs sent chunked (the Pi can't read them)
  final done = <String>[];
  final have = <String, Map<String, int>>{};    // what it had before
  int free = 1 << 30;
  bool drive = true;                            // its USB drive is in: it offers its album
  bool deck = true;                             // false: a computer (desktop flacmn: no /phone/info)
  final playlistPuts = <List<Object?>>[];       // each PUT /phone/playlists' playlists (a computer keeping in step)
}

Future<HttpServer> _deck(_Deck d) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    final res = req.response, q = req.uri.queryParameters;
    if (req.headers.value('authorization') != 'Bearer tok') {
      res.statusCode = 401;
    } else if (req.uri.path == '/phone/playlists' && req.method == 'PUT' && !d.deck) {
      d.playlistPuts.add((jsonDecode(await utf8.decodeStream(req)) as Map)['playlists'] as List);
      res.write(jsonEncode({'playlists': []}));
    } else if (req.uri.path == '/phone/info' && d.deck) {
      res.write(jsonEncode({'id': 'pi', 'name': 'flacmn deck on flacmn', 'cert_sha256': '',
          'receive': {'free': d.free}}));
    } else if (req.uri.path == '/phone/albums') {
      res.write(jsonEncode({'albums': [
        if (d.drive) {'id': 'p1', 'artist': 'Nina Simone', 'title': 'Pastel Blues', 'dir': 'Nina Simone/Pastel Blues',
          'files': [{'path': '01.flac', 'size': 10}], 'quality': 'lossless', 'format': 'FLAC 16/44.1',
          'tracks': [{'path': '01.flac', 'title': 'Be My Husband', 'dur': 60}]},
        // what was sent to it, offered back as streamable (docs/receive-albums.md: "received": true)
        for (final album in d.done.toSet())
          {'id': 'r-$album', 'artist': album.split('/').first, 'title': album.split('/').last, 'dir': album,
            'received': true, 'quality': 'lossless', 'format': 'FLAC 16/44.1',
            'files': [for (final e in d.puts.entries) if (e.key.startsWith('$album/'))
                {'path': e.key.substring(album.length + 1), 'size': e.value.length}],
            'tracks': [for (final k in d.puts.keys) if (k.startsWith('$album/') && k.endsWith('.flac'))
                {'path': k.substring(album.length + 1), 'title': k, 'dur': 1}]},
      ]}));
    } else if (req.uri.path == '/phone/receive' && req.method == 'GET') {
      res.write(jsonEncode({'files': d.have[q['album']] ?? {}}));
    } else if (req.uri.path == '/phone/receive' && req.method == 'PUT') {
      // as phone.py: decided from the headers, a refusal answered before the body and the connection closed
      final key = '${q['album']}/${q['path']}', length = req.headers.contentLength;
      if (req.headers.chunkedTransferEncoding) d.chunked.add(key);
      d.lengths[key] = length;
      final had = d.have[q['album']]?[q['path']];
      void refuse(int status, Map<String, Object?> j) {
        res
          ..statusCode = status
          ..persistentConnection = false
          ..write(jsonEncode(j));
      }
      if (length < 0 || req.headers.chunkedTransferEncoding) {
        refuse(400, {'error': 'a length is needed'});
      } else if (had == length) {
        refuse(200, {'have': true});
      } else if (had != null) {
        refuse(409, {'error': 'a different file of that name is on the deck', 'detail': 'x'});
      } else if (length > d.free) {
        refuse(507, {'error': "not enough room on the deck's SD card", 'free': d.free});
      } else {
        d.puts[key] = await req.fold<List<int>>([], (a, b) => a..addAll(b));
        res.statusCode = 201;
        res.write(jsonEncode({'ok': true}));
      }
    } else if (req.uri.path == '/phone/receive/done' && req.method == 'POST') {
      d.lengths['done'] = req.headers.contentLength;
      final album = (jsonDecode(await utf8.decodeStream(req)) as Map)['album'] as String;
      if (!d.puts.keys.any((k) => k.startsWith('$album/')) && d.have[album] == null) {
        res.statusCode = 404;
        res.write(jsonEncode({'error': 'nothing was received for that album'}));
      } else {
        d.done.add(album);
        res.write(jsonEncode({'ok': true, 'albums': 1 + d.done.toSet().length}));
      }
    } else {
      res.statusCode = 404;
    }
    await res.close();
  });
  return server;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;            // real connections, to the stand-in deck
  List<String>? folders;
  late Directory tmp;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('deck');
    folders = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('flacmn_audio'), (call) async =>
            call.method == 'folders' ? folders : call.method == 'deviceName' ? 'iPhone' : null);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Computer at(HttpServer s, {String id = 'pi'}) =>
      Computer(id: id, name: 'flacmn deck on flacmn', host: '127.0.0.1', port: s.port);

  test('folder names are cleaned as desktop flacmn cleans them', () {
    expect(deckAlbum('AC/DC', 'Back in Black'), 'AC-DC/Back in Black');
    expect(folderComponent('..hidden'), 'hidden');
    expect(folderComponent('What?  "Now"'), 'What_ _Now_');
    expect(folderComponent('...'), '_');
  });

  test('forget a paired deck, however it was found: its albums leave the library and its pairing goes', () async {
    final d = _Deck(), server = await _deck(d);
    addTearDown(() => server.close(force: true));
    final docs = p.join(tmp.path, 'Documents'), support = p.join(tmp.path, 'Support');
    write(p.join(docs, 'Mine', 'Own', '01.flac'), flacBytes(tags: {'ALBUM': 'Own', 'ARTIST': 'Me', 'TITLE': 'Two'}));
    folders = [docs];
    final pairings = Pairings(p.join(support, 'pairings.json'))
      ..save('addr:127.0.0.1', 'tok')            // paired by its address
      ..save('pi', 'tok');                      // and under its own id, from its pairing answer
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
    expect([for (final a in c.library.albums) a.title], ['Own']);   // the phone's own stay
    expect(pairings.ids, isEmpty);
    expect(c.receiver.paired(bonjour), isFalse);                     // no Forget left for it on Receive
    expect(cache.existsSync(), isFalse);                             // the songs kept for streaming went
    expect(jsonDecode(File(p.join(support, 'stream', 'players.json')).readAsStringSync())['players'], isEmpty);

    // and a read of its albums that was under way doesn't bring it back
    c.streamer!.remember(bonjour, await client.albums());
    final reading = c.receiver.readPlayer(bonjour);
    await c.receiver.forget(bonjour);
    await reading;
    expect(c.streamer!.players, isEmpty);
  });

  test('a deck offering no albums (its drive out) is kept, to send albums to; a computer offering none isn\'t', () async {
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
    expect(c.receiver.decksTakingAlbums.map((k) => k.id), ['pi']);   // Send to flacmn deck is offered
    final kept = jsonDecode(File(p.join(support, 'stream', 'players.json')).readAsStringSync()) as Map;
    expect((kept['players'] as List).single['albums'], isEmpty);
    // read again (the app coming back): still kept
    await c.receiver.readPlayer(c.streamer!.players.single);
    expect(c.streamer!.players.length, 1);

    // desktop flacmn with nothing to send: no /phone/info, so not a deck
    final m = _Deck()..drive = false..deck = false, mac = await _deck(m);
    addTearDown(() => mac.close(force: true));
    Pairings(p.join(support, 'pairings.json')).save('mac', 'tok');
    await c.receiver.connect(Computer(id: 'mac', name: 'Studio Mac', host: '127.0.0.1', port: mac.port));
    expect(c.streamer!.players.map((k) => k.id), ['pi']);
  });

  test('Look again (and Receive opened, and the app back) keeps a computer in step: a like made since goes across', () async {
    // a tester, release 2026-12, T1: likes made after the last copy reached the computer only at the next receive
    final m = _Deck()..drive = false..deck = false, mac = await _deck(m);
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
    expect(m.playlistPuts.last.cast<Map>().map((pl) => pl['id']), contains('liked'));   // Liked songs went with it
  });

  test('send an album on the phone to the deck: each file with its length, what it has skipped, then done', () async {
    final d = _Deck(), server = await _deck(d);
    addTearDown(() => server.close(force: true));
    final docs = p.join(tmp.path, 'Documents'), support = p.join(tmp.path, 'Support');
    final own = p.join(docs, 'Mine', 'Own');
    write(p.join(own, '01.flac'), flacBytes(tags: {'ALBUM': 'Own', 'ARTIST': 'Me', 'TITLE': 'One'}));
    write(p.join(own, 'CD2', '01.flac'), flacBytes(tags: {'ALBUM': 'Own', 'ARTIST': 'Me', 'TITLE': 'Two', 'DISCNUMBER': '2'}));
    write(p.join(own, 'cover.jpg'), utf8.encode('IMG'));
    write(p.join(own, 'notes.txt'), utf8.encode('liner notes'));
    write(p.join(own, '.flacmn.json'), utf8.encode('{}'));
    write(p.join(own, '.DS_Store'), [0]);
    write(p.join(own, 'thumbs.db'), [0]);
    folders = [docs];
    Pairings(p.join(support, 'pairings.json')).save('pi', 'tok');
    final c = Collection(support: support);
    await c.rescan();
    final k = at(server), client = SyncClient(k, token: 'tok');
    addTearDown(client.close);
    c.streamer!
      ..remember(k, await client.albums())
      ..learn('pi', await client.info());
    await c.rescan();
    expect(c.receiver.decksTakingAlbums.map((x) => x.id), ['pi']);
    final a = c.library.albums.firstWhere((a) => a.title == 'Own');
    expect(a.player, isEmpty);
    d.have['Me/Own'] = {'cover.jpg': 3};          // there from a send that was cut off

    await c.receiver.sendToDeck(a, k);
    expect(c.receiver.sendResult?.ok, isTrue, reason: c.receiver.sendResult?.message);
    expect(d.puts.keys.toSet(), {'Me/Own/01.flac', 'Me/Own/CD2/01.flac', 'Me/Own/notes.txt', 'Me/Own/.flacmn.json'});
    expect(d.chunked, isEmpty);
    for (final e in d.puts.entries) {
      expect(d.lengths[e.key], e.value.length, reason: e.key);      // every PUT carried its length
    }
    expect(d.puts['Me/Own/01.flac'], File(p.join(own, '01.flac')).readAsBytesSync());
    expect(d.done, ['Me/Own']);
    expect(d.lengths['done'], greaterThan(0));
    expect(c.receiver.sending, isNull);
    expect(c.receiver.sent, 1);

    // the deck offers it back, streamable: the phone's own copy is still shown once
    await c.receiver.readPlayer(k);
    expect(c.streamer!.players.single.id, 'pi');
    expect(c.library.albums.where((x) => x.title == 'Own').map((x) => x.player), ['']);
    // and sending it again only finishes what's missing (nothing): it isn't taken for one on the deck's drive
    d.have['Me/Own'] = {for (final e in d.puts.entries) e.key.substring('Me/Own/'.length): e.value.length,
        'cover.jpg': 3};
    final before = d.puts.length;
    await c.receiver.sendToDeck(a, k);
    expect(c.receiver.sendResult?.ok, isTrue, reason: c.receiver.sendResult?.message);
    expect(d.puts.length, before);

    // the deck refuses a file (a different one of that name): its sentence is shown, and the next request, on a
    // connection of its own, still goes through
    d.have['Me/Own'] = {'01.flac': 1};
    await c.receiver.sendToDeck(a, k);
    expect(c.receiver.sendResult?.ok, isFalse);
    expect(c.receiver.sendResult?.message, contains('a different file of that name is on the deck'));
    expect(await client.deckHas('Me/Own'), {'01.flac': 1});
    d.have.remove('Me/Own');

    // not enough room on the SD card: said before anything is sent
    d.free = 10;
    d.puts.clear();
    await c.receiver.sendToDeck(a, k);
    expect(c.receiver.sendResult?.ok, isFalse);
    expect(c.receiver.sendResult?.message, contains('Not enough room on flacmn:'));
    expect(d.puts, isEmpty);

    // the deck's own albums aren't sent back to it
    await c.receiver.sendToDeck(c.library.albums.firstWhere((x) => x.title == 'Pastel Blues'), k);
    expect(d.puts, isEmpty);

    // a deck that's gone: why, on the album's page
    await server.close(force: true);
    d.free = 1 << 30;
    await c.receiver.sendToDeck(a, k);
    expect(c.receiver.sendResult?.message, contains('Couldn\'t reach flacmn.'));
  });

  test('a large file the deck refuses before reading it: its answer is read, then the next file goes', () async {
    final d = _Deck()..free = 1000, server = await _deck(d);
    addTearDown(() => server.close(force: true));
    final big = File(p.join(tmp.path, 'big.flac'))..writeAsBytesSync(List.filled(8 << 20, 1));
    final small = File(p.join(tmp.path, 'small.jpg'))..writeAsBytesSync([1, 2, 3]);
    final client = SyncClient(at(server), token: 'tok');
    addTearDown(client.close);
    await expectLater(client.sendFile('A/B', 'big.flac', big),
        throwsA(isA<SyncException>().having((e) => e.status, 'status', 507)));
    expect(await client.sendFile('A/B', 'cover.jpg', small), isTrue);
    expect(d.puts.keys, ['A/B/cover.jpg']);
  });

  testWidgets('a song from a deck that can\'t be reached brings up flacmn\'s alert', (tester) async {
    final c = Collection();
    await tester.pumpWidget(MaterialApp(theme: theme(), home: Home(c: c)));
    c.deckUnreachable = 'Couldn\'t reach flacmn deck on flacmn. Check that it\'s on and on this Wi-Fi.';
    c.dismissError();                             // anything that tells the screens
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Can\'t play this song'), findsOneWidget);
    expect(find.textContaining('Check that it\'s on'), findsOneWidget);
    expect(c.deckUnreachable, isNull);                               // said once
    await tester.tap(find.text('OK'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Can\'t play this song'), findsNothing);
  });
}
