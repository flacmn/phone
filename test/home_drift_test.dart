// Home's covers drift slowly sideways on their own: from the start, held while touched, still with Reduce Motion.
import 'dart:io';

import 'package:flacmn/app/collection.dart';
import 'package:flacmn/app/screens.dart';
import 'package:flacmn/app/theme.dart';
import 'package:flacmn/library/library.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    homeShelfDrifts = true;
    addTearDown(() => homeShelfDrifts = false);
    final support = Directory.systemTemp.createTempSync('drift');
    addTearDown(() => support.deleteSync(recursive: true));
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('flacmn_audio'), (call) async => null);
    for (final ch in ['plugins.flutter.io/path_provider', 'flacmn_audio/computers']) {
      m.setMockMethodCallHandler(
        MethodChannel(ch),
        (call) async => call.method.startsWith('get') ? support.path : null,
      );
    }
  });

  Collection five() => Collection()
    ..library = Library('', [
      for (var i = 0; i < 5; i++)
        Album(
          dir: '/m/$i',
          artist: 'Band $i',
          title: 'Album $i',
          year: '2000',
          quality: 'lossless',
          fmt: '',
          rate: '',
          colour: '#808080',
          size: 1,
          added: i,
          tracks: [Track('/m/$i/1.flac', 'One', 60)],
        ),
    ]);

  Future<void> pump(WidgetTester tester, Collection c, {bool still = false}) async {
    tester.view.physicalSize = const Size(390, 844) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: MediaQuery(
          data: MediaQueryData(size: const Size(390, 844), disableAnimations: still),
          child: Home(c: c),
        ),
      ),
    );
    await tester.pump();
  }

  ScrollPosition shelf(WidgetTester tester) => tester
      .state<ScrollableState>(find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.right))
      .position;

  testWidgets('the covers drift sideways from the start, about 14 pt a second, round and round', (tester) async {
    await pump(tester, five());
    final start = shelf(tester).pixels;
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(shelf(tester).pixels - start, closeTo(28, 3), reason: '2 s at 14 pt/s');
    expect(shelf(tester).maxScrollExtent, double.infinity, reason: 'the covers again after the last');
  });

  testWidgets('a finger on them holds them; let go, they drift on', (tester) async {
    await pump(tester, five());
    final at = tester.getCenter(
      find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.right),
    );
    final g = await tester.startGesture(at);
    final held = shelf(tester).pixels;
    for (var i = 0; i < 3; i++) {
      // under the half second that opens a cover's sheet
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(shelf(tester).pixels, held, reason: 'still while touched');
    await g.moveBy(const Offset(0, 40)); // not a tap: the cover isn't opened
    await g.up();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(shelf(tester).pixels, greaterThan(held));
  });

  testWidgets('with Reduce Motion they stand still', (tester) async {
    await pump(tester, five(), still: true);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(shelf(tester).pixels, 0);
  });
}
