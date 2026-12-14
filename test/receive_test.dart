// The phone's side of docs/receive-from-desktop.md, against a small server that follows that document.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flacmn/sync/receive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// What the stand-in desktop was told and does: what the phone said it plays, the albums asked for, and files to
/// send damaged (a wrong byte) the next n times they're fetched.
class Desk {
  Map<Object?, Object?>? paired, had;
  final wanted = <List<Object?>>[];
  final damaged = <String, int>{};
  var stopped = false; // Stop pressed on the computer: the album's files answer 410
  var fetched = 0;
  var preparing = 0; // /phone/albums says "preparing" this many more times
  var albums = <Map<String, Object?>>[]; // offered besides the main album (chosen on the phone)
  List<Map<String, Object?>>? customTags; // Settings › Custom tags; null: an older computer
  var custom = <String, String>{}; // the main album's choices
}

/// A stand-in for desktop flacmn: code 123456, one album of two files (one in a disc folder), each listed with its
/// SHA-256 (`hashes: false` for an older computer), and a library of three albums to choose from.
Future<HttpServer> desktop(
  Map<String, List<int>> files, {
  String dir = 'Nina Simone/Pastel Blues',
  Desk? desk,
  bool hashes = true,
  bool library = true,
}) async {
  final d = desk ?? Desk();
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final lib = [
    for (final (i, t) in ['Pastel Blues', 'Wild Is the Wind', 'Baltimore'].indexed)
      {
        'id': 'L$i',
        'title': t,
        'artist': 'Nina Simone',
        'year': '${1965 + i}',
        'quality': 'lossless',
        'size': 1000 * (i + 1),
        if (i == 0) 'cover': '/phone/cover?id=L0',
        if (i == 0) 'on_phone': true,
      },
  ];
  server.listen((req) async {
    final res = req.response;
    final authed = req.headers.value('authorization') == 'Bearer tok';
    final path = req.uri.queryParameters['path'] ?? '';
    if (req.uri.path == '/phone/pair') {
      final body = jsonDecode(await utf8.decodeStream(req)) as Map;
      d.paired = body;
      if (body['code'] == '123456') {
        res.write(jsonEncode({'token': 'tok', 'id': 'mac-id', 'name': 'flacmn on a Mac'}));
      } else {
        res.statusCode = 403;
      }
    } else if (!authed) {
      res.statusCode = 401;
    } else if (req.uri.path == '/phone/albums') {
      res.write(
        jsonEncode({
          'albums': [
            {
              'id': 'a1',
              'artist': 'Nina Simone',
              'title': 'Pastel Blues',
              'dir': dir,
              'files': [
                for (final e in files.entries)
                  {'path': e.key, 'size': e.value.length, if (hashes) 'sha256': sha256.convert(e.value).toString()},
              ],
              if (d.custom.isNotEmpty) 'custom': d.custom,
            },
            ...d.albums,
          ],
          if (d.preparing > 0) 'preparing': true,
          if (d.customTags != null) 'custom_tags': d.customTags,
        }),
      );
      if (d.preparing > 0) d.preparing--;
    } else if (req.uri.path == '/phone/file' && '${req.uri.queryParameters['album']}'.startsWith('w')) {
      res.add(const [1, 2, 3]); // an album chosen on the phone
    } else if (req.uri.path == '/phone/file' && d.stopped) {
      res.statusCode = 410;
    } else if (req.uri.path == '/phone/file' && files.containsKey(path)) {
      d.fetched++;
      final bytes = [...files[path]!];
      if ((d.damaged[path] ?? 0) > 0) {
        d.damaged[path] = d.damaged[path]! - 1;
        bytes[bytes.length ~/ 2] ^= 1; // arrives whole, with one wrong bit
      }
      res.add(bytes);
    } else if (req.uri.path == '/phone/have') {
      d.had = jsonDecode(await utf8.decodeStream(req)) as Map;
      res.write('{"ok": true}');
    } else if (library && req.uri.path == '/phone/library') {
      final off = int.parse(req.uri.queryParameters['offset'] ?? '0'),
          lim = int.parse(req.uri.queryParameters['limit'] ?? '500');
      res.write(jsonEncode({'albums': lib.skip(off).take(lim).toList(), 'total': lib.length, 'offset': off}));
    } else if (library && req.uri.path == '/phone/cover' && req.uri.queryParameters['id'] == 'L0') {
      res.add(const [0xFF, 0xD8, 1, 2, 3]);
    } else if (library && req.uri.path == '/phone/want') {
      final ids = (jsonDecode(await utf8.decodeStream(req)) as Map)['albums'] as List;
      d.wanted.add(ids);
      d.preparing = 1; // gets them ready, then offers them
      d.albums = [
        for (final id in ids)
          {
            'id': 'w$id',
            'artist': 'Nina Simone',
            'title': '$id',
            'dir': 'Nina Simone/$id',
            'files': [
              {
                'path': '01.flac',
                'size': 3,
                'sha256': sha256.convert([1, 2, 3]).toString(),
              },
            ],
          },
      ];
      res.write(
        jsonEncode({
          'added': ids.length,
          'albums': [
            for (final id in ids) {'id': id, 'format': 'flac16'},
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
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('recv'));
  tearDown(() => tmp.deleteSync(recursive: true));

  Computer at(HttpServer s) => Computer(id: 'mac', name: 'flacmn on a Mac', host: '127.0.0.1', port: s.port);

  test('pairs with the code, lists the album, copies it, then skips what it has', () async {
    final files = {'CD1/01 - Be My Husband.flac': List.filled(70000, 1), 'cover.jpg': utf8.encode('IMG')};
    final server = await desktop(files);
    addTearDown(() => server.close(force: true));
    final client = SyncClient(at(server));
    addTearDown(client.close);

    await expectLater(client.pair('999999', 'iPhone'), throwsA(isA<SyncException>()));
    expect(await client.pair('123456', 'iPhone'), 'tok');
    expect((client.pairedId, client.pairedName), ('mac-id', 'flacmn on a Mac')); // the computer's own id and name
    final [album] = await client.albums();
    expect((album.title, album.size), ('Pastel Blues', 70003));
    expect(SyncClient.present(album, tmp.path), 0);

    var last = 0;
    await client.download(album, tmp.path, progress: (done, _) => last = done);
    expect(last, 70003);
    final song = File(p.join(tmp.path, 'Nina Simone', 'Pastel Blues', 'CD1', '01 - Be My Husband.flac'));
    expect(song.lengthSync(), 70000);
    expect(tmp.listSync(recursive: true).where((e) => e.path.endsWith('.part')), isEmpty);
    expect(SyncClient.present(album, tmp.path), album.size);
  });

  test('a file that stops arriving mid-way gives up after a quiet spell, keeping its .part to carry on', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      final res = req.response
        ..bufferOutput = false
        ..contentLength = 1000
        ..add(List.filled(400, 7));
      await res.flush(); // then nothing: the Wi-Fi went quiet
    });
    final was = SyncClient.stallWait;
    SyncClient.stallWait = const Duration(milliseconds: 300);
    addTearDown(() => SyncClient.stallWait = was);
    final client = SyncClient(at(server), token: 'tok');
    addTearDown(client.close);
    const album = OfferedAlbum(id: 'a1', artist: 'A', title: 'T', dir: 'A/T', files: [OfferedFile('01.flac', 1000)]);
    final dest = File(p.join(tmp.path, 'A', 'T', '01.flac'));
    await expectLater(
      client.fetch(album, album.files.single, dest).timeout(const Duration(seconds: 5)),
      throwsA(isA<SyncException>()),
    );
    expect(File(p.join(dest.parent.path, '.01.flac.part')).lengthSync(), 400);
    expect(dest.existsSync(), isFalse);
  });

  test('a lost token asks for pairing again', () async {
    final server = await desktop({
      'a.flac': [1],
    });
    addTearDown(() => server.close(force: true));
    final client = SyncClient(at(server), token: 'old');
    addTearDown(client.close);
    await expectLater(client.albums(), throwsA(isA<SyncException>().having((e) => e.unpaired, 'unpaired', true)));
  });

  test('too many wrong codes (429) says when to try again, from Retry-After', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      await req.drain<void>();
      req.response
        ..statusCode = 429
        ..headers.set('Retry-After', '300');
      await req.response.close();
    });
    final client = SyncClient(at(server));
    addTearDown(client.close);
    await expectLater(
      client.pair('123456', 'phone'),
      throwsA(
        isA<SyncException>()
            .having((e) => e.message, 'message', 'Too many wrong codes. Try again in 5 minutes.')
            .having((e) => e.status, 'status', 429),
      ),
    );
    expect(waitWords(retryAfter(null)), 'a minute');
    expect(waitWords(retryAfter('61')), '2 minutes');
    final now = DateTime.utc(2026, 11, 9, 12);
    expect(retryAfter(HttpDate.format(now.add(const Duration(minutes: 10))), now: now), const Duration(minutes: 10));
    expect(waitWords(const Duration(hours: 3)), '3 hours');
  });

  test('refuses paths that would leave the receiving folder', () async {
    expect(safeRelative('Artist/Album'), p.join('Artist', 'Album'));
    for (final bad in ['../x', '/etc/x', 'a/../../x', 'a\\b', '.hidden/x', 'a//b', '']) {
      expect(safeRelative(bad), isNull, reason: bad);
    }
    final server = await desktop({
      'a.flac': [1],
    }, dir: '../Escape');
    addTearDown(() => server.close(force: true));
    final client = SyncClient(at(server), token: 'tok');
    addTearDown(client.close);
    final [album] = await client.albums();
    await expectLater(client.download(album, tmp.path), throwsA(isA<SyncException>()));
    expect(tmp.listSync(), isEmpty);
  });

  test('a typed address: as the computer shows it, with http:// or a name, kept by host', () {
    final k = parseAddress(' 130.63.220.149:55324 ')!;
    expect(
      (k.host, k.port, k.id, k.typed, k.address),
      ('130.63.220.149', 55324, 'addr:130.63.220.149', true, '130.63.220.149:55324'),
    );
    expect(parseAddress('http://130.63.220.149:55324/')!.address, '130.63.220.149:55324');
    expect(parseAddress('Sams-Mac.local:8080')!.host, 'sams-mac.local');
    expect(parseAddress('130.63.220.149:1234')!.id, k.id); // a new port: the same pairing
    for (final bad in ['', '130.63.220.149', ':55324', '130.63.220.149:0', 'x:70000', 'a b:1', '.local:1', 'a..b:1']) {
      expect(parseAddress(bad), isNull, reason: bad);
    }
    expect(Computer.fromMap({'id': 'mac', 'name': 'flacmn', 'host': '10.0.0.2', 'port': 1}).typed, isFalse);
  });

  test('typed computers are remembered by host, the newest port kept, and can be forgotten', () {
    final list = TypedComputers(p.join(tmp.path, 'sub', 'computers.json'));
    expect(list.read(), isEmpty);
    list.save(Computer.typed('10.0.0.2', 1000));
    list.save(Computer.typed('mac.local', 2000));
    list.save(Computer.typed('10.0.0.2', 1001)); // flacmn opened again on a new port
    expect([for (final k in list.read()) k.address], ['mac.local:2000', '10.0.0.2:1001']);
    list.save(Computer.typed('mac.local', 2000, name: 'flacmn on a Mac')); // named by its pairing answer
    expect(list.read().last.name, 'flacmn on a Mac');
    list.forget(Computer.typed('mac.local', 1));
    expect([for (final k in list.read()) k.address], ['10.0.0.2:1001']);
  });

  test('pairings are remembered per computer', () {
    final pairings = Pairings(p.join(tmp.path, 'pairings.json'));
    expect(pairings.token('mac'), isNull);
    pairings.save('mac', 'tok');
    expect(Pairings(p.join(tmp.path, 'pairings.json')).token('mac'), 'tok');
    pairings.save('mac', null);
    expect(pairings.token('mac'), isNull);
  });

  test('each file is checked by its SHA-256 as it arrives; a damaged copy is fetched again once', () async {
    final files = {'01.flac': List.generate(90000, (i) => i % 251), 'cover.jpg': utf8.encode('IMG')};
    final desk = Desk()..damaged['01.flac'] = 1;
    final server = await desktop(files, desk: desk);
    addTearDown(() => server.close(force: true));
    final client = SyncClient(at(server), token: 'tok');
    addTearDown(client.close);
    final [album] = await client.albums();
    expect(album.files.first.sha256, sha256.convert(files['01.flac']!).toString());
    await client.download(album, tmp.path);
    final song = File(p.join(tmp.path, 'Nina Simone', 'Pastel Blues', '01.flac'));
    expect(song.readAsBytesSync(), files['01.flac']);
    expect(desk.fetched, 3, reason: 'the damaged one twice, the cover once');
    final kept = ReceivedHashes(p.join(tmp.path, 'Nina Simone', 'Pastel Blues')).read();
    expect(kept['01.flac'], album.files.first.sha256);
    expect(SyncClient.present(album, tmp.path), album.size);
  });

  test('an album taken back by Stop on the computer answers 410, said as stopped there', () async {
    final server = await desktop({'01.flac': List.generate(500, (i) => i % 9)}, desk: Desk()..stopped = true);
    addTearDown(() => server.close(force: true));
    final client = SyncClient(at(server), token: 'tok');
    addTearDown(client.close);
    final [album] = await client.albums();
    await expectLater(
      client.download(album, tmp.path),
      throwsA(
        isA<SyncException>()
            .having((e) => e.status, 'status', 410)
            .having((e) => e.message, 'message', 'Stopped on a Mac'),
      ),
    );
  });

  test('damaged twice: nothing under its name, and said in plain words', () async {
    final files = {'01.flac': List.generate(5000, (i) => i % 7)};
    final desk = Desk()..damaged['01.flac'] = 2;
    final server = await desktop(files, desk: desk);
    addTearDown(() => server.close(force: true));
    final client = SyncClient(at(server), token: 'tok');
    addTearDown(client.close);
    final [album] = await client.albums();
    await expectLater(
      client.download(album, tmp.path),
      throwsA(
        isA<SyncException>().having(
          (e) => e.message,
          'message',
          '01.flac arrived damaged twice. Receive again to retry.',
        ),
      ),
    );
    final dir = Directory(p.join(tmp.path, 'Nina Simone', 'Pastel Blues'));
    expect(
      dir.listSync().map((e) => p.basename(e.path)).where((n) => n.endsWith('.flac') || n.endsWith('.part')),
      isEmpty,
    );
  });

  test('a resumed file is hashed from its part and the rest', () async {
    final files = {'01.flac': List.generate(70000, (i) => (i * 7) % 256)};
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final data = files['01.flac']!, from = 30000;
    server.listen((req) async {
      final res = req.response;
      expect(req.headers.value(HttpHeaders.rangeHeader), 'bytes=$from-');
      res.statusCode = 206;
      res.add(data.sublist(from));
      await res.close();
    });
    final client = SyncClient(at(server), token: 'tok');
    addTearDown(client.close);
    final f = OfferedFile('01.flac', data.length, sha256: sha256.convert(data).toString());
    final album = OfferedAlbum(id: 'a1', artist: 'A', title: 'T', dir: 'A/T', files: [f]);
    final dest = File(p.join(tmp.path, 'A', 'T', '01.flac'));
    dest.parent.createSync(recursive: true);
    partOf(dest).writeAsBytesSync(data.sublist(0, from));
    await client.fetch(album, f, dest);
    expect(dest.readAsBytesSync(), data);
  });

  test('a file the computer changed in place (same size, new hash) is fetched again; one from before is not', () async {
    final album = OfferedAlbum(
      id: 'a',
      artist: 'A',
      title: 'T',
      dir: 'A/T',
      files: [
        const OfferedFile('01.flac', 3, sha256: 'new'),
        const OfferedFile('02.flac', 3, sha256: 'x'),
      ],
    );
    final dir = Directory(p.join(tmp.path, 'A', 'T'))..createSync(recursive: true);
    File(p.join(dir.path, '01.flac')).writeAsBytesSync([1, 2, 3]);
    File(p.join(dir.path, '02.flac')).writeAsBytesSync([1, 2, 3]);
    ReceivedHashes(dir.path).put('01.flac', 'old'); // 02 came before hashes: taken at its size
    expect(SyncClient.present(album, tmp.path), 3);
    expect(SyncClient.sameHash(null, 'x'), isTrue);
    expect(SyncClient.sameHash('a', null), isTrue);
  });

  test('an older computer without hashes: checked by size, as before', () async {
    final files = {'01.flac': List.filled(1000, 9)};
    final server = await desktop(files, hashes: false);
    addTearDown(() => server.close(force: true));
    final client = SyncClient(at(server), token: 'tok');
    addTearDown(client.close);
    final [album] = await client.albums();
    expect(album.files.single.sha256, isNull);
    await client.download(album, tmp.path);
    expect(File(p.join(tmp.path, 'Nina Simone', 'Pastel Blues', '01.flac')).lengthSync(), 1000);
  });

  test('the phone says what it plays when it pairs and with what it has', () async {
    final desk = Desk();
    final server = await desktop({
      'a.flac': [1],
    }, desk: desk);
    addTearDown(() => server.close(force: true));
    final client = SyncClient(at(server));
    addTearDown(client.close);
    await client.pair('123456', 'iPhone', says: phoneSays(ios: true));
    expect(desk.paired!['platform'], 'ios');
    expect(desk.paired!['plays'], isNot(contains('opus')));
    expect(desk.paired!['plays'], containsAll(['flac', 'alac', 'aac', 'mp3']));
    await client.have(const [], says: phoneSays(ios: false));
    expect(desk.had!['plays'], containsAll(['vorbis', 'opus']));
    expect(phonePlays(ios: true), isNot(contains('vorbis')));
  });

  test('choosing albums on the phone: the library a page at a time, its covers, and asking for some', () async {
    final desk = Desk();
    final server = await desktop({
      'a.flac': [1],
    }, desk: desk);
    addTearDown(() => server.close(force: true));
    final client = SyncClient(at(server), token: 'tok');
    addTearDown(client.close);
    final page = await client.library(limit: 2);
    expect((page!.albums.length, page.total), (2, 3));
    final all = await client.wholeLibrary(page: 2);
    expect([for (final a in all!) a.title], ['Pastel Blues', 'Wild Is the Wind', 'Baltimore']);
    expect((all.first.onPhone, all.first.year, all.first.size, all[1].cover), (true, '1965', 1000, null));
    expect(await client.cover(all.first.cover!), [0xFF, 0xD8, 1, 2, 3]);
    expect(await client.want(['L1', 'L2']), 2);
    expect(desk.wanted, [
      ['L1', 'L2'],
    ]);
    await client.albums();
    expect(client.preparing, isTrue, reason: 'getting them ready: ask again');
    final offered = await client.albums();
    expect(client.preparing, isFalse);
    expect([for (final a in offered) a.title], ['Pastel Blues', 'L1', 'L2']);
  });

  test('an older computer has no library to choose from', () async {
    final server = await desktop({
      'a.flac': [1],
    }, library: false);
    addTearDown(() => server.close(force: true));
    final client = SyncClient(at(server), token: 'tok');
    addTearDown(client.close);
    expect(await client.library(), isNull);
    expect(await client.wholeLibrary(), isNull);
  });
}
