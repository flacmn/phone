// Every kind of file a new user copies onto the phone: what's listed, how it's labelled, and what's left out because
// this phone can't play it (rather than listed and stuck at 0:00).
import 'dart:convert';
import 'dart:io';

import 'package:flacmn/library/flac.dart';
import 'package:flacmn/library/library.dart';
import 'package:flacmn/library/rules.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'library_test.dart' show flacBytes, write;

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('flacmn-formats'));
  tearDown(() => tmp.deleteSync(recursive: true));

  // what the platform reader gives for the formats it reads (MP3, AAC, ALAC, WAV, AIFF), and nothing for the ones it
  // can't (Ogg Vorbis and Opus on an iPhone)
  Future<AudioMeta?> platform(String path) async => switch (p.extension(path)) {
    '.mp3' => const AudioMeta(info: AudioInfo(sr: 44100, dur: 180, kbps: 320), tags: {'TITLE': 'An MP3'}),
    '.m4a' => const AudioMeta(info: AudioInfo(sr: 44100, bps: 16, dur: 180, kbps: 900, codec: 'alac')),
    '.wav' || '.aiff' => const AudioMeta(info: AudioInfo(sr: 44100, bps: 16, dur: 180)),
    _ => null,
  };

  test('FLAC 16 and 24 bit, MP3, ALAC, WAV and AIFF are listed with their formats', () async {
    final root = p.join(tmp.path, 'music');
    write(p.join(root, 'A', 'CD', '01.flac'), flacBytes(tags: {'ALBUM': 'CD', 'ARTIST': 'A'}));
    write(
      p.join(root, 'A', 'Hi-res', '01.flac'),
      flacBytes(sr: 96000, bps: 24, tags: {'ALBUM': 'Hi-res', 'ARTIST': 'A'}),
    );
    for (final ext in ['mp3', 'm4a', 'wav', 'aiff']) {
      write(p.join(root, 'B', ext, '01.$ext'), [1, 2, 3]);
    }
    final lib = await Library.scan(root, other: platform);
    final fmt = {for (final a in lib.albums) a.title: a.fmt};
    expect(fmt['CD'], 'FLAC 16/44.1');
    expect(fmt['Hi-res'], 'FLAC 24/96');
    expect(fmt.keys, containsAll(['mp3', 'm4a', 'wav', 'aiff']));
    expect(lib.unplayable, isEmpty);
  });

  test('folders the phone cannot play are left out and counted: Ogg, Opus, damaged and empty files', () async {
    final root = p.join(tmp.path, 'music');
    write(p.join(root, 'Bon Iver', 'For Emma', '01.ogg'), utf8.encode('OggS...'));
    write(p.join(root, 'Clairo', 'Sling', '01.opus'), utf8.encode('OggS...'));
    write(p.join(root, 'Broken', 'Stuff', 'empty.flac'), const []);
    write(p.join(root, 'Broken', 'Cut', 'cut.flac'), [...ascii.encode('fLaC'), 0, 0, 0, 34, ...List.filled(30, 1)]);
    write(p.join(root, 'Mixed', 'Album', '01.flac'), flacBytes()); // one good song keeps an album listed
    write(p.join(root, 'Mixed', 'Album', '02.ogg'), utf8.encode('OggS...'));
    final lib = await Library.scan(root, other: platform);
    expect([for (final a in lib.albums) a.title], ['Album']);
    expect(lib.unplayable.toSet(), {'Bon Iver/For Emma', 'Clairo/Sling', 'Broken/Stuff', 'Broken/Cut'});
    // and so once several folders are combined, with their folders made whole
    expect(Library.combine([lib]).unplayable.length, 4);
  });

  test("a cover kept in the first disc's folder is the album's", () async {
    final root = p.join(tmp.path, 'music');
    for (final d in [1, 2]) {
      write(
        p.join(root, 'Boards of Canada', 'Geogaddi', 'CD$d', '01.flac'),
        flacBytes(tags: {'ALBUM': 'Geogaddi', 'ARTIST': 'Boards of Canada', 'DISCNUMBER': '$d'}),
      );
    }
    write(p.join(root, 'Boards of Canada', 'Geogaddi', 'CD1', 'folder.jpg'), [0xFF, 0xD8, 0xFF]);
    final a = (await Library.scan(root)).albums.single;
    expect(a.cover?.path, 'Boards of Canada/Geogaddi/CD1/folder.jpg');
  });

  test('an .m4a is named for what it holds: ALAC or AAC', () {
    expect(formatLabel('M4A', sr: 44100, bps: 16, kbps: 900, codec: 'alac'), 'ALAC 16/44.1');
    expect(formatLabel('M4A', sr: 44100, kbps: 256), 'AAC 256');
  });

  test('a garbled FLAC header is not read as a song with a nonsense format', () {
    // "17 bit 4.1 kHz", as a cut-off header read
    final bytes = flacBytes(sr: 4112, bps: 17);
    final f = File(p.join(tmp.path, 'bad.flac'))..writeAsBytesSync(bytes);
    expect(readFlac(f.path)?.info, isNull);
    final good = File(p.join(tmp.path, 'good.flac'))..writeAsBytesSync(flacBytes(sr: 192000, bps: 24));
    expect(readFlac(good.path)?.info?.sr, 192000);
  });

  test('a cover shrunk from 64 to 24 px by averaging keeps a flat colour and the mean of a pattern', () {
    final flat = [
      for (var i = 0; i < 64 * 64; i++) ...[200, 40, 90, 255],
    ];
    final small = shrinkRgba(flat, 64, 24);
    expect(small.length, 24 * 24 * 4);
    expect(small.sublist(0, 4), [200, 40, 90, 255]);
    expect(coverColourFromRgba(small), coverColourFromRgba(flat));
    // stripes of black and white columns: every new pixel is grey near the middle
    final stripes = [
      for (var y = 0; y < 64; y++)
        for (var x = 0; x < 64; x++) ...(x.isEven ? [0, 0, 0, 255] : [255, 255, 255, 255]),
    ];
    final grey = shrinkRgba(stripes, 64, 24);
    for (var i = 0; i < grey.length; i += 4) {
      expect(grey[i], inInclusiveRange(90, 165));
    }
  });
}
