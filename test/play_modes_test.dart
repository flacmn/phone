// Shuffle, repeat, the sleep timer and Recently played (owner, 2026-12-04), with the plugin's channel mocked as in
// queue_test.dart.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flacmn/app/collection.dart';
import 'package:flacmn/app/screens.dart';
import 'package:flacmn/app/theme.dart';
import 'package:flacmn/library/library.dart';
import 'package:flacmn/library/playlists.dart';
import 'package:flacmn_audio/flacmn_audio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'library_test.dart' show flacBytes, write;
import 'queue_test.dart' show album;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final calls = <MethodCall>[];
  List<String>? folders;
  final states = StreamController<Object?>.broadcast();
  setUpAll(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('flacmn_audio/state'),
      MockStreamHandler.inline(onListen: (_, sink) => states.stream.listen(sink.success))));
  setUp(() {
    calls.clear();
    folders = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('flacmn_audio'), (call) async {
      calls.add(call);
      return call.method == 'folders' ? folders : null;
    });
  });

  String name(String path) => p.basenameWithoutExtension(path);
  MethodCall lastOf(String method) => calls.lastWhere((m) => m.method == method);
  Map<Object?, Object?> args(String method) => lastOf(method).arguments as Map<Object?, Object?>;
  List<String> ten() => [for (var i = 1; i <= 10; i++) 's$i'];

  Future<void> report(Map<String, Object?> s) async {
    states.add({'playing': true, 'position': 1.0, 'duration': 60.0, ...s});
    await Future<void>.delayed(Duration.zero);
  }

  /// A Collection listening to the engine's reports, its files in a folder of its own.
  Future<Collection> started(List<Album> albums, {DateTime Function()? now}) async {
    final tmp = Directory.systemTemp.createTempSync('modes');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final c = Collection(support: tmp.path, random: math.Random(7), now: now);
    await c.start();
    c.library = Library('', albums);
    addTearDown(c.dispose);
    return c;
  }

  test('shuffle: the songs after the one playing in a random order, Play Next\'s staying next; off puts the order back',
      () async {
    final c = Collection(random: math.Random(1))..library = Library('', [album('X', ten()), album('Y', ['y1'])]);
    await c.playAlbum(0, 2);                                      // s3 playing
    await c.playNext(['/m/Y/y1.flac']);
    await c.setShuffle(true);
    expect(c.queue.take(4).map(name), ['s1', 's2', 's3', 'y1']);   // what's played and Play Next's stay
    final after = c.queue.skip(4).map(name).toList();
    expect(after.toSet(), {'s4', 's5', 's6', 's7', 's8', 's9', 's10'});
    expect(after, isNot(['s4', 's5', 's6', 's7', 's8', 's9', 's10']));
    expect(lastOf('updateQueue').arguments, containsPair('index', 2));   // told in place: s3 plays on
    expect(args('setModes'), containsPair('shuffle', true));
    await c.addToQueue(['/m/Y/y1.flac']);                         // added while shuffled: at the end in both orders
    await c.setShuffle(false);
    expect(c.queue.map(name), ['s1', 's2', 's3', 'y1', 's4', 's5', 's6', 's7', 's8', 's9', 's10', 'y1']);
    expect(c.engine.index, 2);                                    // still s3, and what followed it follows again
    expect(c.nowPath, '/m/X/s3.flac');
  });

  test('shuffle off goes back to the song playing\'s place in the order it had', () async {
    final c = Collection(random: math.Random(3))..library = Library('', [album('X', ten())]);
    await c.playAlbum(0, 0);
    await c.setShuffle(true);
    c.engine = EngineState(playing: true, index: 3);              // three songs on in the shuffled order
    final now = c.nowPath!;
    await c.setShuffle(false);
    expect(c.queue.map(name), ten());
    expect(c.nowPath, now);
    expect(c.engine.index, ten().indexOf(name(now)));
  });

  test('with shuffle on, Play on an album starts anywhere; a song tapped plays first', () async {
    final c = Collection(random: math.Random(5))..library = Library('', [album('X', ten())]);
    await c.setShuffle(true);
    await c.play([for (final s in ten()) '/m/X/$s.flac'], 4);
    expect(name(c.nowPath!), 's5');
    expect(c.queue.map(name).toSet(), ten().toSet());
    await c.playAlbum(0);                                         // Play: shuffled from the top
    expect(c.engine.index, 0);
    expect(c.queue.map(name).toSet(), ten().toSet());
    expect(c.queue.map(name), isNot(ten()));
    await c.setShuffle(false);
    expect(c.queue.map(name), ten());                             // the album's own order to go back to
  });

  test('shuffle and repeat are kept in queue.json and come back after a restart', () async {
    final tmp = Directory.systemTemp.createTempSync('modes');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final docs = Directory(p.join(tmp.path, 'docs'))..createSync();
    for (final s in ['a', 'b', 'c', 'd']) {
      write(p.join(docs.path, 'X', '$s.flac'), flacBytes(tags: {'ALBUM': 'X', 'ARTIST': 'A', 'TITLE': s, 'TRACKNUMBER': '${s.codeUnitAt(0) - 96}'}));
    }
    folders = [docs.path];
    final c = Collection(support: tmp.path, random: math.Random(2));
    await c.start();
    await c.playAlbum(0);
    await c.setShuffle(true);
    await c.setRepeat(Repeat.all);
    final shuffled = List.of(c.queue);
    final j = jsonDecode(File(p.join(tmp.path, 'queue.json')).readAsStringSync()) as Map<String, Object?>;
    expect(j['order'], ['docs:X/a.flac', 'docs:X/b.flac', 'docs:X/c.flac', 'docs:X/d.flac']);
    expect(j['repeat'], 1);
    c.dispose();

    calls.clear();
    final again = Collection(support: tmp.path);
    await again.start();
    addTearDown(again.dispose);
    expect(again.queue, shuffled);
    expect((again.shuffle, again.repeat), (true, Repeat.all));
    expect(args('setQueue'), containsPair('repeat', Repeat.all.index));
    expect(args('setModes'), containsPair('shuffle', true));
    await again.setShuffle(false);                                // the order from before the restart
    expect(again.queue.map(name), ['a', 'b', 'c', 'd']);
  });

  test('a queue.json from before has no shuffle or repeat', () {
    final tmp = Directory.systemTemp.createTempSync('modes');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final f = p.join(tmp.path, 'queue.json');
    File(f).writeAsStringSync('{"version":1,"index":0,"position":3.5,"tracks":["/m/X/a.flac"]}');
    final q = loadQueue(f, docs: '/d')!;
    expect((q.order, q.repeat, q.position), (null, 0, 3.5));
  });

  test('repeat: the engine is told, Next goes round to the first with repeat all, the lock screen can ask', () async {
    final c = await started([album('X', ['x1', 'x2', 'x3'])]);
    await c.playAlbum(0);
    expect(args('setQueue'), containsPair('repeat', Repeat.off.index));
    c.cycleRepeat();
    await Future<void>.delayed(Duration.zero);
    expect(c.repeat, Repeat.all);
    expect(args('setModes'), containsPair('repeat', Repeat.all.index));
    await report({'index': 2});                                   // the last song
    expect(c.hasNext, isTrue);                                    // Next isn't greyed with repeat all
    calls.clear();
    await c.next();
    expect(lastOf('skipTo').arguments, {'index': 0});
    await report({'index': 0, 'position': 0.2});                  // the engine went round by itself, gaplessly
    expect(c.engine.index, 0);
    c.cycleRepeat();
    await Future<void>.delayed(Duration.zero);
    expect((c.repeat, args('setModes')['repeat']), (Repeat.one, Repeat.one.index));
    await c.playNext(['/m/X/x3.flac']);
    expect(args('updateQueue'), containsPair('repeat', Repeat.one.index));   // every queue edit carries it
    await report({'index': 0, 'askRepeat': 0, 'askShuffle': true});         // the lock screen's buttons
    await Future<void>.delayed(Duration.zero);
    expect((c.repeat, c.shuffle), (Repeat.off, true));
    await report({'index': 3});                                   // the last of x1, x3, x2, x3
    expect(c.hasNext, isFalse);
  });

  test('repeat one counts each time round as a play', () async {
    final c = await started([album('X', ['x1', 'x2'])]);
    await c.playAlbum(0);
    await c.setRepeat(Repeat.one);
    for (var round = 0; round < 3; round++) {
      await report({'index': 0, 'position': 0.1});
      await report({'index': 0, 'position': 31.0});
    }
    expect(c.history.length, 3);
    expect(c.recentSongs().map((x) => name(x.path)), ['x1']);      // once in Recently played
  });

  test('sleep timer: the engine keeps the time; the time left runs on the clock; the engine\'s pause clears it',
      () async {
    var clock = DateTime(2026, 12, 4, 23);
    final c = await started([album('X', ['x1', 'x2', 'x3']), album('Y', ['y1'])], now: () => clock);
    await c.playAlbum(0);
    await c.setSleep(SleepAt.time, minutes: 15);
    expect(args('sleep'), {'seconds': 900.0, 'fade': 5.0});
    expect(c.sleepWords, 'Sleep 15:00');
    clock = clock.add(const Duration(minutes: 14, seconds: 1));
    expect(c.sleepWords, 'Sleep 0:59');
    clock = clock.add(const Duration(seconds: 59));
    expect(c.sleepWords, isNull);                                 // run out: gone even before the engine says so
    await report({'playing': false, 'index': 0, 'slept': true});
    expect(c.sleepTimer, isNull);
    expect(c.engine.playing, isFalse);

    await c.setSleep(SleepAt.song);
    expect(args('sleep'), {'stopAfter': 0, 'fade': 5.0});         // the end of x1
    expect(c.sleepWords, 'Sleep at end of song');
    await c.setSleep(SleepAt.album);
    expect(args('sleep'), {'stopAfter': 2, 'fade': 5.0});         // x3: the album's last song in the queue
    await c.addToQueue(['/m/Y/y1.flac']);
    expect(args('sleep'), {'stopAfter': 2, 'fade': 5.0});
    await c.playNext(['/m/X/x1.flac']);                           // one more of the album next: its end moves
    expect(args('sleep'), {'stopAfter': 3, 'fade': 5.0});
    await c.setSleep(null);
    expect(args('sleep'), {'fade': 5.0});                         // off
    expect(c.sleepWords, isNull);
  });

  test('sleep at the end of the song follows a skip to another', () async {
    final c = await started([album('X', ['x1', 'x2', 'x3'])]);
    await c.playAlbum(0);
    await c.setSleep(SleepAt.song);
    await report({'index': 1});
    await Future<void>.delayed(Duration.zero);
    expect(args('sleep'), {'stopAfter': 1, 'fade': 5.0});
  });

  test('sleep at the end of the album follows a new album played', () async {
    final c = await started([album('X', ['x1', 'x2', 'x3']), album('Y', ['y1', 'y2'])]);
    await c.playAlbum(0);
    await c.setSleep(SleepAt.album);
    expect(args('sleep'), {'stopAfter': 2, 'fade': 5.0});
    await c.playAlbum(1);                                         // the engine's index stays 0: told all the same
    expect(args('sleep'), {'stopAfter': 1, 'fade': 5.0});
  });

  test('Recently played: albums and songs, newest first, each once', () {
    final c = Collection()..library = Library('', [album('X', ['x1', 'x2']), album('Y', ['y1']), album('Z', ['z1'])]);
    final t = DateTime(2026, 12, 1);
    c.history = [
      for (final (i, s) in ['X/x1', 'Y/y1', 'X/x2', 'gone/g', 'Z/z1', 'X/x1'].indexed)
        (path: '/m/$s.flac', at: t.add(Duration(hours: i))),
    ];
    expect(c.recentAlbums().map((x) => x.album.title), ['X', 'Z', 'Y']);
    expect(c.recentSongs().map((x) => name(x.path)), ['x1', 'z1', 'x2', 'y1']);   // a song gone is left out
    expect(c.recentAlbums().first.at, t.add(const Duration(hours: 5)));
    expect(Collection().recentAlbums(), isEmpty);
  });

  testWidgets('Recently played opens from Playlists; the Queue has shuffle, repeat and the sleep timer',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final semantics = tester.ensureSemantics();
    final c = Collection(random: math.Random(1))
      ..library = Library('', [album('X', ['x1', 'x2']), album('Y', ['y1'])]);
    c.history = [(path: '/m/Y/y1.flac', at: DateTime(2026, 12, 3)), (path: '/m/X/x2.flac', at: DateTime(2026, 12, 4))];
    await tester.pumpWidget(MaterialApp(theme: theme(), home: Playlists(c: c)));
    await tester.tap(find.text('Recently played'));
    await tester.pumpAndSettle();
    expect(find.text('ALBUMS'), findsOneWidget);
    expect(find.text('SONGS'), findsOneWidget);
    expect(tester.getTopLeft(find.text('x2')).dy, lessThan(tester.getTopLeft(find.text('y1').last).dy));

    await tester.runAsync(() => c.playAlbum(0, 0));
    await tester.pumpWidget(MaterialApp(key: UniqueKey(), theme: theme(), home: NowPlaying(c: c)));
    await tester.pump();
    expect(find.byKey(const ValueKey('shuffle')), findsNothing);   // in the Queue, not on Now playing (owner, 2026-12-04)
    expect(find.byKey(const ValueKey('sleep')), findsNothing);
    await tester.tap(find.byTooltip('More for x1'));
    await tester.pumpAndSettle();
    expect(find.text('Sleep timer'), findsNothing);                // nor in its "…"
    await tester.pumpWidget(MaterialApp(key: UniqueKey(), theme: theme(), home: UpNext(c: c)));
    await tester.pump();
    expect(find.bySemanticsLabel('Shuffle, off'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('shuffle')));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(c.shuffle, isTrue);
    expect(find.bySemanticsLabel('Shuffle, on'), findsOneWidget);
    for (final want in ['Repeat, all', 'Repeat, song', 'Repeat, off']) {
      await tester.tap(find.byKey(const ValueKey('repeat')));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      expect(find.bySemanticsLabel(want), findsOneWidget);
    }
    expect(find.bySemanticsLabel('Sleep timer, off'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sleep')));
    await tester.pumpAndSettle();
    expect(find.text('Fades out, then pauses'), findsOneWidget);
    await tester.tap(find.text('30 min'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(c.sleepTimer?.at, SleepAt.time);
    expect(find.byKey(const ValueKey('sleep-left')), findsOneWidget);   // the time left beside the moon
    expect(find.text('30:00'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sleep')));             // a tap: change it or turn it off
    await tester.pumpAndSettle();
    await tester.tap(find.text('Off'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(c.sleepTimer, isNull);
    expect(find.byKey(const ValueKey('sleep-left')), findsNothing);
    expect(find.bySemanticsLabel('Sleep timer, off'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());                         // the Queue's tick stops
    semantics.dispose();
  });
}
