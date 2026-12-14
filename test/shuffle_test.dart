// Shuffle outside the Queue (album, playlist, Albums › Songs), with the plugin's channel mocked as in
// play_modes_test.dart. The listener EQ is gone: nothing sends setEq.
import 'dart:io';
import 'dart:math' as math;

import 'package:flacmn/app/collection.dart';
import 'package:flacmn/app/icons.dart';
import 'package:flacmn/app/screens.dart';
import 'package:flacmn/app/theme.dart';
import 'package:flacmn/library/library.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'queue_test.dart' show album;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final calls = <MethodCall>[];
  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flacmn_audio'),
      (call) async {
        calls.add(call);
        return null;
      },
    );
  });

  test('there is no EQ: the library has no eq.dart and Settings no EQ row', () {
    expect(File('lib/library/eq.dart').existsSync(), isFalse);
    expect(File('lib/app/screens.dart').readAsStringSync(), isNot(contains('EqScreen')));
  });

  testWidgets('Shuffle beside Play on an album plays all its songs, shuffled', (tester) async {
    tester.view.physicalSize = const Size(390, 844) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final semantics = tester.ensureSemantics();
    final songs = [for (var i = 1; i <= 8; i++) 's$i'];
    final c = Collection(random: math.Random(3))..library = Library('', [album('X', songs)]);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: AlbumScreen(c: c, album: c.library.albums.first),
      ),
    );
    await tester.pump();
    await tester.scrollUntilVisible(find.text('Play'), 200);
    expect(find.text('Play'), findsOneWidget);
    expect(find.bySemanticsLabel('Shuffle X'), findsOneWidget);
    await tester.tap(
      find.ancestor(
        of: find.byWidgetPredicate((w) => w is SpcIcon && w.glyph == Glyph.shuffle),
        matching: find.byType(OutlinedButton),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump();
    expect(c.shuffle, isTrue);
    expect(c.queue.toSet(), {for (final s in songs) '/m/X/$s.flac'});
    expect(c.queue, isNot([for (final s in songs) '/m/X/$s.flac']));
    await tester.pumpWidget(const SizedBox());
    semantics.dispose();
  });
}
