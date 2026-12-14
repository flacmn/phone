import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flacmn/app/collection.dart';
import 'package:flacmn/app/screens.dart';
import 'package:flacmn/app/scrubber.dart';
import 'package:flacmn/app/theme.dart';
import 'package:flacmn/app/watercolor.dart';
import 'package:flacmn/audio/scope.dart';
import 'package:flacmn/audio/waveform.dart';
import 'package:flacmn/library/library.dart';
import 'package:flacmn_audio/flacmn_audio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// A collection whose first read of a song's shape comes to nothing, as one streamed from flacmn deck does when its
/// fetch breaks off, and whose next one finds it.
class _Flaky extends Collection {
  _Flaky({super.support});
  int asked = 0;
  @override
  Future<Float32List?> waveform(String path) async => asked++ == 0 ? null : Float32List.fromList([0, 1, 0.5]);
}

Album album() => Album(
  dir: '/m/a',
  artist: 'Nina Simone',
  title: 'Pastel Blues',
  year: '1965',
  quality: 'lossless',
  fmt: 'FLAC 16/44.1',
  rate: '',
  colour: '#5C53A2',
  size: 1,
  trace: '#3D7A52',
  tracks: const [Track('/m/a/1.flac', 'One', 120)],
);

void main() {
  final calls = <MethodCall>[];
  List<String>? folders;
  setUp(() {
    calls.clear();
    folders = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flacmn_audio'),
      (call) async {
        calls.add(call);
        if (call.method == 'folders') return folders;
        return call.method == 'waveform' ? Float32List.fromList([0, 0.1, 0.4, 0.2]) : null;
      },
    );
  });

  test('the waveform is scaled to its loudest part and gathered into bars by their loudest slice', () {
    final s = waveShape(Float32List.fromList([0, 0.1, 0.4, 0.2, double.nan]));
    expect(s[2], 1);
    expect(s[0], 0);
    expect(s[1], closeTo(0.33, 0.01)); // (1/4)^0.8: quiet parts still show
    expect(s[4], 0);
    expect(waveShape(Float32List(3)), [0, 0, 0]); // silence
    expect(waveBars(Float32List.fromList([0.1, 0.9, 0.2, 0.3]), 2), [closeTo(0.9, 1e-6), closeTo(0.3, 1e-6)]);
    expect(waveBars(Float32List.fromList([0.5, 1]), 4), [0.5, 0.5, 1, 1]); // more bars than slices
    expect(waveBars(Float32List(0), 3), [0, 0, 0]);
  });

  test('a song is read once, then kept in memory and on disk', () async {
    final dir = Directory.systemTemp.createTempSync('flacmn-wave');
    addTearDown(() => dir.deleteSync(recursive: true));
    final song = File('${dir.path}/1.flac')..writeAsBytesSync([1, 2, 3]);
    final c = Collection(support: dir.path);
    final w = await c.waveform(song.path);
    expect(w![2], 1);
    await c.waveform(song.path);
    expect(calls.where((m) => m.method == 'waveform').length, 1);
    final again = await Collection(support: dir.path).waveform(song.path); // the next launch: from disk
    expect(again, w);
    expect(calls.where((m) => m.method == 'waveform').length, 1);
  });

  test('a kept shape that was read wrongly (NaN) is read again, not drawn flat for ever', () async {
    final dir = Directory.systemTemp.createTempSync('flacmn-wave');
    addTearDown(() => dir.deleteSync(recursive: true));
    final song = File('${dir.path}/1.flac')..writeAsBytesSync([1, 2, 3]);
    await Collection(support: dir.path).waveform(song.path);
    final kept = Directory('${dir.path}/waveforms').listSync().single as File;
    kept.writeAsBytesSync(Float32List.fromList([double.nan, double.nan, 0, 0]).buffer.asUint8List());
    final w = await Collection(support: dir.path).waveform(song.path);
    expect(w![2], 1);
    expect(calls.where((m) => m.method == 'waveform').length, 2);
  });

  test('the live trace starts where a tone rises through zero, fits its height and is flat in silence', () {
    const rate = 44100, n = rate * Sweep.windowMs ~/ 1000;
    Float32List tone(double amp, double phase) => Float32List.fromList([
      for (var i = 0; i < Sweep.frames(rate); i++) amp * math.sin(2 * math.pi * 220 * i / rate + phase),
    ]);
    final s = Sweep();
    final a = s.points(tone(0.5, 1), tone(0.5, 1), 300, 40, rate: rate);
    expect(a.first.dx, 0);
    expect(a.last.dx, 300);
    expect(a.first.dy, closeTo(20, 2)); // at the trigger: mid height, on its way up
    expect(a[1].dy, lessThan(a.first.dy));
    expect(a.map((p) => p.dy).reduce(math.min), closeTo(2, 1)); // 0.9 of the half-height
    final b = s.points(tone(0.5, 2.5), tone(0.5, 2.5), 300, 40, rate: rate);
    expect(b.first.dy, closeTo(a.first.dy, 1)); // another moment of the same tone: it stands still
    final quiet = Sweep().points(tone(0.001, 0), tone(0.001, 0), 300, 40, rate: rate);
    expect(quiet.every((p) => (p.dy - 20).abs() < 1.5), isTrue); // near silence isn't blown up
    expect(Sweep().points(Float32List(10), Float32List(10), 300, 40, rate: rate), isEmpty);
    expect(n, 1102);
  });

  group('Now playing', () {
    late Collection c;
    Future<void> open(WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final dir = Directory.systemTemp.createTempSync('flacmn-wave');
      addTearDown(() => dir.deleteSync(recursive: true));
      c = Collection(support: dir.path)..library = Library('', [album()]);
      await c.play(['/m/a/1.flac']);
      c.engine = const EngineState(playing: true, position: 30, duration: 120);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme(),
          home: NowPlaying(c: c),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
    }

    Future<void> settle(WidgetTester tester) async {
      await tester.pump(); // an animation's first frame starts its clock
      await tester.pump(const Duration(milliseconds: 500));
    }

    Rect strip(WidgetTester tester) =>
        tester.getRect(find.descendant(of: find.byType(Scrubber), matching: find.byType(CustomPaint)).first);
    Iterable<double> seeks() =>
        calls.where((m) => m.method == 'seek').map((m) => (m.arguments as Map)['position'] as double);

    testWidgets('the scrubber is in the ink of the album\'s wash, across the whole width', (tester) async {
      await open(tester);
      final paint = tester.widget<CustomPaint>(
        find.descendant(of: find.byType(Scrubber), matching: find.byType(CustomPaint)).first,
      );
      // Now playing is a wash of the album's colour, so the played part is in the wash's ink
      expect((paint.painter! as dynamic).colour, inkOn(const Color(0xFF3D7A52)));
      expect((paint.painter! as dynamic).shape, isNotNull);
      expect(strip(tester).width, 390 - 48);
      expect(find.text('0:30'), findsOneWidget);
      expect(find.text('−1:30'), findsOneWidget);
    });

    testWidgets('a drag along the waveform picks a place; it plays from where the drag is let go', (tester) async {
      await open(tester);
      final r = strip(tester);
      final g = await tester.startGesture(Offset(r.left + r.width * 0.6, r.center.dy)); // nowhere near the place
      await settle(tester);
      await g.moveBy(const Offset(30, 0));
      await g.moveTo(Offset(r.left + r.width * 3 / 4, r.center.dy));
      await tester.pump();
      expect(find.text('1:30'), findsOneWidget); // the place being picked
      expect(seeks(), isEmpty); // nothing plays from there until it's let go
      await g.up();
      await settle(tester);
      expect(seeks().single, closeTo(90, 0.5));
      expect(find.text('1:30'), findsOneWidget); // shown there until the engine catches up
    });

    testWidgets('the played part glides between the engine\'s reports while playing', (tester) async {
      await open(tester);
      double played() =>
          ((tester
                          .widget<CustomPaint>(
                            find.descendant(of: find.byType(Scrubber), matching: find.byType(CustomPaint)).first,
                          )
                          .painter!
                      as dynamic)
                  .played
              as double Function())();
      final a = played();
      expect(a, closeTo(0.25, 0.01)); // 0:30 of 2:00
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
      expect(played(), greaterThan(a + 0.1 / 120)); // on by the time since, not stuck at the report
      expect(played(), lessThan(a + 0.6 / 120)); // and never far past it
      c
        ..engine =
            const EngineState(playing: false, position: 30, duration: 120) // paused: it stays put
        ..notifyListeners();
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      expect(played(), closeTo(0.25, 1e-9));
    });

    testWidgets('a waveform not there at first is asked for again, and forms without leaving the page', (tester) async {
      tester.view.physicalSize = const Size(390, 844) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final dir = Directory.systemTemp.createTempSync('flacmn-wave');
      addTearDown(() => dir.deleteSync(recursive: true));
      final f = _Flaky(support: dir.path)..library = Library('', [album()]);
      await f.play(['/m/a/1.flac']);
      f.engine = const EngineState(playing: true, position: 30, duration: 120);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme(),
          home: NowPlaying(c: f),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      Object? shape() =>
          (tester
                      .widget<CustomPaint>(
                        find.descendant(of: find.byType(Scrubber), matching: find.byType(CustomPaint)).first,
                      )
                      .painter!
                  as dynamic)
              .shape;
      expect((f.asked, shape()), (1, null));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2100)));
      f.notifyListeners(); // the engine's next report
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(f.asked, 2);
      expect(shape(), isNotNull);
    });

    testWidgets('a tap never moves the song', (tester) async {
      await open(tester);
      final r = strip(tester);
      final g = await tester.startGesture(Offset(r.left + r.width * 0.9, r.center.dy));
      await settle(tester);
      await g.up();
      await settle(tester);
      await tester.tapAt(Offset(r.left + r.width / 2, r.center.dy));
      await settle(tester);
      expect(seeks(), isEmpty); // the song hasn't moved
      expect(find.text('0:30'), findsOneWidget);
    });
  });
}
