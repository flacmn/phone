// ReplayGain: the tags in each format, the gain chosen per song, the peak limit, and the queue telling the engine.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flacmn/app/collection.dart';
import 'package:flacmn/library/gain.dart';
import 'package:flacmn/library/library.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'library_test.dart' show flacBytes, write;

List<int> be32(int v) => (ByteData(4)..setUint32(0, v)).buffer.asUint8List();
List<int> le32(int v) => (ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List();
List<int> syncsafe(int v) => [(v >> 21) & 0x7F, (v >> 14) & 0x7F, (v >> 7) & 0x7F, v & 0x7F];

/// An MP3's ID3v2 tag ([version] 3 or 4) with TXXX frames, then a little audio-ish junk.
Uint8List mp3(Map<String, String> txxx, {int version = 4, bool utf16 = false}) {
  final frames = <int>[];
  txxx.forEach((k, v) {
    final body = utf16
        ? [
            1,
            0xFF,
            0xFE,
            ...k.codeUnits.expand((c) => [c & 0xFF, c >> 8]),
            0,
            0,
            0xFF,
            0xFE,
            ...v.codeUnits.expand((c) => [c & 0xFF, c >> 8]),
          ]
        : [3, ...utf8.encode(k), 0, ...utf8.encode(v)];
    frames.addAll([
      ...latin1.encode('TXXX'),
      ...(version == 4 ? syncsafe(body.length) : be32(body.length)),
      0,
      0,
      ...body,
    ]);
  });
  frames.addAll(List.filled(16, 0)); // padding
  return Uint8List.fromList([
    ...latin1.encode('ID3'),
    version,
    0,
    0,
    ...syncsafe(frames.length),
    ...frames,
    0xFF,
    0xFB,
    0x90,
    0x00,
  ]);
}

List<int> box(String type, List<int> body) => [...be32(body.length + 8), ...latin1.encode(type), ...body];

/// An M4A with iTunes `----` atoms in moov › udta › meta › ilst, after an mdat (as most encoders lay it out).
Uint8List m4a(Map<String, String> freeform) {
  final items = [
    for (final e in freeform.entries)
      ...box('----', [
        ...box('mean', [0, 0, 0, 0, ...utf8.encode('com.apple.iTunes')]),
        ...box('name', [0, 0, 0, 0, ...utf8.encode(e.key)]),
        ...box('data', [0, 0, 0, 1, 0, 0, 0, 0, ...utf8.encode(e.value)]),
      ]),
  ];
  return Uint8List.fromList([
    ...box('ftyp', [...latin1.encode('M4A '), 0, 0, 0, 0]),
    ...box('mdat', List.filled(64, 7)),
    ...box('moov', [
      ...box('mvhd', List.filled(100, 0)),
      ...box('udta', box('meta', [0, 0, 0, 0, ...box('hdlr', List.filled(25, 0)), ...box('ilst', items)])),
    ]),
  ]);
}

/// An Ogg Opus file's two header pages (OpusHead, OpusTags) with [comments].
Uint8List opus(Map<String, String> comments) {
  List<int> page(int seq, List<int> packet) {
    // the lacing values: 255 for each full segment, then the rest (0 if it divides evenly)
    final segs = <int>[];
    var n = packet.length;
    while (n >= 255) {
      segs.add(255);
      n -= 255;
    }
    segs.add(n);
    return [
      ...latin1.encode('OggS'),
      0,
      seq == 0 ? 2 : 0,
      ...List.filled(8, 0),
      ...le32(1234),
      ...le32(seq),
      ...le32(0),
      segs.length,
      ...segs,
      ...packet,
    ];
  }

  final vendor = utf8.encode('test');
  final tags = <int>[...latin1.encode('OpusTags'), ...le32(vendor.length), ...vendor, ...le32(comments.length)];
  comments.forEach((k, v) {
    final e = utf8.encode('$k=$v');
    tags.addAll([...le32(e.length), ...e]);
  });
  return Uint8List.fromList([
    ...page(0, [...latin1.encode('OpusHead'), 1, 2, 0x38, 0x01, ...le32(48000), 0, 0, 0]),
    ...page(1, tags),
  ]);
}

double db(double f) => 20 * math.log(f) / math.ln10;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('rg'));
  tearDown(() => tmp.deleteSync(recursive: true));

  group('tags', () {
    test('ReplayGain 2.0 tags, as desktop writes them', () {
      final l = Loudness.fromTags({
        'REPLAYGAIN_TRACK_GAIN': '-7.03 dB',
        'REPLAYGAIN_TRACK_PEAK': '0.988',
        'REPLAYGAIN_ALBUM_GAIN': '+1.50 dB',
        'REPLAYGAIN_ALBUM_PEAK': '0.5',
      })!;
      expect([l.trackGain, l.trackPeak, l.albumGain, l.albumPeak], [-7.03, 0.988, 1.5, 0.5]);
      expect(Loudness.fromTags({'TITLE': 'x'}), isNull);
      expect(Loudness.fromTags({'REPLAYGAIN_TRACK_GAIN': 'loud'}), isNull);
    });

    test('R128 (Opus) is Q7.8 dB to −23 LUFS: 5 dB added for ReplayGain\'s −18', () {
      final l = Loudness.fromTags({'R128_TRACK_GAIN': '-2560', 'R128_ALBUM_GAIN': '0'})!;
      expect(l.trackGain, -5); // −10 dB to −23 LUFS is −5 dB to −18
      expect(l.albumGain, 5);
      expect(l.trackPeak, isNull);
      // ReplayGain's own tag wins where both are there
      expect(Loudness.fromTags({'R128_TRACK_GAIN': '-2560', 'REPLAYGAIN_TRACK_GAIN': '-3 dB'})!.trackGain, -3);
    });

    test('FLAC: Vorbis comments, any case, through the library', () async {
      final dir = p.join(tmp.path, 'A', 'B');
      write(
        p.join(dir, '01.flac'),
        flacBytes(
          tags: {
            'replaygain_track_gain': '-6.00 dB',
            'replaygain_track_peak': '1.000000',
            'REPLAYGAIN_ALBUM_GAIN': '-4.5 dB',
            'REPLAYGAIN_ALBUM_PEAK': '0.9',
          },
        ),
      );
      write(p.join(dir, '02.flac'), flacBytes());
      final a = await readAlbum(tmp.path, dir, [p.join(dir, '01.flac'), p.join(dir, '02.flac')]);
      final l = a.tracks[0].loudness!;
      expect([l.trackGain, l.trackPeak, l.albumGain, l.albumPeak], [-6, 1, -4.5, 0.9]);
      expect(a.tracks[1].loudness, isNull); // no tags: played as it is
    });

    test('MP3: TXXX frames in ID3v2.3 and 2.4, UTF-8 and UTF-16, in the library too', () async {
      final f = p.join(tmp.path, 'x.mp3');
      write(f, mp3({'replaygain_track_gain': '-8.10 dB', 'REPLAYGAIN_TRACK_PEAK': '1.02', 'MusicBrainz': 'x'}));
      expect(readGainTags(f), {'REPLAYGAIN_TRACK_GAIN': '-8.10 dB', 'REPLAYGAIN_TRACK_PEAK': '1.02'});
      write(f, mp3({'REPLAYGAIN_ALBUM_GAIN': '-2.00 dB'}, version: 3, utf16: true));
      expect(readGainTags(f), {'REPLAYGAIN_ALBUM_GAIN': '-2.00 dB'});

      final dir = p.join(tmp.path, 'Artist', 'Album');
      write(p.join(dir, '01.mp3'), mp3({'REPLAYGAIN_TRACK_GAIN': '-8.10 dB'}));
      final a = await readAlbum(tmp.path, dir, [p.join(dir, '01.mp3')]);
      expect(a.tracks.single.loudness!.trackGain, -8.1);
    });

    test('M4A: iTunes freeform atoms', () {
      final f = p.join(tmp.path, 'x.m4a');
      write(
        f,
        m4a({
          'replaygain_track_gain': '-9.20 dB',
          'replaygain_album_gain': '-8.00 dB',
          'replaygain_album_peak': '0.977',
          'iTunNORM': 'x',
        }),
      );
      expect(readGainTags(f), {
        'REPLAYGAIN_TRACK_GAIN': '-9.20 dB',
        'REPLAYGAIN_ALBUM_GAIN': '-8.00 dB',
        'REPLAYGAIN_ALBUM_PEAK': '0.977',
      });
    });

    test('Opus: R128 in its comment header, a header over one page\'s segment', () {
      final f = p.join(tmp.path, 'x.opus');
      write(f, opus({'TITLE': 'x' * 600, 'R128_TRACK_GAIN': '-1792', 'R128_ALBUM_GAIN': '-1024'}));
      final l = Loudness.fromTags(readGainTags(f))!;
      expect(l.trackGain, closeTo(-2, 1e-9)); // −7 dB to −23 LUFS
      expect(l.albumGain, closeTo(1, 1e-9));
    });

    test('a file with none, or garbled, reads as none', () {
      final f = p.join(tmp.path, 'x.mp3');
      write(f, [0xFF, 0xFB, 0x90, 0x00]);
      expect(readGainTags(f), isEmpty);
      write(f, [...latin1.encode('ID3'), 4, 0, 0, 0x7F, 0x7F, 0x7F, 0x7F, 1, 2]);
      expect(readGainTags(f), isEmpty);
      expect(readGainTags(p.join(tmp.path, 'gone.m4a')), isEmpty);
    });

    test('kept in the library\'s cache', () {
      const t = Track('a/1.flac', 'One', 60, loudness: Loudness(trackGain: -6, albumGain: -5, albumPeak: 0.9));
      final back = Track.fromJson(t.toJson());
      expect(back.loudness!.toJson(), [-6, null, -5, 0.9]);
      expect(Track.fromJson(const Track('a', 'b', 1).toJson()).loudness, isNull);
      expect(cacheVersion, 9);
    });
  });

  group('the gain', () {
    test('album or song, each standing in for the other', () {
      const l = Loudness(trackGain: -6, albumGain: -3);
      expect(db(l.factor(album: true)), closeTo(-3, 1e-9));
      expect(db(l.factor(album: false)), closeTo(-6, 1e-9));
      expect(db(const Loudness(trackGain: -6).factor(album: true)), closeTo(-6, 1e-9));
      expect(db(const Loudness(albumGain: -4).factor(album: false)), closeTo(-4, 1e-9));
    });

    test('limited by the peak so it never goes over full scale', () {
      // +6 dB on a peak of 0.8 would reach 1.6: held to 1/0.8
      expect(const Loudness(trackGain: 6, trackPeak: 0.8).factor(album: false), closeTo(1.25, 1e-9));
      // a cut is never limited
      expect(db(const Loudness(trackGain: -6, trackPeak: 1.0).factor(album: false)), closeTo(-6, 1e-9));
      // the album's gain with the album's peak
      expect(
        const Loudness(albumGain: 3, albumPeak: 0.95, trackPeak: 0.5).factor(album: true),
        closeTo(1 / 0.95, 1e-9),
      );
    });

    test('Album: the album\'s gain for songs next to their album\'s, the song\'s own on its own', () {
      final albumOf = {'a1': 'A', 'a2': 'A', 'b1': 'B', 'a3': 'A', 'x': null};
      final loud = {
        for (final k in ['a1', 'a2', 'a3']) k: const Loudness(trackGain: -6, albumGain: -2),
        'b1': const Loudness(trackGain: -4, albumGain: -1),
      };
      final q = ['a1', 'a2', 'b1', 'a3', 'x'];
      List<double> gains(GainMode m) => [for (final g in queueGains(q, m, (x) => albumOf[x], (x) => loud[x])) db(g)];
      expect(gains(GainMode.album).map((g) => g.round()), [-2, -2, -4, -6, 0]);
      expect(gains(GainMode.track).map((g) => g.round()), [-6, -6, -4, -6, 0]);
      expect(gains(GainMode.off), [0, 0, 0, 0, 0]);
      expect(GainMode.parse('track'), GainMode.track);
      expect(GainMode.parse(null), GainMode.album); // the default
    });
  });

  group('the queue', () {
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
    List<Object?> sentGains() => [
      for (final i in (calls.lastWhere((m) => m.method == 'setQueue').arguments as Map)['items'] as List)
        (i as Map)['gain'],
    ];
    Album album(String title, {Loudness? l}) => Album(
      dir: '/m/$title',
      artist: 'A',
      title: title,
      year: '',
      quality: 'lossless',
      fmt: 'FLAC 16/44.1',
      rate: '',
      colour: '#5C53A2',
      size: 1,
      tracks: [
        for (final s in ['1', '2']) Track('/m/$title/$s.flac', s, 60, loudness: l),
      ],
    );
    const tagged = Loudness(trackGain: -6, trackPeak: 0.4, albumGain: -2, albumPeak: 0.4);

    test('the engine is sent each song\'s gain: an album at its own, one song at its own, none for untagged', () async {
      final c = Collection(support: tmp.path)..library = Library('', [album('X', l: tagged), album('Y')]);
      await c.playAlbum(0);
      expect(sentGains().map((g) => db(g! as double).round()), [-2, -2]);
      await c.play(['/m/X/2.flac', '/m/Y/1.flac']);
      expect(db(sentGains()[0]! as double).round(), -6);
      expect(sentGains()[1], isNull); // no tags: no gain, played as it is
    });

    test('Song and Off in Settings change what\'s playing at once, and are kept', () async {
      final c = Collection(support: tmp.path)..library = Library('', [album('X', l: tagged)]);
      await c.playAlbum(0);
      await c.setGainMode(GainMode.track);
      expect(calls.last.method, 'setQueue');
      expect(sentGains().map((g) => db(g! as double).round()), [-6, -6]);
      await c.setGainMode(GainMode.off);
      expect(sentGains(), [null, null]);
      expect(File(p.join(tmp.path, 'loudness.txt')).readAsStringSync(), 'off');
    });
  });
}
