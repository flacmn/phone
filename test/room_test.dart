// Room tuning's client (lib/sync/room.dart). The second test runs against the real room service in flacmn-pi, with a
// simulated room, and is skipped unless FLACMN_ROOM is set: run
//   python -m piplayer.room.service --simulated --host 127.0.0.1 --port 18791 --no-bonjour
// and then
//   FLACMN_ROOM=127.0.0.1:18791 FLACMN_ROOM_CODE=<the code it prints> flutter test test/room_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flacmn/sync/receive.dart';
import 'package:flacmn/sync/room.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a WAV file the room service reads: mono, 16-bit, the rate given', () {
    final pcm = Uint8List.fromList([1, 0, 255, 127, 0, 128]);
    final w = wavFile(pcm, 48000);
    final b = ByteData.sublistView(w);
    expect(ascii.decode(w.sublist(0, 4)), 'RIFF');
    expect(ascii.decode(w.sublist(8, 16)), 'WAVEfmt ');
    expect(b.getUint16(22, Endian.little), 1);
    expect(b.getUint32(24, Endian.little), 48000);
    expect(b.getUint16(34, Endian.little), 16);
    expect(b.getUint32(40, Endian.little), 6);
    expect(w.sublist(44), pcm);
    expect(wavFile(Uint8List.fromList([1, 2, 3]), 48000).length, 44 + 2); // half a sample is dropped
  });

  test('the result: curves, cuts, flatness and the report\'s sentences', () {
    final r = RoomResult.fromJson({
      'freqs': [20, 40.5],
      'before': [1, 9.5],
      'after': [1, 2],
      'complete': true,
      'filters': [
        {'freq': 42.1, 'gain': -7.5, 'q': 4.2},
      ],
      'flatness': [
        {'before': 4.0, 'after': 2.0},
      ],
      'report': {
        'character': {'text': 'Sound fades in 0.46 s in the mid-range: a balanced room.'},
        'tips': [
          {'kind': 'boom', 'text': 'The biggest boom is at 42 Hz.'},
        ],
      },
    });
    expect(r.cuts.single, (freq: 42.1, gain: -7.5, q: 4.2));
    expect(r.before, [1.0, 9.5]);
    expect(r.flatness.single.after, 2.0);
    expect(r.sentences, ['Sound fades in 0.46 s in the mid-range: a balanced room.', 'The biggest boom is at 42 Hz.']);
  });

  test('the measured seat and the low limit come with the result when the deck sends them', () {
    final r = RoomResult.fromJson({
      'freqs': [20, 40.5],
      'before': [1, 9.5],
      'after': [1, 2],
      'filters': [],
      'low_hz': 42.5,
      'measured_after': {
        'before': [0, 8],
        'after': [0, 1.5],
        'flatness': {'before': 4.1, 'after': 1.9},
      },
    });
    expect(r.lowHz, 42.5);
    expect(r.seatAfter, [0.0, 1.5]);
    expect(r.seatFlatness, (before: 4.1, after: 1.9));
    final old = RoomResult.fromJson({
      'freqs': [20],
      'before': [1],
      'after': [0],
    });
    expect(old.lowHz, isNull);
    expect(old.seatAfter, isNull);
  });

  test('the correction the deck keeps: with its result, with its cuts only, or none', () {
    final k = RoomCurrent.fromJson({
      'saved': true,
      'on': true,
      'measured': 1795620828.6,
      'filters': [
        {'freq': 93.29, 'gain': -7.49, 'q': 10.0},
      ],
      'result': {
        'freqs': [20],
        'before': [1],
        'after': [0],
        'filters': [
          {'freq': 93.29, 'gain': -7.49, 'q': 10.0},
        ],
      },
    });
    expect(k.saved && k.on, isTrue);
    expect(k.measured!.toUtc().year, 2026);
    expect(k.result!.cuts.single.freq, 93.29);
    final old = RoomCurrent.fromJson({
      'saved': true,
      'on': false,
      'measured': null,
      'filters': [
        {'freq': 135.91, 'gain': -12, 'q': 3.131},
      ],
      'result': null,
    });
    expect(old.result, isNull);
    expect(old.cuts.single.gain, -12.0);
    expect(RoomCurrent.fromJson({'saved': false, 'on': false, 'filters': [], 'result': null}).saved, isFalse);
  });

  final where = Platform.environment['FLACMN_ROOM'], code = Platform.environment['FLACMN_ROOM_CODE'];
  test(
    'a whole session against flacmn deck\'s room service, in a simulated room',
    () async {
      final k = parseAddress(where!)!;
      final http = HttpClient();
      final req = await http.post(k.host, k.port, '/room/pair');
      final body = utf8.encode(jsonEncode({'code': code, 'device': 'Test phone'}));
      req.headers.contentType = ContentType.json;
      req.contentLength = body.length;
      req.add(body);
      final token = (jsonDecode(await utf8.decodeStream(await req.close())) as Map)['token'] as String;
      http.close();

      final room = RoomClient(k, port: k.port, token: token);
      addTearDown(room.close);
      final s = await room.start(positions: 5, model: 'Test phone', source: 'unprocessed');
      expect(s.simulated, isTrue);
      expect(s.rate, 48000);
      expect(await room.quiet(await room.simulated('quiet')), lessThan(0));
      expect(s.repeat, isTrue); // the first spot twice, by default
      await room.playLevel();
      final level = await room.levelRecording(await room.simulated('sweep'));
      expect(level.verdict, 'good');
      final seen = <int>[];
      for (var i = 0; i < s.positions + 1; i++) {
        final played = await room.play();
        expect(played.repeat, i == 1);
        seen.add(played.position);
        final got = await room.sweep(await room.simulated('sweep'));
        expect(got.snr, greaterThan(40));
      }
      expect(seen, [1, 1, 2, 3, 4, 5]);
      await expectLater(room.play(), throwsA(isA<RoomException>().having((e) => e.status, 'status', 409)));
      final r = await room.result();
      expect(r.complete, isTrue);
      expect(r.cuts, isNotEmpty);
      expect(r.cuts.every((c) => c.gain < 0 && c.freq <= 300), isTrue);
      expect(r.flatness.every((f) => f.after < f.before), isTrue);
      expect(r.sentences, isNotEmpty);
      expect(r.lowHz, 30);
      expect(r.seatAfter, isNull);
      await room.playAfter();
      await room.afterRecording(await room.simulated('sweep'));
      final measured = await room.result();
      expect(measured.seatAfter!.length, measured.freqs.length);
      expect(measured.seatFlatness!.after, lessThan(measured.seatFlatness!.before));
      final on = await room.apply();
      expect(on.message, isNotEmpty);
      await room.abStart();
      await room.abPlay('A');
      await room.abPlay('B');
      final picked = await room.abPick('A');
      expect(picked.kept, picked.corrected == 'A');
      expect((await room.current()).on, picked.kept);
      expect(await room.off(), isNotEmpty);
      final kept = await room.current();
      expect(kept.saved, isTrue);
      expect(kept.on, isFalse);
      expect(kept.result!.cuts, r.cuts);
      expect(await room.on(), isNotEmpty);
      expect((await room.current()).on, isTrue);
      expect(await room.remove(), contains('removed'));
      expect((await room.current()).saved, isFalse);
      // a token it doesn't know is refused
      final stranger = RoomClient(k, port: k.port, token: 'nope');
      addTearDown(stranger.close);
      await expectLater(stranger.result(), throwsA(isA<RoomException>().having((e) => e.status, 'status', 401)));
    },
    skip: where == null || code == null ? 'set FLACMN_ROOM and FLACMN_ROOM_CODE' : false,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
