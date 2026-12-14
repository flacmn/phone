// Copies through iOS's background downloader (lib/sync/background.dart), against a stand-in for its native side
// (Copier.swift) that fetches over HTTP as it does: a file into a file of its own, then into the part whole.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flacmn/sync/background.dart';
import 'package:flacmn/sync/receive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'receive_test.dart' show Desk, desktop;

/// Copier.swift's part, in Dart: each job fetched by itself, written into its part only when whole (appended after
/// a 206, in place after a 200), its outcome kept until taken. [held]: queued jobs wait for [release].
class StandIn implements CopyPort {
  StandIn({this.held = false});
  bool held;
  final _events = StreamController<Map<Object?, Object?>>.broadcast();
  final queued = <String>[], cancelled = <String>[], taken = <String>[];
  final outcomes = <String, Map<Object?, Object?>>{};
  final _running = <String, Map<String, Object?>>{};
  final _http = HttpClient();
  var cancelledAll = 0;

  @override
  Stream<Map<Object?, Object?>> get events => _events.stream;

  @override
  Future<Map<Object?, Object?>> queue(List<Map<String, Object?>> jobs, {String label = ''}) async {
    final states = <Object?, Object?>{};
    for (final j in jobs) {
      final id = j['id'] as String;
      if (outcomes[id] case final o?) {
        states[id] = o;
      } else if (_running.containsKey(id)) {
        states[id] = 'pending';
      } else {
        queued.add(id);
        _running[id] = j;
        states[id] = 'queued';
        if (!held) unawaited(_run(id));
      }
    }
    return states;
  }

  void release() {
    held = false;
    for (final id in [..._running.keys]) {
      unawaited(_run(id));
    }
  }

  Future<void> _run(String id) async {
    final j = _running[id]!;
    final part = File(j['part'] as String), from = j['from'] as int;
    Map<Object?, Object?> outcome = {'event': 'done'};
    try {
      final req = await _http.getUrl(Uri.parse(j['url'] as String));
      (j['headers'] as Map<String, String>).forEach(req.headers.set);
      if (from > 0) req.headers.set(HttpHeaders.rangeHeader, 'bytes=$from-');
      final res = await req.close();
      final body = <int>[];
      await for (final chunk in res) {
        if (!_running.containsKey(id)) throw const CopyFailed(cancelled: true);
        body.addAll(chunk);
        _events.add({'id': id, 'event': 'progress', 'got': (res.statusCode == 206 ? from : 0) + body.length});
      }
      if (res.statusCode == 200) {
        part.parent.createSync(recursive: true);
        part.writeAsBytesSync(body);
      } else if (res.statusCode == 206) {
        part.writeAsBytesSync(body, mode: FileMode.append);
      } else if (res.statusCode != 416) {
        outcome = {'event': 'failed', 'status': res.statusCode, 'message': utf8.decode(body, allowMalformed: true)};
      }
    } on CopyFailed {
      outcome = {'event': 'failed', 'message': 'cancelled', 'cancelled': true};
    }
    _running.remove(id);
    outcomes[id] = outcome;
    _events.add({'id': id, ...outcome});
  }

  @override
  Future<void> take(List<String> ids) async {
    taken.addAll(ids);
    for (final id in ids) {
      outcomes.remove(id);
    }
  }

  @override
  Future<void> cancel([List<String>? ids]) async {
    if (ids == null) cancelledAll++;
    for (final id in ids ?? [..._running.keys]) {
      cancelled.add(id);
      _running.remove(id);
    }
  }

  void close() => _http.close(force: true);
}

void main() {
  late Directory tmp;
  late StandIn native;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('bgcopy');
    native = StandIn();
    SyncClient.background = BackgroundCopy(native);
    BackgroundCopy.poll = const Duration(milliseconds: 20);
  });
  tearDown(() async {
    await SyncClient.background?.close();
    SyncClient.background = null;
    native.close();
    tmp.deleteSync(recursive: true);
  });

  Computer at(HttpServer s) => Computer(id: 'mac', name: 'flacmn on a Mac', host: '127.0.0.1', port: s.port);
  Iterable<String> parts() => tmp.listSync(recursive: true).map((e) => e.path).where((x) => x.endsWith('.part'));

  test('an album copied through the downloader: every file queued at once, checked and renamed here', () async {
    final files = {
      'CD1/01 - Be My Husband.flac': List.generate(70000, (i) => i % 251),
      'cover.jpg': utf8.encode('IMG'),
    };
    final desk = Desk();
    final server = await desktop(files, desk: desk);
    addTearDown(() => server.close(force: true));
    final client = SyncClient(at(server), token: 'tok');
    addTearDown(client.close);
    final [album] = await client.albums();

    var last = 0;
    await client.download(album, tmp.path, progress: (done, _) => last = done);
    expect(last, album.size);
    expect(native.queued, hasLength(2), reason: 'each file handed over once');
    expect(desk.fetched, 2);
    final song = File(p.join(tmp.path, 'Nina Simone', 'Pastel Blues', 'CD1', '01 - Be My Husband.flac'));
    expect(song.readAsBytesSync(), files['CD1/01 - Be My Husband.flac']);
    expect(parts(), isEmpty);
    expect(SyncClient.present(album, tmp.path), album.size);
    expect(native.taken.toSet(), native.queued.toSet(), reason: 'every outcome taken, so none is kept natively');

    await client.download(album, tmp.path); // here already: nothing handed over again
    expect(native.queued, hasLength(2));
  });

  test('files that came while the app was away are found whole and not fetched again', () async {
    final files = {'01.flac': List.filled(50000, 3), '02.flac': List.filled(40000, 4)};
    final desk = Desk();
    final server = await desktop(files, desk: desk);
    addTearDown(() => server.close(force: true));
    final client = SyncClient(at(server), token: 'tok');
    addTearDown(client.close);
    final [album] = await client.albums();

    // the copy was handed over, then the app was closed: a new start knows nothing of it
    await SyncClient.background!.queue(client.jobs(album, tmp.path));
    await Future.doWhile(() => Future.delayed(const Duration(milliseconds: 10), () => native._running.isNotEmpty));
    await SyncClient.background!.close();
    SyncClient.background = BackgroundCopy(native);
    expect(parts(), hasLength(2), reason: 'whole parts, waiting for the app');

    await client.download(album, tmp.path);
    expect(desk.fetched, 2, reason: 'fetched once each, by the downloader');
    expect(parts(), isEmpty);
    expect(SyncClient.present(album, tmp.path), album.size);
  });

  test('a fetch still under way when the app comes back is waited for, not started again', () async {
    native.held = true;
    final files = {'01.flac': List.filled(30000, 5)};
    final desk = Desk();
    final server = await desktop(files, desk: desk);
    addTearDown(() => server.close(force: true));
    final client = SyncClient(at(server), token: 'tok');
    addTearDown(client.close);
    final [album] = await client.albums();
    await SyncClient.background!.queue(client.jobs(album, tmp.path));
    final copying = client.download(album, tmp.path);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    native.release();
    await copying;
    expect((native.queued.length, desk.fetched), (1, 1));
    expect(SyncClient.present(album, tmp.path), album.size);
  });

  test('a part already here carries on with Range, and is hashed with the rest', () async {
    final data = List.generate(70000, (i) => (i * 7) % 256), from = 30000;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      expect(req.headers.value(HttpHeaders.rangeHeader), 'bytes=$from-');
      expect(req.headers.value(HttpHeaders.authorizationHeader), 'Bearer tok');
      req.response.statusCode = 206;
      req.response.add(data.sublist(from));
      await req.response.close();
    });
    final client = SyncClient(at(server), token: 'tok');
    addTearDown(client.close);
    final f = OfferedFile('01.flac', data.length, sha256: sha256.convert(data).toString());
    final album = OfferedAlbum(id: 'a1', artist: 'A', title: 'T', dir: 'A/T', files: [f]);
    final dest = File(p.join(tmp.path, 'A', 'T', '01.flac'));
    dest.parent.createSync(recursive: true);
    partOf(dest).writeAsBytesSync(data.sublist(0, from));
    await client.download(album, tmp.path);
    expect(dest.readAsBytesSync(), data);
  });

  test('a damaged file is fetched again once through the downloader', () async {
    final files = {'01.flac': List.generate(20000, (i) => i % 200)};
    final desk = Desk()..damaged['01.flac'] = 1;
    final server = await desktop(files, desk: desk);
    addTearDown(() => server.close(force: true));
    final client = SyncClient(at(server), token: 'tok');
    addTearDown(client.close);
    final [album] = await client.albums();
    await client.download(album, tmp.path);
    expect(desk.fetched, 2);
    expect(File(p.join(tmp.path, 'Nina Simone', 'Pastel Blues', '01.flac')).readAsBytesSync(), files['01.flac']);
  });

  test("the computer's refusals say what they said before: a lost pairing, a file it no longer has", () async {
    final server = await desktop({
      '01.flac': [1, 2, 3],
    });
    addTearDown(() => server.close(force: true));
    final lost = SyncClient(at(server), token: 'old');
    addTearDown(lost.close);
    final f = OfferedFile('01.flac', 3);
    await expectLater(
      lost.download(OfferedAlbum(id: 'a1', artist: 'A', title: 'T', dir: 'A/T', files: [f]), tmp.path),
      throwsA(isA<SyncException>().having((e) => e.unpaired, 'unpaired', isTrue)),
    );
    final client = SyncClient(at(server), token: 'tok');
    addTearDown(client.close);
    final gone = OfferedFile('02.flac', 3);
    await expectLater(
      client.download(OfferedAlbum(id: 'a1', artist: 'A', title: 'T', dir: 'A/U', files: [gone]), tmp.path),
      throwsA(isA<SyncException>().having((e) => e.message, 'message', contains("doesn't have 02 any more"))),
    );
  });

  test('Stop cancels the fetch and says Stopped', () async {
    native.held = true;
    final server = await desktop({'01.flac': List.filled(1000, 1)});
    addTearDown(() => server.close(force: true));
    final client = SyncClient(at(server), token: 'tok');
    addTearDown(client.close);
    final [album] = await client.albums();
    var stop = false;
    final copying = client.download(album, tmp.path, cancelled: () => stop);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    stop = true;
    await expectLater(copying, throwsA(isA<SyncException>().having((e) => e.stopped, 'stopped', isTrue)));
    expect(native.cancelled, hasLength(1));
    await SyncClient.background!.cancelAll();
    expect(native.cancelledAll, 1);
  });

  test('a streamed song is fetched here, not by the downloader: it plays from its part as it grows', () async {
    final files = {'01.flac': List.filled(5000, 9)};
    final server = await desktop(files);
    addTearDown(() => server.close(force: true));
    final client = SyncClient(at(server), token: 'tok');
    addTearDown(client.close);
    final [album] = await client.albums();
    final dest = File(p.join(tmp.path, 'stream', '01.flac'));
    await client.fetch(album, album.files.first, dest);
    expect(dest.lengthSync(), 5000);
    expect(native.queued, isEmpty);
  });

  test('jobs leave out what is here whole, and carry on from a part', () async {
    final files = {'01.flac': List.filled(100, 1), '02.flac': List.filled(100, 2), '03.flac': List.filled(100, 3)};
    final server = await desktop(files, hashes: false);
    addTearDown(() => server.close(force: true));
    final client = SyncClient(at(server), token: 'tok');
    addTearDown(client.close);
    final [album] = await client.albums();
    final dir = Directory(p.join(tmp.path, 'Nina Simone', 'Pastel Blues'))..createSync(recursive: true);
    File(p.join(dir.path, '01.flac')).writeAsBytesSync(files['01.flac']!);
    partOf(File(p.join(dir.path, '02.flac'))).writeAsBytesSync(List.filled(40, 2));
    final jobs = client.jobs(album, tmp.path);
    expect([for (final j in jobs) (p.basename(j.part), j.from)], [('.02.flac.part', 40), ('.03.flac.part', 0)]);
    expect(jobs.first.headers, {'authorization': 'Bearer tok'});
    expect(jobs.first.url.path, '/phone/file');
  });
}
