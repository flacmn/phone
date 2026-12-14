/// FLAC headers read directly: STREAMINFO, Vorbis comments and where the front cover's bytes are (`read_flac` in the
/// player's library.py). No GPL tag library, so the app can go in the App Store.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class AudioInfo {
  const AudioInfo({this.sr = 0, this.bps = 0, this.dur = 0, this.kbps = 0, this.codec = ''});
  final int sr;          // sample rate, Hz
  final int bps;         // bits per sample
  final double dur;      // seconds
  final double kbps;     // for lossy files; 0 when unknown
  final String codec;    // "alac" when the platform reader knows an M4A is Apple Lossless
}

/// Where an embedded picture's image data sits in the file.
class Picture {
  const Picture(this.offset, this.length, this.type);
  final int offset, length, type;   // type 3 is the front cover
}

/// What's known about one audio file. Tag keys are upper case; a tag given more than once keeps its first value, but
/// GENRE keeps them all, a line apart.
class AudioMeta {
  const AudioMeta({this.info, this.tags = const {}, this.pic});
  final AudioInfo? info;
  final Map<String, String> tags;
  final Picture? pic;
  static const empty = AudioMeta();
}

AudioMeta? readFlac(String path) {
  final f = File(path).openSync();
  try {
    return _read(f);
  } finally {
    f.closeSync();
  }
}

/// Skip ID3v2 tags in front of the FLAC stream (some taggers and rippers write one there, and players skip it),
/// leaving [f] at what follows them.
void _skipId3(RandomAccessFile f) {
  for (;;) {
    final at = f.positionSync(), h = f.readSync(10);
    if (h.length < 10 || h[0] != 0x49 || h[1] != 0x44 || h[2] != 0x33 || h.skip(6).any((b) => b >= 0x80)) {
      f.setPositionSync(at);
      return;
    }
    final size = (h[6] << 21) | (h[7] << 14) | (h[8] << 7) | h[9];   // syncsafe: seven bits a byte
    f.setPositionSync(at + 10 + size + (h[5] & 0x10 != 0 ? 10 : 0));  // and its footer, when the flags say so
  }
}

AudioMeta? _read(RandomAccessFile f) {
  _skipId3(f);
  if (latin1.decode(f.readSync(4), allowInvalid: true) != 'fLaC') return null;
  AudioInfo? info;
  final tags = <String, String>{};
  Picture? pic;
  try {
    _blocks(f, tags, (i) => info = i, (pc) {
      if (pic == null || (pc.type == 3 && pic!.type != 3)) pic = pc;
    });
  } on RangeError {
    // a truncated or garbled block: what came before it stands, once the stream's own details are known
    if (info == null) return null;
  }
  return AudioMeta(info: info, tags: tags, pic: pic);
}

void _blocks(RandomAccessFile f, Map<String, String> tags, void Function(AudioInfo) onInfo,
    void Function(Picture) onPicture) {
  for (var n = 0; n < 128; n++) {
    final h = f.readSync(4);
    if (h.length < 4) break;
    final last = h[0] & 0x80 != 0, typ = h[0] & 0x7F, ln = (h[1] << 16) | (h[2] << 8) | h[3];
    final start = f.positionSync();
    if (typ == 0) {                                     // STREAMINFO: rate, channels, bits, total samples
      final b = f.readSync(ln);
      final sr = (b[10] << 12) | (b[11] << 4) | (b[12] >> 4);
      final bps = (((b[12] & 1) << 4) | (b[13] >> 4)) + 1;
      final total = ((b[13] & 15) * 4294967296) + ByteData.sublistView(b, 14, 18).getUint32(0);
      // a cut-off or garbled header reads as nonsense ("17 bit 4.1 kHz"): not a FLAC that can be played
      if (sr < 8000 || bps < 4 || bps > 32) throw RangeError('STREAMINFO: $bps bit, $sr Hz');
      onInfo(AudioInfo(sr: sr, bps: bps, dur: sr > 0 ? total / sr : 0));
    } else if (typ == 4) {                              // VORBIS_COMMENT: KEY=value, little-endian lengths
      final b = f.readSync(ln);
      final d = ByteData.sublistView(b);
      var p = 4 + d.getUint32(0, Endian.little);
      final count = d.getUint32(p, Endian.little);
      p += 4;
      for (var i = 0; i < count; i++) {
        final l = d.getUint32(p, Endian.little);
        final kv = utf8.decode(b.sublist(p + 4, p + 4 + l), allowMalformed: true);
        p += 4 + l;
        final eq = kv.indexOf('=');
        if (eq < 0) continue;
        final k = kv.substring(0, eq).toUpperCase(), v = kv.substring(eq + 1).trim();
        if (v.isEmpty) continue;
        // GENRE may be given more than once (one value a comment): every one is kept, a line apart ([genresOf])
        if (k == 'GENRE' && tags.containsKey(k)) {
          tags[k] = '${tags[k]}\n$v';
        } else {
          tags.putIfAbsent(k, () => v);
        }
      }
    } else if (typ == 6) {                              // PICTURE: keep where its data is, not the data
      int u32() => ByteData.sublistView(f.readSync(4)).getUint32(0);
      final ptype = u32();
      final ml = u32();
      f.setPositionSync(f.positionSync() + ml);
      final dl = u32();
      f.setPositionSync(f.positionSync() + dl + 16);
      final len = u32();
      onPicture(Picture(f.positionSync(), len, ptype));
    }
    f.setPositionSync(start + ln);
    if (last) break;
  }
}
