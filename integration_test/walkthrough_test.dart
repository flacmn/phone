// ignore_for_file: avoid_print
// A tour of the screens on a simulator, with a screenshot at each step, for reviewing the design:
//   tools/test_music.sh <simulator id>, then run tools/walkthrough.sh <simulator id> <out folder> and, alongside it,
//   flutter test integration_test/walkthrough_test.dart -d <simulator id>
// The test asks for each screenshot by writing a file into the app's temporary folder (Library/Caches on iOS); the
// script takes it with simctl. The test uninstalls the app when it ends, so copy the test music in before each run.

import 'dart:io';

import 'package:flacmn/app/collection.dart';
import 'package:flacmn/app/screens.dart' show NowBar;
import 'package:flacmn/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('walk through the screens', (tester) async {
    final tmp = (await getTemporaryDirectory()).path;
    Future<void> settle([int ms = 800]) async {
      for (var t = 0; t < ms; t += 50) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> shot(String name) async {
      await settle();
      final req = File(p.join(tmp, 'shot-request'))..writeAsStringSync(name);
      final end = DateTime.now().add(const Duration(seconds: 15));
      while (req.existsSync() && DateTime.now().isBefore(end)) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      print('FLACMN shot $name');
    }

    final c = Collection();
    await tester.pumpWidget(FlacmnApp(c: c));
    await c.start();
    await settle();
    await shot('01-home');

    await tester.tap(find.text('Artists'));
    await shot('02-artists');
    await tester.pageBack();
    await settle();

    await tester.tap(find.text('Albums'));
    await settle();
    final w = tester.getSize(find.byType(MaterialApp)).width;
    final gesture = await tester.startGesture(tester.getCenter(find.text('Test Signals')));
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(Offset(w * 0.045, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await shot('03-swipe-add-to-queue');
    await gesture.up();
    await settle();
    final far = await tester.startGesture(tester.getCenter(find.text('Hi-res Test')));
    for (var i = 0; i < 10; i++) {
      await far.moveBy(Offset(w * 0.075, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await shot('04-swipe-play-next');
    await far.up();
    await shot('05-albums-with-bar');
    await tester.pageBack();
    await settle(1500);
    await shot('05b-home-playing');                              // Recently added, with the playing bar

    await tester.tap(find.byType(NowBar));                     // the now-playing bar at the bottom
    await settle(1500);
    await shot('06-now-playing-cover');
    await tester.tap(find.byTooltip(RegExp('^More')).first);              // the … in the top right
    await shot('07b-now-playing-menu');
    await tester.tapAt(const Offset(20, 120));                   // close it
    await settle();
    await tester.tap(find.byTooltip(RegExp('^Queue')));
    await shot('08-up-next');
    await c.audio.pause();
    await tester.pageBack();
    await settle();
    await tester.pageBack();
    await settle();
    await shot('08b-home-paused');                               // recently added, nothing playing

    await tester.tap(find.text('Settings'));
    await shot('09-music-folder');
    await tester.tap(find.text('Receive from computer'));
    await shot('10-receive');
  });
}
