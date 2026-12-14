// Failures said plainly, and the sizes that matter (the screens' look is in screens_layout_test.dart): a Deck out of reach, words in place of codes, a music
// folder's Remove with Undo, a copy cut off by leaving the app, the decode sizes.
import 'dart:io';

import 'package:flacmn/app/collection.dart';
import 'package:flacmn/app/screens.dart';
import 'package:flacmn/library/library.dart';
import 'package:flacmn/sync/receive.dart';
import 'package:flacmn/sync/stream.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// A port nothing answers on.
  Future<int> closedPort() async {
    final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = s.port;
    await s.close();
    return port;
  }

  Streamer deck(Directory tmp, int port) =>
      Streamer(p.join(tmp.path, 'stream'), token: (_) => 'tok')
        ..remember(Computer(id: 'pi', name: 'flacmn deck on flacmn', host: '127.0.0.1', port: port), [
          const OfferedAlbum(
            id: 'a',
            artist: 'A',
            title: 'T',
            dir: 'A/T',
            files: [OfferedFile('1.flac', 10)],
            tracks: [OfferedTrack('1.flac', 'One', 60)],
          ),
        ], deck: true);

  test('a Deck not paired (any more) offers no albums', () {
    final tmp = Directory.systemTemp.createTempSync('unpaired');
    addTearDown(() => tmp.deleteSync(recursive: true));
    var paired = true;
    final s = Streamer(p.join(tmp.path, 'stream'), token: (_) => paired ? 'tok' : null)
      ..remember(Computer(id: 'pi', name: 'Deck', host: '127.0.0.1', port: 1), [
        const OfferedAlbum(
          id: 'a',
          artist: 'A',
          title: 'T',
          dir: 'A/T',
          files: [OfferedFile('1.flac', 10)],
          tracks: [OfferedTrack('1.flac', 'One', 60)],
        ),
      ], deck: true);
    expect(s.albums(), hasLength(1));
    expect(s.paired, hasLength(1));
    paired = false; // its pairing gone
    expect(s.albums(), isEmpty, reason: 'albums not on the phone are left out with no deck paired');
    expect(s.paired, isEmpty);
  });

  test('a Deck the last try could not reach: its songs fail at once, until it is seen again', () async {
    HttpOverrides.global = null; // real sockets: the test binding answers every request with 400
    final tmp = Directory.systemTemp.createTempSync('reach');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final s = deck(tmp, await closedPort());
    final song = s.albums().single.tracks.single.path;
    expect(s.isDown('pi'), isFalse);
    await expectLater(s.fetch(song), throwsA(isA<SyncException>().having((e) => e.unreachable, 'unreachable', isTrue)));
    expect(s.isDown('pi'), isTrue);
    final again = Stopwatch()..start();
    await expectLater(s.fetch(song), throwsA(isA<SyncException>()));
    expect(again.elapsedMilliseconds, lessThan(200), reason: 'failed at once, no new wait');
    s.seen(const Computer(id: 'pi', name: 'flacmn deck on flacmn', host: '127.0.0.1', port: 1));
    expect(s.isDown('pi'), isFalse, reason: 'found on the Wi-Fi: tried again');
  });

  test("away from home's error names the Deck's own reason (CGNAT, two routers)", () async {
    HttpOverrides.global = null;
    final tmp = Directory.systemTemp.createTempSync('reach');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final s = deck(tmp, await closedPort());
    s.learn('pi', {
      'cert_sha256': 'ab' * 32,
      'away': {'status': 'shared', 'port': 8781, 'message': 'x'},
    });
    expect(s.awayProblem('pi'), contains('shared (CGNAT)'));
    final song = s.albums().single.tracks.single.path;
    await expectLater(
      s.fetch(song),
      throwsA(
        isA<SyncException>().having(
          (e) => e.message,
          'message',
          allOf(contains('flacmn'), contains('CGNAT'), isNot(contains('Address updates'))),
        ),
      ),
    );
    s.learn('pi', {
      'cert_sha256': 'ab' * 32,
      'away': {'status': 'two_routers', 'port': 8781},
    });
    expect(s.awayProblem('pi'), 'behind two routers');
    s.learn('pi', {
      'cert_sha256': 'ab' * 32,
      'away': {'status': 'ready', 'public': '127.0.0.1:1', 'port': 8781},
    });
    expect(s.awayProblem('pi'), isNull);
  });

  test('refusals and folder failures in plain words, never a code or a raw exception', () {
    expect(answeredWith("flacmn on Sam's MacBook Air", 503), "Sam's MacBook Air is busy. Try again.");
    expect(answeredWith('flacmn deck on flacmn', 500), 'flacmn had a problem. Try again.');
    expect(answeredWith('Studio', 404), 'Studio needs updating for this');
    for (final code in [400, 404, 500, 503, 507]) {
      expect(answeredWith('X', code), isNot(contains('$code')));
    }
    expect(
      folderReason(PlatformException(code: 'denied', message: 'flacmn wasn\'t allowed')),
      'not allowed to read it',
    );
    expect(folderReason(PlatformException(code: 'other')), isNot(contains('PlatformException')));
  });

  test('covers decode at the size drawn: a 172 pt card at 3x takes 576 px, not 1080', () {
    expect(CoverArt.decodeStep(172 * 3), 576);
    expect(CoverArt.decodeStep(96 * 3), 384);
    expect(CoverArt.decodeStep(390 * 3), 1080);
  });

  group('with the plugin mocked', () {
    late List<String> folders;
    final calls = <MethodCall>[];
    setUp(() {
      folders = ['/docs', '/music'];
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('flacmn_audio'),
        (call) async {
          calls.add(call);
          if (call.method == 'forgetFolder') folders.remove((call.arguments as Map)['path']);
          return call.method == 'folders' ? folders : null;
        },
      );
      final support = Directory.systemTemp.createTempSync('support');
      addTearDown(() => support.deleteSync(recursive: true));
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => support.path,
      );
    });

    test("a music folder's Remove: its albums leave at once; Undo brings them back without Files", () async {
      final c = Collection(support: Directory.systemTemp.createTempSync('s').path);
      await c.rescan();
      expect(c.folders, ['/docs', '/music']);
      await c.leaveFolder('/music');
      expect(c.folders, ['/docs']);
      expect(calls.where((m) => m.method == 'forgetFolder'), isEmpty, reason: 'not forgotten until the note goes');
      await c.keepFolder('/music');
      expect(c.folders, ['/docs', '/music']);
      await c.leaveFolder('/music');
      await c.forgetFolder('/music'); // the note went without Undo
      expect(calls.where((m) => m.method == 'forgetFolder'), hasLength(1));
      expect(c.folders, ['/docs']);
    });

    test('a failure is said in a note as well as kept for Home', () async {
      final c = Collection(support: Directory.systemTemp.createTempSync('s').path);
      final said = <({String text, bool failure})>[];
      final sub = c.notes.listen(said.add);
      addTearDown(sub.cancel);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('flacmn_audio'),
        (call) async {
          if (call.method == 'pickFolder') throw PlatformException(code: 'denied', message: 'raw');
          return null;
        },
      );
      await c.addFolder();
      await Future<void>.delayed(Duration.zero);
      expect(c.error, 'Couldn\'t add the folder: not allowed to read it');
      expect(said.single, (text: c.error!, failure: true));
    });

    test('a copy cut off by leaving the app carries on when the app comes back', () async {
      final c = Collection(support: Directory.systemTemp.createTempSync('s').path);
      final r = c.receiver;
      expect(r.cut, isFalse);
      await r.resume(); // nothing cut: nothing happens
      expect(r.busy, isFalse);
      r.cut = true;
      await r.resume(); // no computer connected: kept for later
      expect(r.cut, isTrue);
    });

    test('background time is asked while either a fetch or a copy wants it, and given up when neither does', () async {
      final c = Collection(support: Directory.systemTemp.createTempSync('s').path);
      List<bool> holds() => [
        for (final m in calls)
          if (m.method == 'holdInBackground') (m.arguments as Map)['on'] as bool,
      ];
      await c.holdBackground('stream', true);
      await c.holdBackground('receive', true);
      await c.holdBackground('stream', false);
      expect(holds(), [true], reason: 'the copy still wants it');
      await c.holdBackground('receive', false);
      expect(holds(), [true, false]);
    });
  });

  test("Deck songs a phone-only queue can't play: counted", () {
    final c = Collection()..library = Library('', []);
    expect(c.notOnDeck(['/m/a.flac']), 0, reason: 'not on the Deck: nothing left out');
  });
}
