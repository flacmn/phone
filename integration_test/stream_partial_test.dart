// ignore_for_file: avoid_print
// Playing a FLAC from flacmn deck while it arrives (flacmn-pi docs/phone-streaming.md), on the real native engine:
//   flutter test integration_test/stream_partial_test.dart -d <device> \
//     --dart-define=FLACMN_PI=<host:8780> --dart-define=FLACMN_PI_CODE=<code from journalctl -u piplayer-phone>
// Pairs as "Integration test", plays the biggest FLAC on offer (or FLACMN_PI_SONG), and times the start. Then, from that
// song once it's here, starves the engine on purpose: it waits where it is and carries on as more is written.
import 'dart:io';

import 'package:flacmn/app/collection.dart';
import 'package:flacmn/sync/receive.dart';
import 'package:flacmn/sync/stream.dart';
import 'package:flacmn_audio/flacmn_audio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;

import 'engine_test.dart' show waitFor;

const where = String.fromEnvironment('FLACMN_PI'), code = String.fromEnvironment('FLACMN_PI_CODE');
const pick = String.fromEnvironment('FLACMN_PI_SONG'); // part of a song's file name, in place of the biggest FLAC

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'a FLAC from flacmn deck starts before it is whole, and waits in place when it runs dry',
    skip: code.isEmpty,
    (tester) async {
      final tmp = Directory.systemTemp.createTempSync('partial');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final support = p.join(tmp.path, 'Support'), k = parseAddress(where)!;
      final client = SyncClient(k);
      addTearDown(client.close);
      Pairings(p.join(support, 'pairings.json')).save(k.id, await client.pair(code, 'Integration test'));
      final offered = await client.albums();
      final c = Collection(support: support);
      await c.start();
      c.streamer!.remember(k, offered);
      await c.rescan();

      // the biggest FLAC on offer (or the one asked for), and its album from there
      final (big, f) = [
        for (final a in offered)
          for (final f in a.files)
            if (f.path.endsWith('.flac') && f.path.contains(pick)) (a, f),
      ].reduce((x, y) => x.$2.size >= y.$2.size ? x : y);
      final a = c.library.albums.firstWhere((x) => x.title == big.title && x.player.isNotEmpty);
      final paths = [for (final t in a.tracks) t.path], i = paths.indexWhere((x) => x.endsWith('/${f.path}'));
      final song = c.streamer!.file(paths[i]), size = f.size;
      print('FLACMN: playing "${a.tracks[i].title}" from "${a.title}", ${(size / 1e6).toStringAsFixed(1)} MB');

      final clock = Stopwatch()..start(), arriving = c.streamer!.onArriving;
      c.streamer!.onArriving = (x) {
        print('FLACMN: start here after ${clock.elapsedMilliseconds} ms');
        arriving?.call(x);
      };
      await c.play(paths, i);
      await waitFor(tester, () => c.engine.playing && c.engine.position > 0.1, 'playback to start');
      final started = clock.elapsedMilliseconds, part = partOf(File(song));
      final had = part.existsSync() ? part.lengthSync() : size;
      print(
        'FLACMN: sound after $started ms, with ${(had / 1e6).toStringAsFixed(1)} MB of '
        '${(size / 1e6).toStringAsFixed(1)} MB here',
      );
      expect(c.engine.duration, closeTo(a.tracks[i].dur, 1), reason: 'the whole length, from the FLAC header');
      await c.streamer!.fetch(paths[i]);
      print('FLACMN: whole after ${clock.elapsedMilliseconds} ms');
      expect(File(song).lengthSync(), size);
      final at = c.engine.position;
      await waitFor(tester, () => c.engine.position > at + 1, 'playing on past the switch to the whole file');
      expect(c.engine.error, isNull);
      expect(c.engine.index, i);

      // Starved on purpose: the same song arriving again, written by hand, 1 MB of audio and then nothing for a while.
      // The engine alone: the library's own fetching ahead would give it the album's queue again.
      c.streamer!
        ..onArriving = null
        ..only([]);
      c.dispose();
      final audio = c.audio;
      var e = const EngineState();
      final sub = audio.states.listen((s) => e = s);
      addTearDown(sub.cancel);
      final bytes = File(song).readAsBytesSync(), start = flacAudioStart(File(song))!;
      final dest = p.join(tmp.path, 'again', p.basename(song)), slow = partOf(File(dest));
      slow.parent.createSync(recursive: true);
      slow.writeAsBytesSync(bytes.sublist(0, start + 1024 * 1024));
      await audio.setQueue([QueueItem(path: dest, title: 'again', partial: slow.path)]);
      await waitFor(tester, () => e.playing && e.position > 0.1, 'the arriving song to start');
      await waitFor(tester, () => e.buffering, 'it to wait for more', timeout: const Duration(seconds: 30));
      final held = e.position;
      print('FLACMN: ran dry at ${held.toStringAsFixed(2)} s, as it should');
      await tester.pump(const Duration(seconds: 2));
      expect(e.position, closeTo(held, 0.3), reason: 'waiting in place, not running on in silence');
      for (var at = start + 1024 * 1024; at < bytes.length; at += 4 << 20) {
        slow.writeAsBytesSync(bytes.sublist(at, (at + (4 << 20)).clamp(0, bytes.length)), mode: FileMode.append);
        await tester.pump(const Duration(milliseconds: 20));
      }
      await waitFor(tester, () => !e.buffering && e.position > held + 1, 'it to carry on');
      print('FLACMN: carried on from ${held.toStringAsFixed(2)} s');
      slow.renameSync(dest); // whole: the part's name goes, the song's comes
      await audio.seek(e.duration - 3);
      await waitFor(tester, () => !e.playing, 'the song to end', timeout: const Duration(seconds: 15));
      expect(e.error, isNull);
      print('FLACMN: played to its end');
    },
  );
}
