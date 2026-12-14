// Tune your room on the phone (lib/app/screens/room.dart): the flacmn deck page offers it for a paired deck, and the
// screen explains itself, then says so plainly when the deck isn't paired.
import 'dart:io';

import 'package:flacmn/app/collection.dart';
import 'package:flacmn/app/screens.dart';
import 'package:flacmn/app/theme.dart';
import 'package:flacmn/sync/receive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tmp;
  final calls = <String>[];
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('room');
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flacmn_audio'),
      (call) async {
        calls.add(call.method);
        return call.method == 'folders' ? <String>[] : null;
      },
    );
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  testWidgets('it explains itself, and asks for pairing when the deck isn\'t paired', (tester) async {
    final c = Collection(support: p.join(tmp.path, 'Support'));
    const deck = Computer(id: 'pi', name: 'flacmn deck on flacmn', host: '127.0.0.1', port: 9);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: RoomScreen(c: c, deck: deck),
      ),
    );
    await tester.pump();
    expect(find.text('Tune your room'), findsOneWidget);
    expect(find.textContaining('Cuts bass peaks below 300 Hz only'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.text('Start'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
    expect(find.text('Pair with flacmn first.'), findsOneWidget);
    expect(find.text('Start'), findsOneWidget); // back at the start, to try again
    expect(calls, isNot(contains('startRecording'))); // nothing recorded without a deck
  });
}
