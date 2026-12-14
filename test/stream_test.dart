// Streaming from flacmn deck (flacmn-pi docs/phone-streaming.md, "The phone side"), against a small stand-in for
// the Pi's server (piplayer/phone.py): its albums list their songs, so they join the library and play from a cache.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flacmn/app/collection.dart';
import 'package:flacmn/sync/receive.dart';
import 'package:flacmn/sync/stream.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'library_test.dart' show flacBytes, write;

/// A stand-in for flacmn deck: token "tok", one album of three songs and a cover. [asked] counts file requests.
/// With [tls], the encrypted port flacmn deck opens on the router for away from home.
Future<HttpServer> player(Map<String, List<int>> files, List<String> asked, {SecurityContext? tls}) async {
  final server = tls == null ? await HttpServer.bind(InternetAddress.loopbackIPv4, 0)
      : await HttpServer.bindSecure(InternetAddress.loopbackIPv4, 0, tls);
  server.listen((req) async {
    final res = req.response;
    if (req.headers.value('authorization') != 'Bearer tok') {
      res.statusCode = 401;
    } else if (req.uri.path == '/phone/albums') {
      res.write(jsonEncode({
        'albums': [
          {
            'id': 'p1', 'artist': 'Nina Simone', 'title': 'Pastel Blues', 'dir': 'Nina Simone/Pastel Blues',
            'files': [for (final e in files.entries) {'path': e.key, 'size': e.value.length}],
            'year': '1965', 'quality': 'lossless', 'format': 'FLAC 16/44.1', 'colour': '#5c53a2',
            'tracks': [
              for (final k in files.keys)
                if (k.endsWith('.flac')) {'path': k, 'title': p.basenameWithoutExtension(k), 'dur': 61.5},
            ],
          },
        ],
      }));
    } else if (req.uri.path == '/phone/info') {
      res.write(jsonEncode({'id': 'pi', 'name': 'flacmn deck on flacmn', 'cert_sha256': '', 'formats': ['aac128']}));
    } else if (req.uri.path == '/phone/file' && files.containsKey(req.uri.queryParameters['path'])) {
      final fmt = req.uri.queryParameters['format'];
      asked.add(req.uri.queryParameters['path']! + (fmt == null ? '' : ' as $fmt'));
      final whole = files[req.uri.queryParameters['path']]!;
      res.add(fmt == null ? whole : whole.sublist(0, whole.length ~/ 4));   // "made smaller"
    } else {
      res.statusCode = 404;
    }
    await res.close();
  });
  return server;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;            // real connections, to the stand-in player
  final calls = <MethodCall>[];
  List<String>? folders;
  late Directory tmp;
  setUp(() {
    calls.clear();
    tmp = Directory.systemTemp.createTempSync('stream');
    folders = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('flacmn_audio'), (call) async {
      calls.add(call);
      return call.method == 'folders' ? folders : null;
    });
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  // a FLAC header (so a downloaded album reads as songs that play), padded to the size each test counts on
  List<int> song(int size, int fill) {
    final head = flacBytes(seconds: 1);
    return [...head, ...List.filled(size - head.length, fill)];
  }

  final files = {
    '01 Be My Husband.flac': song(5000, 1),
    '02 Nobody.flac': song(6000, 2),
    '03 Sinnerman.flac': song(7000, 3),
    'cover.jpg': utf8.encode('IMG'),
  };
  Computer at(HttpServer s) => Computer(id: 'pi', name: 'flacmn deck on flacmn', host: '127.0.0.1', port: s.port);

  test('a song skipped past stops downloading, and the song wanted still arrives', () async {
    // A player slow to answer (converting): the first song's request hangs until the phone gives up on it.
    final asked = <String>[], hung = Completer<void>();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final fast = await player(files, asked);
    addTearDown(() => fast.close(force: true));
    server.listen((req) async {
      if (req.uri.path == '/phone/file' && req.uri.queryParameters['path'] == '01 Be My Husband.flac') {
        void closed() {
          if (!hung.isCompleted) hung.complete();                // the phone closed it
        }
        final socket = await req.response.detachSocket(writeHeaders: false);
        socket.listen((_) {}, onDone: closed, onError: (_) => closed());
        return;
      }
      final c = await HttpClient().open(req.method, '127.0.0.1', fast.port, req.uri.toString());
      req.headers.forEach((k, v) => c.headers.set(k, v));
      final r = await c.close();
      req.response.statusCode = r.statusCode;
      await r.pipe(req.response);
    });
    final s = Streamer(p.join(tmp.path, 'stream'), token: (_) => 'tok')
      ..remember(at(server), await SyncClient(at(server), token: 'tok').albums());
    final [a] = s.albums();
    final first = s.fetch(a.tracks[0].path);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    s.only([a.tracks[1].path]);                                    // skipped on to song 2
    await expectLater(first, throwsA(isA<SyncException>().having((e) => e.stopped, 'stopped', isTrue)));
    await hung.future.timeout(const Duration(seconds: 2));         // its connection was closed
    await s.fetch(a.tracks[1].path);
    expect(File(a.tracks[1].path).lengthSync(), 6000);
    expect(File(a.tracks[0].path).existsSync(), isFalse);
  });

  test('a FLAC\'s audio starts after its metadata blocks, once they are all here', () {
    final f = File(p.join(tmp.path, 'a.flac'));
    final head = [...ascii.encode('fLaC'), 0, 0, 0, 34, ...List.filled(34, 0), 0x86, 0, 0, 10, ...List.filled(10, 0)];
    f.writeAsBytesSync([...head, 1, 2, 3]);
    expect(flacAudioStart(f), head.length);
    f.writeAsBytesSync(head.sublist(0, head.length - 1));       // the picture block isn't all here yet
    expect(flacAudioStart(f), isNull);
    f.writeAsBytesSync([...ascii.encode('ID3'), ...head]);
    expect(flacAudioStart(f), isNull);                          // not a FLAC as it begins
  });


  test('a FLAC plays once its start is here, while the rest arrives', () async {
    // A song bigger than its start: the player sends its header, a cover and 1.2 MB, then waits to be let go.
    final cover = List.filled(200 * 1024, 7);
    final song = [...ascii.encode('fLaC'), 0, 0, 0, 34, ...List.filled(34, 0), 0x86, 0x03, 0x20, 0x00, ...cover,
        ...List.filled(3 * 1024 * 1024, 5)];
    final first = 4 + 38 + 4 + cover.length + 1200 * 1024, release = Completer<void>(), asked = <String>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final rest = await player({'01 Long.flac': song, '02 Short.flac': List.filled(5000, 2)}, asked);
    addTearDown(() => rest.close(force: true));
    server.listen((req) async {
      if (req.uri.path == '/phone/file' && req.uri.queryParameters['path'] == '01 Long.flac') {
        req.response.contentLength = song.length;
        req.response.add(song.sublist(0, first));
        await req.response.flush();
        await release.future;
        req.response.add(song.sublist(first));
        return req.response.close();
      }
      final c = await HttpClient().open(req.method, '127.0.0.1', rest.port, req.uri.toString());
      req.headers.forEach((k, v) => c.headers.set(k, v));
      final r = await c.close();
      req.response.statusCode = r.statusCode;
      await r.pipe(req.response);
    });
    final support = p.join(tmp.path, 'Support');
    folders = [p.join(tmp.path, 'Documents')];
    Pairings(p.join(support, 'pairings.json')).save('pi', 'tok');
    final c = Collection(support: support);
    await c.rescan();
    final client = SyncClient(at(server), token: 'tok');
    addTearDown(client.close);
    Pairings(p.join(c.support!, 'pairings.json')).save((at(server)).id, 'tok');   // paired: its albums show

    c.streamer!.remember(at(server), await client.albums());
    await c.rescan();
    final a = c.library.albums.single, paths = [for (final t in a.tracks) t.path];

    await c.play(paths).timeout(const Duration(seconds: 5));      // doesn't wait for the whole song
    final item = ((calls.lastWhere((m) => m.method == 'setQueue').arguments as Map)['items'] as List).first as Map;
    expect(item['path'], paths[0]);
    expect(File(paths[0]).existsSync(), isFalse);
    expect(File(item['partial'] as String).lengthSync(), greaterThanOrEqualTo(first - 1200 * 1024 + startBytes));
    expect(c.streamer!.playable(paths[0]), isTrue);

    release.complete();
    await c.streamer!.fetch(paths[0]);
    expect(File(paths[0]).lengthSync(), song.length);
    expect(c.streamer!.partial(paths[0]), isNull);                  // whole now: it plays as it is
  });


  test('a song stopped and wanted again straight away is fetched again, not given the stopped fetch', () async {
    final asked = <String>[];
    final fast = await player(files, asked);
    addTearDown(() => fast.close(force: true));
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var first = true;
    server.listen((req) async {
      if (req.uri.path == '/phone/file' && first) {               // the first file asked for hangs (converting)
        first = false;
        final socket = await req.response.detachSocket(writeHeaders: false);
        socket.listen((_) {}, onError: (_) {});
        return;
      }
      final c = await HttpClient().open(req.method, '127.0.0.1', fast.port, req.uri.toString());
      req.headers.forEach((k, v) => c.headers.set(k, v));
      final r = await c.close();
      req.response.statusCode = r.statusCode;
      await r.pipe(req.response);
    });
    final s = Streamer(p.join(tmp.path, 'stream'), token: (_) => 'tok')
      ..remember(at(server), await SyncClient(at(server), token: 'tok').albums());
    final [a] = s.albums();
    final song = a.tracks[0].path, stopped = s.fetch(song);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    s.only([a.tracks[1].path]);                                    // skipped on
    final again = s.fetch(song);                                   // and straight back
    await expectLater(stopped, throwsA(isA<SyncException>().having((e) => e.stopped, 'stopped', isTrue)));
    await again.timeout(const Duration(seconds: 5));
    expect(File(song).lengthSync(), 5000);
  });

  test('Receive all asked twice at once (picked up by itself, and tapped) copies each file once', () async {
    final asked = <String>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final songs = {'01.flac': List.filled(50000, 1), '02.flac': List.filled(60000, 2)};
    server.listen((req) async {
      final res = req.response;
      if (req.uri.path == '/phone/albums') {
        res.write(jsonEncode({'albums': [
          {'id': 'a1', 'artist': 'Nina Simone', 'title': 'Pastel Blues', 'dir': 'Nina Simone/Pastel Blues',
            'files': [for (final e in songs.entries) {'path': e.key, 'size': e.value.length}]},
        ]}));
      } else if (req.uri.path == '/phone/file') {
        asked.add(req.uri.queryParameters['path']!);
        res.add(songs[req.uri.queryParameters['path']]!);
      } else {
        res.statusCode = 404;
      }
      await res.close();
    });
    final docs = p.join(tmp.path, 'Documents'), support = p.join(tmp.path, 'Support');
    Directory(docs).createSync(recursive: true);
    folders = [docs];
    final mac = Computer(id: 'mac', name: 'flacmn on a Mac', host: '127.0.0.1', port: server.port);
    Pairings(p.join(support, 'pairings.json')).save('mac', 'tok');
    final c = Collection(support: support);
    await c.rescan();
    await c.receiver.connect(mac);
    await Future.wait([c.receiver.receiveAll(), c.receiver.receiveAll()]);
    expect(asked..sort(), ['01.flac', '02.flac']);
    expect(File(p.join(docs, 'From flacmn', 'Nina Simone', 'Pastel Blues', '02.flac')).lengthSync(), 60000);
    expect(c.receiver.error, isNull);
  });

  test('a player\'s albums are listed from the cache, fetched once, and trimmed oldest first', () async {
    final asked = <String>[];
    final server = await player(files, asked);
    addTearDown(() => server.close(force: true));
    final client = SyncClient(at(server), token: 'tok');
    addTearDown(client.close);
    final dir = p.join(tmp.path, 'stream');
    final s = Streamer(dir, token: (_) => 'tok', cap: 13000);

    s.remember(at(server), await client.albums());
    expect(s.isPlayer('pi'), isTrue);
    final [a] = s.albums();
    expect((a.title, a.year, a.fmt, a.player, a.tracks.length), ('Pastel Blues', '1965', 'FLAC 16/44.1',
        'flacmn deck on flacmn', 3));
    expect(p.isWithin(dir, a.tracks.first.path), isTrue);
    expect(a.cover?.path, p.join(a.dir, 'cover.jpg'));

    await s.fetch(a.tracks[0].path);
    await s.fetch(a.tracks[0].path);                                // there already: not asked for again
    expect(asked, ['01 Be My Husband.flac']);
    expect(File(a.tracks[0].path).lengthSync(), 5000);

    // the list comes back without the network, and an album received since is left out
    final again = Streamer(dir, token: (_) => 'tok')..load();
    expect(again.albums().single.tracks.first.path, a.tracks.first.path);
    expect(again.albums(skip: (d) => d == 'Nina Simone/Pastel Blues'), isEmpty);
    expect(again.receivedAs(a.tracks[1].path, '/docs/From flacmn'),
        p.join('/docs/From flacmn', 'Nina Simone', 'Pastel Blues', '02 Nobody.flac'));

    File(a.tracks[0].path).setLastModifiedSync(DateTime.now().subtract(const Duration(hours: 1)));
    await s.fetch(a.tracks[1].path);
    await s.fetch(a.tracks[2].path);                                // 18000 bytes: over the cap
    s.trim({a.tracks[2].path});
    expect([for (final t in a.tracks) File(t.path).existsSync()], [false, true, true]);   // the oldest went

    // a song's .part left when it was skipped past counts towards the cap, and goes like a song (not while wanted)
    final part = File(p.join(p.dirname(a.tracks[0].path), '.01 Be My Husband.flac.part'))
      ..writeAsBytesSync(List.filled(4000, 1))
      ..setLastModifiedSync(DateTime.now().subtract(const Duration(hours: 2)));
    s.trim({for (final t in a.tracks) t.path});
    expect(part.existsSync(), isTrue);
    s.trim({a.tracks[2].path});
    expect((part.existsSync(), File(a.tracks[1].path).existsSync()), (false, true));

    s.forget('pi');
    expect(s.albums(), isEmpty);
    expect(Directory(p.dirname(a.tracks.first.path)).existsSync(), isFalse);
  });

  test('a song from the player is fetched before it plays, the next ones while it plays; download keeps it', () async {
    final asked = <String>[];
    final server = await player(files, asked);
    addTearDown(() => server.close(force: true));
    final docs = p.join(tmp.path, 'Documents'), support = p.join(tmp.path, 'Support');
    write(p.join(docs, 'Mine', 'Own', '01.flac'), flacBytes(tags: {'ALBUM': 'Own', 'ARTIST': 'Me', 'TITLE': 'Two'}));
    folders = [docs];
    Pairings(p.join(support, 'pairings.json')).save('pi', 'tok');

    final c = Collection(support: support);
    await c.rescan();
    final client = SyncClient(at(server), token: 'tok');
    addTearDown(client.close);
    Pairings(p.join(c.support!, 'pairings.json')).save((at(server)).id, 'tok');   // paired: its albums show

    c.streamer!.remember(at(server), await client.albums());
    await c.rescan();
    expect([for (final a in c.library.albums) a.title], ['Own', 'Pastel Blues']);
    final a = c.library.albums.firstWhere((a) => a.player.isNotEmpty), paths = [for (final t in a.tracks) t.path];

    await c.play(paths);
    List<Object?> items(String method) =>
        [for (final i in (calls.lastWhere((m) => m.method == method).arguments as Map)['items'] as List) (i as Map)['path']];
    expect(items('setQueue'), [paths[0]]);                          // the engine gets only what's here: no skipping
    expect(File(paths[0]).existsSync(), isTrue);                    // there before the engine was given it
    for (var i = 0; i < 50 && (calls.lastWhere((m) => m.method != 'setArtwork').method != 'updateQueue' || items('updateQueue').length < 3); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(items('updateQueue'), paths);                            // and the rest as each arrives
    expect(asked.where((x) => x.endsWith('.flac')), ['01 Be My Husband.flac', '02 Nobody.flac', '03 Sinnerman.flac']);
    expect(asked, contains('cover.jpg'));                           // for the lock screen
    final saved = File(p.join(support, 'queue.json')).readAsStringSync();
    expect(saved, contains('"stream:'));                            // kept relative: the app's folders move

    // Download: what's here already is copied, not fetched again; the received album takes the player's place
    await c.receiver.download(a);
    expect(asked.where((x) => x == 'cover.jpg').length, 1);
    expect(asked.length, 4);
    expect(c.library.albums.where((x) => x.title == 'Pastel Blues').single.player, '');
    expect(c.entry(paths[1])?.album.title, 'Pastel Blues');         // the queue's songs are still known
    expect(c.latest(a).dir, p.join(docs, 'From flacmn', 'Nina Simone', 'Pastel Blues'));
    // downloaded mid-play, the song playing is still the album's song playing, on its page and in the lists
    // (owner, 2026-11-10: "downloading an album mid play gets rid of the current playing scope")
    final own = c.latest(a);
    expect(c.nowPath, paths[0]);                                      // the queue keeps the streamed path
    expect(c.isNow(own.tracks[0].path), isTrue);
    expect(c.isNow(own.tracks[1].path), isFalse);
    expect(c.nowAlbum?.dir, own.dir);
    // and with the song playing not (yet) in the phone's copy (a download cut off), still known, as the phone's album
    File(own.tracks[0].path).deleteSync();
    await c.rescan();
    expect(c.nowAlbum?.dir, own.dir);
    expect(c.nowTrack?.title, a.tracks[0].title);
  });

  test('Read the library again says how many albums it found that weren\'t there before', () async {
    final docs = p.join(tmp.path, 'Documents'), support = p.join(tmp.path, 'Support');
    write(p.join(docs, 'Mine', 'Own', '01.flac'), flacBytes(tags: {'ALBUM': 'Own', 'ARTIST': 'Me', 'TITLE': 'Two'}));
    folders = [docs];
    final c = Collection(support: support);
    await c.rescan();
    expect(await c.readAgain(), 0);
    expect(c.foundNew, 0);
    write(p.join(docs, 'Mine', 'New', '01.flac'), flacBytes(tags: {'ALBUM': 'New', 'ARTIST': 'Me', 'TITLE': 'One'}));
    write(p.join(docs, 'Mine', 'Newer', '01.flac'), flacBytes(tags: {'ALBUM': 'Newer', 'ARTIST': 'Me', 'TITLE': 'One'}));
    expect(await c.readAgain(), 2);
    expect(c.foundNew, 2);
  });

  test('an album the phone has too is shown once, as the phone\'s own', () async {
    final asked = <String>[];
    final server = await player(files, asked);
    addTearDown(() => server.close(force: true));
    final docs = p.join(tmp.path, 'Documents'), support = p.join(tmp.path, 'Support');
    for (final (i, t) in ['Be My Husband', 'Nobody', 'Sinnerman'].indexed) {      // copied in by hand, tags spelt apart
      write(p.join(docs, 'Mine', 'Pastel', '0$i.flac'),
          flacBytes(tags: {'ALBUM': 'PASTEL BLUES', 'ARTIST': 'Nina Simone', 'TITLE': t, 'TRACKNUMBER': '${i + 1}'}));
    }
    folders = [docs];
    final c = Collection(support: support);
    await c.rescan();
    final client = SyncClient(at(server), token: 'tok');
    addTearDown(client.close);
    Pairings(p.join(c.support!, 'pairings.json')).save((at(server)).id, 'tok');   // paired: its albums show

    c.streamer!.remember(at(server), await client.albums());
    final streamed = c.streamer!.albums().single;
    await c.rescan();
    expect([for (final a in c.library.albums) (a.title, a.player)], [('PASTEL BLUES', '')]);
    expect(c.entry(streamed.tracks[1].path)?.track.title, 'Nobody');   // a streamed song in a playlist still plays
    expect(c.latest(streamed).dir, p.join(docs, 'Mine', 'Pastel'));
  });

  test('play/pause while a streamed song is fetched doesn\'t start the old song under its title', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final fast = await player(files, <String>[]);
    addTearDown(() => fast.close(force: true));
    server.listen((req) async {
      if (req.uri.path == '/phone/file' && req.uri.queryParameters['path']!.endsWith('.flac')) {
        final socket = await req.response.detachSocket(writeHeaders: false);   // slow: still converting
        socket.listen((_) {}, onError: (_) {});
        return;
      }
      final c = await HttpClient().open(req.method, '127.0.0.1', fast.port, req.uri.toString());
      req.headers.forEach((k, v) => c.headers.set(k, v));
      final r = await c.close();
      req.response.statusCode = r.statusCode;
      await r.pipe(req.response);
    });
    final docs = p.join(tmp.path, 'Documents'), support = p.join(tmp.path, 'Support');
    write(p.join(docs, 'Mine', 'Own', '01.flac'), flacBytes(tags: {'ALBUM': 'Own', 'ARTIST': 'Me', 'TITLE': 'Two'}));
    folders = [docs];
    final c = Collection(support: support);
    await c.rescan();
    Pairings(p.join(c.support!, 'pairings.json')).save((at(server)).id, 'tok');   // paired: its albums show

    c.streamer!.remember(at(server), await SyncClient(at(server), token: 'tok').albums());
    Pairings(p.join(support, 'pairings.json')).save('pi', 'tok');
    await c.rescan();
    final own = c.library.albums.firstWhere((a) => a.player.isEmpty);
    await c.play([own.tracks.first.path]);
    final a = c.library.albums.firstWhere((a) => a.player.isNotEmpty);
    unawaited(c.play([for (final t in a.tracks) t.path]));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(c.waiting, isTrue);
    calls.clear();
    await c.toggle();                                               // the dots tapped
    expect(calls.where((m) => m.method == 'play'), isEmpty);
    // the start is called off (owner, 2026-11-09): the song stays queued, paused, no longer waiting
    expect(c.waiting, isFalse);
    expect(c.playing, isFalse);
    expect(c.nowPath, a.tracks.first.path);
    expect(c.queue, [for (final t in a.tracks) t.path]);
    // a seek there stays paused (owner, 2026-11-09): the place moves, nothing is started
    await c.seek(12);
    expect(c.engine.position, 12);
    expect(c.playing, isFalse);
    expect(calls.where((m) => m.method == 'play' || m.method == 'setQueue'), isEmpty);
    c.streamer!.only([]);                                           // let the fetch go
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(calls.where((m) => m.method == 'setQueue'), isEmpty);    // the called-off play doesn't start when it ends
  });

  test('a streamed song the phone has too (in a playlist from before) plays the phone\'s copy', () async {
    final server = await player(files, <String>[]);
    final docs = p.join(tmp.path, 'Documents'), support = p.join(tmp.path, 'Support');
    for (final (i, t) in ['Be My Husband', 'Nobody', 'Sinnerman'].indexed) {
      write(p.join(docs, 'Mine', 'Pastel', '0$i.flac'),
          flacBytes(tags: {'ALBUM': 'Pastel Blues', 'ARTIST': 'Nina Simone', 'TITLE': t, 'TRACKNUMBER': '${i + 1}'}));
    }
    folders = [docs];
    final c = Collection(support: support);
    await c.rescan();
    final client = SyncClient(at(server), token: 'tok');
    Pairings(p.join(c.support!, 'pairings.json')).save((at(server)).id, 'tok');   // paired: its albums show

    c.streamer!.remember(at(server), await client.albums());
    client.close();
    await server.close(force: true);                                // the player is off
    final streamed = c.streamer!.albums().single;
    await c.rescan();
    final mine = c.library.albums.single;
    await c.play([for (final t in streamed.tracks) t.path], 1);
    expect(c.error, isNull);
    expect(c.queue, [for (final t in mine.tracks) t.path]);
    final set = calls.lastWhere((m) => m.method == 'setQueue').arguments as Map;
    expect([for (final i in set['items'] as List) (i as Map)['path']], [for (final t in mine.tracks) t.path]);
    expect(set['index'], 1);
    await c.addToQueue([streamed.tracks[2].path]);
    expect(c.queue.last, mine.tracks[2].path);
  });

  test('a player out of reach says so in an alert, and what was playing stays', () async {
    final docs = p.join(tmp.path, 'Documents'), support = p.join(tmp.path, 'Support');
    write(p.join(docs, 'Mine', 'Own', '01.flac'), flacBytes(tags: {'ALBUM': 'Own', 'ARTIST': 'Me', 'TITLE': 'Two'}));
    folders = [docs];
    final asked = <String>[];
    final server = await player(files, asked);
    final pi = at(server), client = SyncClient(pi, token: 'tok');
    final offered = await client.albums();
    client.close();
    await server.close(force: true);                                // the player is off

    final c = Collection(support: support);
    await c.rescan();
    Pairings(p.join(c.support!, 'pairings.json')).save((pi).id, 'tok');   // paired: its albums show

    c.streamer!.remember(pi, offered);
    await c.rescan();
    final own = c.library.albums.firstWhere((a) => a.player.isEmpty);
    await c.play([own.tracks.first.path]);
    calls.clear();
    final a = c.library.albums.firstWhere((a) => a.player.isNotEmpty);
    await c.play([for (final t in a.tracks) t.path]);
    expect(c.deckUnreachable, contains('reach flacmn:'));   // said in an alert (owner, 2026-11-09), by its own name
    expect(c.deckUnreachable, isNot(contains('flacmn deck on')));     // just the machine's name (owner, 2026-11-10)
    expect(c.error, isNull);
    expect(c.queue, [own.tracks.first.path]);
    expect(calls.where((m) => m.method == 'setQueue'), isEmpty);
    expect(c.waiting, isFalse);
  });

  test('away from home: the router\'s way in, with only the player\'s own certificate accepted', () async {
    final keys = Directory(p.join(tmp.path, 'keys'))..createSync();
    final made = Process.runSync('openssl', ['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '2',
        '-subj', '/CN=flacmn deck', '-keyout', p.join(keys.path, 'key.pem'), '-out', p.join(keys.path, 'cert.pem')]);
    expect(made.exitCode, 0, reason: '${made.stderr}');
    final pem = File(p.join(keys.path, 'cert.pem')).readAsStringSync();
    final der = base64.decode(pem.split('\n').where((l) => l.isNotEmpty && !l.startsWith('-----')).join());
    final pin = sha256.convert(der).toString();
    final tls = SecurityContext()
      ..useCertificateChain(p.join(keys.path, 'cert.pem'))
      ..usePrivateKey(p.join(keys.path, 'key.pem'));
    final asked = <String>[];
    final away = await player(files, asked, tls: tls);
    addTearDown(() => away.close(force: true));
    final home = await player(files, asked);
    final pi = at(home), client = SyncClient(pi, token: 'tok');
    final offered = await client.albums();
    client.close();
    await home.close(force: true);                                  // out of the house: home doesn't answer

    final s = Streamer(p.join(tmp.path, 'stream'), token: (_) => 'tok')..remember(pi, offered);
    final a = s.albums().single;
    await expectLater(s.fetch(a.tracks[0].path),                    // nothing known about outside yet
        throwsA(isA<SyncException>().having((e) => e.message, 'message', contains('on its Wi-Fi'))));

    s.learn('pi', {'cert_sha256': pin, 'away': {'status': 'ready', 'public': '127.0.0.1:${away.port}',
        'ipv6': '2001:db8::7', 'port': away.port, 'message': 'Ready'}});
    expect(s.awayRoutes('pi'), [(host: '127.0.0.1', port: away.port, pin: pin), (host: '2001:db8::7', port: away.port, pin: pin)]);
    // the player's Tailscale name and address (flacmn-pi tailnet_addresses) come after, on the same port and pin
    s.learn('pi', {'cert_sha256': pin, 'away': {'status': 'shared', 'public': null, 'port': away.port,
        'tailnet': ['deck.tail1.ts.net', '100.64.1.2'], 'message': 'Shared'}});
    expect(s.awayRoutes('pi'), [(host: 'deck.tail1.ts.net', port: away.port, pin: pin), (host: '100.64.1.2', port: away.port, pin: pin)]);
    expect(s.tailnet('pi'), ['deck.tail1.ts.net', '100.64.1.2']);
    s.learn('pi', {'cert_sha256': pin, 'away': {'status': 'ready', 'public': '127.0.0.1:${away.port}',
        'ipv6': '2001:db8::7', 'port': away.port, 'message': 'Ready'}});
    await s.fetch(a.tracks[0].path);
    expect(File(a.tracks[0].path).lengthSync(), 5000);
    expect(await s.reach('pi', (c) async => (await c.albums()).length, awayOnly: true), 1);   // Test away from home
    expect(Streamer(s.dir, token: (_) => 'tok')..load(), predicate<Streamer>((t) => t.awayRoutes('pi').length == 2));

    // another certificate there (someone else's server at that address) is refused
    s.learn('pi', {'cert_sha256': '00' * 32, 'away': {'status': 'ready', 'public': '127.0.0.1:${away.port}',
        'port': away.port}});
    await expectLater(s.fetch(a.tracks[1].path),
        throwsA(isA<SyncException>().having((e) => e.message, 'message', contains('It updates when you\'re home'))));
    expect(asked.where((x) => x == '02 Nobody.flac'), isEmpty);
  }, skip: Process.runSync('which', ['openssl']).exitCode == 0 ? null : 'needs openssl');

  test('Streaming quality: a smaller copy is fetched beside the song, and a cached song plays as it is', () async {
    final asked = <String>[];
    final server = await player(files, asked);
    addTearDown(() => server.close(force: true));
    final client = SyncClient(at(server), token: 'tok');
    addTearDown(client.close);
    final dir = p.join(tmp.path, 'stream');
    final s = Streamer(dir, token: (_) => 'tok');
    s.remember(at(server), await client.albums());
    final [a] = s.albums();
    await s.fetch(a.tracks[0].path);                                // at Original
    s.quality = StreamQuality.aac128;
    expect(s.here(a.tracks[1].path), isFalse);
    await s.fetch(a.tracks[1].path);                                // the player can't say it makes AAC yet
    expect(asked, ['01 Be My Husband.flac', '02 Nobody.flac']);
    s.learn('pi', await client.info());
    await s.fetch(a.tracks[2].path);
    expect(asked.last, '03 Sinnerman.flac');                       // at home: the deck's AAC would be slower
    s.quality = StreamQuality.aac128;
    final path = a.tracks[1].path;                                   // as if it had been fetched away from home
    File(path).deleteSync();
    final copy = '${p.withoutExtension(path)}.aac128.m4a';
    File(copy).writeAsBytesSync([1, 2, 3]);
    expect(s.file(path), copy);
    expect((s.here(path), s.sentAs(path)), (true, 'AAC 128'));
    expect((s.file(a.tracks[0].path), s.sentAs(a.tracks[0].path)), (a.tracks[0].path, null));   // whole already
    expect((Streamer(dir, token: (_) => 'tok')..load()).quality, StreamQuality.aac128);        // kept
    expect(StreamQuality.cd.copyFor('lossless'), isNull);
    expect(StreamQuality.cd.copyFor('hires'), 'cd');
    expect(StreamQuality.aac256.copyFor('lossy'), isNull);
    expect(StreamQuality.aac256.copyFor('lossless'), 'aac256');
    expect(StreamQuality.aac256.copyFor('lossless', home: true), isNull);
    expect(StreamQuality.aac128.copyFor('hires', home: true), 'cd');
    expect(StreamQuality.original.copyFor('hires', home: true), isNull);
    // away, a deck that sends AAC as it makes it is asked for ADTS; an older deck for its .m4a
    expect(StreamQuality.asked('aac256', ['cd', 'aac256', 'aac128', 'aac256-adts', 'aac128-adts']), 'aac256-adts');
    expect(StreamQuality.asked('aac128', ['cd', 'aac256', 'aac128']), 'aac128');
    expect(StreamQuality.asked('cd', ['cd', 'aac256-adts']), 'cd');
    expect(StreamQuality.asked('aac128', ['cd']), isNull);
    expect(StreamQuality.asked('aac128', null), isNull);
    final adts = '${p.withoutExtension(path)}.aac128-adts.aac';
    File(copy).renameSync(adts);
    s.learn('pi', {'cert_sha256': '', 'formats': ['aac128', 'aac128-adts']});     // a deck from 2026-11-10 on
    expect((s.file(path), s.sentAs(path)), (adts, 'AAC 128'));
  });

  test('an AAC copy sent as ADTS starts once its tag and 128 KiB are here', () {
    final f = File(p.join(tmp.path, '.01.aac128-adts.aac.part'));
    final tag = [...ascii.encode('ID3'), 3, 0, 0, 0, 0, 1, 8, ...List.filled(136, 0)];
    f.writeAsBytesSync(tag.sublist(0, 40));
    expect(audioStart(f), isNull);                               // the tag isn't all here
    f.writeAsBytesSync([...tag, 0xff, 0xf1]);
    expect(audioStart(f), 146);
    expect(id3End(File(p.join(tmp.path, 'none'))), isNull);
    expect((startBytesOf('a.aac'), startBytesOf('a.flac')), (aacStartBytes, startBytes));
    expect([arrivesPlaying('a.cd.flac'), arrivesPlaying('a.aac128-adts.aac'), arrivesPlaying('a.aac128.m4a')],
        [true, true, false]);
  });

  test('a song the player no longer has says so, not just "404"', () async {
    final server = await player(files, []);
    addTearDown(() => server.close(force: true));
    final s = Streamer(p.join(tmp.path, 'stream'), token: (_) => 'tok')
      ..remember(at(server), await SyncClient(at(server), token: 'tok').albums());
    final [a] = s.albums();
    files.remove('03 Sinnerman.flac');                             // its drive came unplugged, say
    addTearDown(() => files['03 Sinnerman.flac'] = song(7000, 3));
    await expectLater(s.fetch(a.tracks[2].path), throwsA(isA<SyncException>()
        .having((e) => e.message, 'message', contains('doesn\'t have 03 Sinnerman any more'))
        .having((e) => e.status, 'status', 404)));
  });

  test('a streamed album keeps its colour when the app\'s folder moves (each install)', () async {
    final server = await player(files, []);
    addTearDown(() => server.close(force: true));
    final client = SyncClient(at(server), token: 'tok');
    addTearDown(client.close);
    final offered = await client.albums();
    final before = Streamer(p.join(tmp.path, 'old', 'stream'), token: (_) => 'tok')..remember(at(server), offered);
    final [a] = before.albums();
    expect(before.traceOf(a.dir), isNull);                         // not read from its cover yet
    before
      ..setTrace(a.dir, '#123456')
      ..saveTraces();
    Directory(p.join(tmp.path, 'old')).renameSync(p.join(tmp.path, 'new'));     // iOS moved the app's folder
    final dir = p.join(tmp.path, 'new', 'stream');
    final after = Streamer(dir, token: (_) => 'tok')..load();
    final [moved] = after.albums();
    expect((moved.trace, after.traceOf(moved.dir)), ('#123456', '#123456'));

    // kept the old way, by the cache's full path in the app's old folder
    final file = File(p.join(dir, 'players.json')), j = jsonDecode(file.readAsStringSync()) as Map;
    j['traces'] = {'/var/old/Library/Application Support/stream/0123456789ab/Nina Simone/Pastel Blues': '#654321'};
    file.writeAsStringSync(jsonEncode(j));
    expect((Streamer(dir, token: (_) => 'tok')..load()).albums().single.trace, '#654321');
  });

  /// A stand-in player in front of [fast] whose file requests [hold] may answer itself (true) or leave hanging.
  Future<HttpServer> proxy(HttpServer fast, Future<bool> Function(HttpRequest req) hold) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      if (await hold(req)) return;
      final c = await HttpClient().open(req.method, '127.0.0.1', fast.port, req.uri.toString());
      req.headers.forEach((k, v) => c.headers.set(k, v));
      final r = await c.close();
      req.response.statusCode = r.statusCode;
      await r.pipe(req.response);
    });
    return server;
  }

  test('a player that stops answering, or stops sending, is given up on rather than waited for for good', () async {
    final waits = (SyncClient.answerWait, SyncClient.stallWait);
    SyncClient.answerWait = SyncClient.stallWait = const Duration(milliseconds: 300);
    addTearDown(() {
      SyncClient.answerWait = waits.$1;
      SyncClient.stallWait = waits.$2;
    });
    final fast = await player(files, []);
    addTearDown(() => fast.close(force: true));
    final server = await proxy(fast, (req) async {
      switch (req.uri.queryParameters['path']) {
        case '01 Be My Husband.flac':
          return true;                                             // no answer at all
        case '02 Nobody.flac':                                     // a start, then nothing (raw: the server buffers)
          final socket = await req.response.detachSocket(writeHeaders: false);
          socket
            ..write('HTTP/1.1 200 OK\r\ncontent-length: 6000\r\n\r\n')
            ..add(List.filled(1000, 2));
          await socket.flush();
          return true;
      }
      return false;
    });
    addTearDown(() => server.close(force: true));
    final s = Streamer(p.join(tmp.path, 'stream'), token: (_) => 'tok')
      ..remember(at(server), await SyncClient(at(server), token: 'tok').albums());
    final [a] = s.albums();
    await expectLater(s.fetch(a.tracks[0].path).timeout(const Duration(seconds: 5)), throwsA(isA<SyncException>()));
    await expectLater(s.fetch(a.tracks[1].path).timeout(const Duration(seconds: 5)), throwsA(isA<SyncException>()));
    final part = File(p.join(p.dirname(a.tracks[1].path), '.02 Nobody.flac.part'));
    expect(part.lengthSync(), 1000);                               // kept: it carries on from there next time
    await s.fetch(a.tracks[2].path);                               // and the player is still asked for the rest
    expect(s.here(a.tracks[2].path), isTrue);
  });

  test('a new song picked while another is still coming keeps the dots until it\'s here, then plays', () async {
    final fast = await player(files, []);
    addTearDown(() => fast.close(force: true));
    final server = await proxy(fast, (req) async {
      switch (req.uri.queryParameters['path']) {
        case '01 Be My Husband.flac':
          return true;                                             // never comes: given up when song 2 is picked
        case '02 Nobody.flac':
          await Future<void>.delayed(const Duration(milliseconds: 400));
      }
      return false;
    });
    addTearDown(() => server.close(force: true));
    final docs = p.join(tmp.path, 'Documents'), support = p.join(tmp.path, 'Support');
    write(p.join(docs, 'Mine', 'Own', '01.flac'), flacBytes(tags: {'ALBUM': 'Own', 'ARTIST': 'Me', 'TITLE': 'Two'}));
    folders = [docs];
    Pairings(p.join(support, 'pairings.json')).save('pi', 'tok');
    final c = Collection(support: support);
    await c.rescan();
    final client = SyncClient(at(server), token: 'tok');
    addTearDown(client.close);
    Pairings(p.join(c.support!, 'pairings.json')).save((at(server)).id, 'tok');   // paired: its albums show

    c.streamer!.remember(at(server), await client.albums());
    await c.rescan();
    final a = c.library.albums.firstWhere((a) => a.player.isNotEmpty), paths = [for (final t in a.tracks) t.path];

    final first = c.play(paths);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(c.waiting, isTrue);
    final second = c.play(paths, 1);
    await first;                                                   // stopped: it gives way
    expect((c.waiting, c.nowPath), (true, paths[1]));              // song 2's dots stay while it comes
    await second;
    expect(c.waiting, isFalse);
    final set = calls.lastWhere((m) => m.method == 'setQueue').arguments as Map;
    expect(((set['items'] as List).last as Map)['path'], paths[1]);
    expect(set['index'], 1);
    expect(c.error, isNull);
  });

  test('the streaming cache\'s size is kept, and at home more of the queue is fetched ahead', () {
    final dir = p.join(tmp.path, 'stream');
    final s = Streamer(dir, token: (_) => 'tok')..remember(const Computer(id: 'pi', name: 'Deck', host: '127.0.0.1', port: 1), [], deck: true);
    expect(s.capGB, 2);
    s.capGB = 10;
    expect(s.cap, 10 * (1 << 30));
    expect((Streamer(dir, token: (_) => 'tok')..load()).capGB, 10);
    expect(s.atHome, isFalse);                                      // not reached yet
  });
}
