// ignore_for_file: avoid_print
// Runs inside the app on a simulator or phone, against the real native engine:
//   flutter test integration_test -d <device>
// Needs the test albums in the app's Documents folder: tools/test_music.sh makes them and copies them in (its
// header has the order: install the app, copy the albums, then run this, which uninstalls the app at the end).

import 'package:flacmn/app/collection.dart';
import 'package:flacmn/library/gain.dart';
import 'package:flacmn/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

Future<void> waitFor(WidgetTester tester, bool Function() ok, String what,
    {Duration timeout = const Duration(seconds: 10)}) async {
  final end = DateTime.now().add(timeout);
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('timed out waiting for $what');
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('plays an album through to the next track, with the scope fed, then a hi-res album', (tester) async {
    final c = Collection();
    await tester.pumpWidget(FlacmnApp(c: c));
    await c.start();
    await tester.pumpAndSettle();
    final titles = [for (final a in c.library.albums) a.title];
    expect(titles, containsAll(['Test Signals', 'Hi-res Test']), reason: 'copy the test albums in first');

    var blocks = 0;
    final sub = c.audio.scope.listen((_) => blocks++);

    await tester.tap(find.text('Albums'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Test Signals'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Play'));
    await waitFor(tester, () => c.engine.playing && c.engine.position > 0.5, 'playback to start');
    expect(c.engine.index, 0);
    expect(c.engine.fileRate, 44100);
    // Now playing shows the track: waited for, as the title can come a frame or two after the sound (it failed as a
    // check straight after on the iPhone 15, iOS 26.4, 2026-12-04, and passed with the wait)
    await waitFor(tester, () => find.text('Fifth').evaluate().isNotEmpty, 'Now playing to show the track');
    print('FLACMN: now playing on screen');                    // for a screenshot from outside
    await tester.pump(const Duration(seconds: 3));
    expect(blocks, greaterThan(5), reason: 'the scope tap should be sending samples');

    final before = c.engine.position;
    await waitFor(tester, () => c.engine.position > before + 0.5, 'the position to move on');

    await c.seek(10.5);                                        // 1.5 s before the end of track 1
    await waitFor(tester, () => c.engine.index == 1, 'track 2 to start by itself');
    expect(c.engine.playing, isTrue);
    expect(c.engine.position, lessThan(3));
    expect(c.engine.error, isNull);

    // ReplayGain: track 2 runs into from track 1 at the album's −3 dB (both scaled as they're read); Off plays it at
    // the file's own level, 3 dB louder, as the scope (after the engine's gain) shows
    Future<double> peak() async {
      var top = 0.0;
      final s = c.audio.scope.listen((b) {
        for (final v in b.samples) {
          if (v.abs() > top) top = v.abs();
        }
      });
      await tester.pump(const Duration(milliseconds: 300));
      top = 0;                                                 // what was already on its way at the old gain
      await tester.pump(const Duration(seconds: 1));
      await s.cancel();
      return top;
    }
    expect(c.gainMode, GainMode.album);
    final atAlbum = await peak();
    await c.setGainMode(GainMode.off);
    await waitFor(tester, () => c.engine.playing, 'playing again at the file\'s level');
    final asItIs = await peak();
    print('FLACMN: Glide peaks ${atAlbum.toStringAsFixed(3)} at the album gain, ${asItIs.toStringAsFixed(3)} off');
    expect(atAlbum / asItIs, closeTo(0.708, 0.04));             // −3 dB
    await c.setGainMode(GainMode.album);

    final hi = c.library.albums.indexWhere((a) => a.title == 'Hi-res Test');
    await c.playAlbum(hi);
    await waitFor(tester, () => c.engine.fileRate == 96000 && c.engine.position > 0.5, 'the 24/96 file to play');
    print('FLACMN: output rate ${c.engine.outputRate} for a ${c.engine.fileRate} file');

    final glide = c.library.albums.firstWhere((a) => a.title == 'Test Signals').tracks[1].path;
    final at = c.engine.position;
    await c.playNext([glide]);                                 // changes the queue without stopping the song
    await tester.pump(const Duration(milliseconds: 500));
    expect(c.engine.index, 0);
    expect(c.engine.position, greaterThan(at));
    await c.seek(10.5);
    await waitFor(tester, () => c.engine.index == 1, 'the queued song to play next');
    expect(c.nowTrack?.title, 'Glide');

    await c.audio.pause();
    await waitFor(tester, () => !c.engine.playing, 'pause');
    await sub.cancel();
  });
}
