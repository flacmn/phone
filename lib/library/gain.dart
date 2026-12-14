/// ReplayGain: each song's loudness from its tags, as desktop flacmn's Even loudness writes them (ReplayGain 2.0, and
/// R128 for Opus), and the gain the engine plays it at. Read here in Dart for every format, so iOS and Android read
/// the same: FLAC's Vorbis comments come from flac.dart; MP3's TXXX frames, M4A's `----` atoms and Ogg's comments
/// (Opus, Vorbis) from [readGainTags], which the platforms' own tag readers don't give.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// The tags that say a song's loudness, upper case, as in a FLAC's Vorbis comments.
const gainKeys = {
  'REPLAYGAIN_TRACK_GAIN', 'REPLAYGAIN_TRACK_PEAK', 'REPLAYGAIN_ALBUM_GAIN', 'REPLAYGAIN_ALBUM_PEAK',
  'R128_TRACK_GAIN', 'R128_ALBUM_GAIN',
};

/// A song's ReplayGain: dB to the −18 LUFS reference, and its peak (1.0 is full scale). Null where the tags don't say.
class Loudness {
  const Loudness({this.trackGain, this.trackPeak, this.albumGain, this.albumPeak});
  final double? trackGain, trackPeak, albumGain, albumPeak;

  bool get isEmpty => trackGain == null && albumGain == null;

  /// From a song's tags (upper-case keys). ReplayGain's own tags first; R128 (Opus: Q7.8 dB to −23 LUFS) otherwise,
  /// 5 dB added for ReplayGain's −18. Null when it has none.
  static Loudness? fromTags(Map<String, String> tags) {
    double? db(String k) => _number(tags['REPLAYGAIN_${k}_GAIN']) ?? _r128(tags['R128_${k}_GAIN']);
    double? peak(String k) => _number(tags['REPLAYGAIN_${k}_PEAK']);
    final l = Loudness(trackGain: db('TRACK'), trackPeak: peak('TRACK'), albumGain: db('ALBUM'),
        albumPeak: peak('ALBUM'));
    return l.isEmpty ? null : l;
  }

  /// In the library's cache: [track gain, track peak, album gain, album peak], nulls where unknown.
  List<double?> toJson() => [trackGain, trackPeak, albumGain, albumPeak];
  static Loudness? fromJson(Object? j) {
    if (j is! List || j.length != 4) return null;
    double? at(int i) => (j[i] as num?)?.toDouble();
    final l = Loudness(trackGain: at(0), trackPeak: at(1), albumGain: at(2), albumPeak: at(3));
    return l.isEmpty ? null : l;
  }

  /// The factor to play the song at: the album's gain when [album], else the song's own (each standing in for the
  /// other when only one is tagged), lowered where the peak would go over full scale. 1 when nothing is known.
  double factor({required bool album}) {
    final (g, pk) = album && albumGain != null || trackGain == null
        ? (albumGain, albumPeak ?? trackPeak)
        : (trackGain, trackPeak);
    if (g == null) return 1;
    final f = math.pow(10, g / 20).toDouble();
    return pk != null && pk > 0 ? math.min(f, 1 / pk) : f;
  }
}

/// Settings › Loudness: which ReplayGain the songs play at.
enum GainMode {
  album('Album', 'Each album at −18 LUFS, its songs as mastered'),
  track('Song', 'Each song at −18 LUFS'),
  off('Off', 'As the files are');

  const GainMode(this.label, this.detail);
  final String label, detail;

  static GainMode parse(String? s) => values.firstWhere((m) => m.name == s?.trim(), orElse: () => album);
}

/// The factor each song in a queue plays at. [albumOf] gives a song's album (its folder) and [loudnessOf] its tags.
/// In [GainMode.album], a song next to another from the same album (an album played, or songs from one album queued
/// one after the other) takes the album's gain, and a song on its own its own gain.
List<double> queueGains(List<String> queue, GainMode mode, String? Function(String path) albumOf,
    Loudness? Function(String path) loudnessOf) {
  final albums = [for (final x in queue) albumOf(x)];
  bool together(int i) {
    final a = albums[i];
    if (a == null) return false;
    return (i > 0 && albums[i - 1] == a) || (i + 1 < queue.length && albums[i + 1] == a);
  }

  return [
    for (var i = 0; i < queue.length; i++)
      mode == GainMode.off ? 1.0 : loudnessOf(queue[i])?.factor(album: mode == GainMode.album && together(i)) ?? 1.0,
  ];
}

/// "-7.03 dB", "+1.2 dB", "0.988" as a number; null if it isn't one.
double? _number(String? s) {
  if (s == null) return null;
  final m = RegExp(r'^\s*([+-]?(?:\d+\.?\d*|\.\d+))').firstMatch(s);
  final v = m == null ? null : double.tryParse(m.group(1)!);
  return v != null && v.isFinite ? v : null;
}

/// R128_*_GAIN: a whole number of 1/256 dB to −23 LUFS; +5 dB for ReplayGain 2.0's −18.
double? _r128(String? s) {
  final v = s == null ? null : int.tryParse(s.trim());
  return v == null ? null : v / 256 + 5;
}

/// The loudness tags of a file that isn't FLAC, upper case: MP3 (ID3v2 TXXX), M4A/ALAC/AAC in MP4 (iTunes `----`
/// atoms), Ogg Opus and Vorbis (their comment header). Empty when it has none or can't be read.
Map<String, String> readGainTags(String path) {
  RandomAccessFile? f;
  try {
    f = File(path).openSync();
    final ext = path.toLowerCase().split('.').last;
    final head = f.readSync(12);
    f.setPositionSync(0);
    if (head.length >= 4 && head[0] == 0x49 && head[1] == 0x44 && head[2] == 0x33) return _id3(f);   // "ID3"
    if (head.length >= 4 && latin1.decode(head.sublist(0, 4)) == 'OggS') return _ogg(f);
    if (head.length >= 8 && latin1.decode(head.sublist(4, 8)) == 'ftyp') return _mp4(f);
    if (ext == 'mp3' || ext == 'aac') return _id3(f);
    return const {};
  } on Object {
    return const {};                      // unreadable or garbled: played as it is
  } finally {
    f?.closeSync();
  }
}

Map<String, String> _keep(Map<String, String> out, String key, String value) {
  final k = key.trim().toUpperCase(), v = value.replaceAll('\u0000', '').trim();
  if (gainKeys.contains(k) && v.isNotEmpty) out.putIfAbsent(k, () => v);
  return out;
}

/// ID3v2.2 to 2.4 at the file's start: TXXX (TXX in 2.2) frames, a description and a value.
Map<String, String> _id3(RandomAccessFile f) {
  final out = <String, String>{};
  final h = f.readSync(10);
  if (h.length < 10 || latin1.decode(h.sublist(0, 3)) != 'ID3') return out;
  final version = h[3], flags = h[5];
  final size = (h[6] << 21) | (h[7] << 14) | (h[8] << 7) | h[9];
  if (size > 16 << 20) return out;
  var tag = f.readSync(size);
  if (flags & 0x80 != 0 && version < 4) tag = _unsync(tag);     // the whole tag unsynchronised (2.2, 2.3)
  var at = 0;
  if (flags & 0x40 != 0 && version >= 3) {                       // an extended header
    final n = ByteData.sublistView(tag, 0, 4).getUint32(0);
    at = version >= 4 ? _syncsafe(tag, 0) : n + 4;
  }
  final idLen = version == 2 ? 3 : 4, headLen = version == 2 ? 6 : 10;
  while (at + headLen <= tag.length && tag[at] != 0) {
    final id = latin1.decode(tag.sublist(at, at + idLen));
    final len = version == 2
        ? (tag[at + 3] << 16) | (tag[at + 4] << 8) | tag[at + 5]
        : version >= 4 ? _syncsafe(tag, at + 4) : ByteData.sublistView(tag, at + 4, at + 8).getUint32(0);
    final start = at + headLen;
    if (len <= 0 || start + len > tag.length) break;
    if (id == 'TXXX' || id == 'TXX') {
      var body = tag.sublist(start, start + len);
      if (version >= 4 && tag[at + 9] & 0x02 != 0) body = _unsync(body);   // this frame unsynchronised (2.4)
      final parts = _texts(body);
      if (parts.length >= 2) _keep(out, parts[0], parts[1]);
    }
    at = start + len;
  }
  return out;
}

int _syncsafe(List<int> b, int at) => (b[at] << 21) | (b[at + 1] << 14) | (b[at + 2] << 7) | b[at + 3];

Uint8List _unsync(Uint8List b) {
  final out = <int>[];
  for (var i = 0; i < b.length; i++) {
    out.add(b[i]);
    if (b[i] == 0xFF && i + 1 < b.length && b[i + 1] == 0) i++;
  }
  return Uint8List.fromList(out);
}

/// A text frame's strings: its encoding byte, then strings ended by a nul (two in UTF-16).
List<String> _texts(Uint8List body) {
  if (body.isEmpty) return const [];
  final enc = body[0], data = body.sublist(1);
  final wide = enc == 1 || enc == 2;
  final parts = <String>[];
  var from = 0;
  for (var i = 0; i <= data.length; i += wide ? 2 : 1) {
    final end = i >= data.length || (wide ? i + 1 < data.length && data[i] == 0 && data[i + 1] == 0 : data[i] == 0);
    if (!end) continue;
    final s = data.sublist(from, math.min(i, data.length));
    parts.add(switch (enc) {
      0 => latin1.decode(s),
      3 => utf8.decode(s, allowMalformed: true),
      _ => _utf16(s, bigEndian: enc == 2),
    });
    from = i + (wide ? 2 : 1);
    if (from >= data.length) break;
  }
  return parts;
}

String _utf16(Uint8List s, {required bool bigEndian}) {
  var be = bigEndian, i = 0;
  if (s.length >= 2 && s[0] == 0xFF && s[1] == 0xFE) (be, i) = (false, 2);
  if (s.length >= 2 && s[0] == 0xFE && s[1] == 0xFF) (be, i) = (true, 2);
  final units = <int>[];
  for (; i + 1 < s.length; i += 2) {
    units.add(be ? (s[i] << 8) | s[i + 1] : (s[i + 1] << 8) | s[i]);
  }
  return String.fromCharCodes(units);
}

/// MP4: moov › udta › meta › ilst › `----` atoms, each a mean ("com.apple.iTunes"), a name and its data.
Map<String, String> _mp4(RandomAccessFile f) {
  final out = <String, String>{};
  final end = f.lengthSync();
  // the boxes from [from] to [to] in the file: (type, where its contents start, where it ends)
  List<(String, int, int)> boxes(int from, int to) {
    final found = <(String, int, int)>[];
    var at = from;
    while (at + 8 <= to) {
      f.setPositionSync(at);
      final h = f.readSync(8);
      if (h.length < 8) break;
      var size = ByteData.sublistView(h).getUint32(0), body = at + 8;
      if (size == 1) {
        final big = f.readSync(8);
        if (big.length < 8) break;
        size = ByteData.sublistView(big).getUint64(0);
        body = at + 16;
      } else if (size == 0) {
        size = to - at;
      }
      if (size < body - at || at + size > to) break;
      found.add((latin1.decode(h.sublist(4, 8)), body, at + size));
      at += size;
    }
    return found;
  }

  (String, int, int)? child(List<(String, int, int)> bs, String type) =>
      bs.where((b) => b.$1 == type).firstOrNull;
  final moov = child(boxes(0, end), 'moov');
  final udta = moov == null ? null : child(boxes(moov.$2, moov.$3), 'udta');
  final meta = udta == null ? null : child(boxes(udta.$2, udta.$3), 'meta');
  // meta is a full box: a version and flags before its children
  final ilst = meta == null ? null : child(boxes(meta.$2 + 4, meta.$3), 'ilst');
  if (ilst == null) return out;
  for (final item in boxes(ilst.$2, ilst.$3)) {
    if (item.$1 != '----' || item.$3 - item.$2 > 1 << 16) continue;
    String? name, value;
    for (final b in boxes(item.$2, item.$3)) {
      f.setPositionSync(b.$2);
      final body = f.readSync(b.$3 - b.$2);
      if (b.$1 == 'name' && body.length >= 4) name = utf8.decode(body.sublist(4), allowMalformed: true);
      if (b.$1 == 'data' && body.length >= 8) value = utf8.decode(body.sublist(8), allowMalformed: true);
    }
    if (name != null && value != null) _keep(out, name, value);
  }
  return out;
}

/// Ogg: the second packet of the first stream, its comment header ("OpusTags", or "\x03vorbis"), Vorbis comments.
Map<String, String> _ogg(RandomAccessFile f) {
  final packets = <List<int>>[];
  var current = <int>[];
  final end = f.lengthSync();
  int? serial;
  var at = 0;
  while (packets.length < 2 && at + 27 <= end) {
    f.setPositionSync(at);
    final h = f.readSync(27);
    if (h.length < 27 || latin1.decode(h.sublist(0, 4)) != 'OggS') break;
    final s = ByteData.sublistView(h).getUint32(14, Endian.little);
    serial ??= s;
    final lacing = f.readSync(h[26]);
    final bodyLen = lacing.fold(0, (n, l) => n + l);
    final body = f.readSync(bodyLen);
    at += 27 + h[26] + bodyLen;
    if (s != serial) continue;                     // another stream's page, interleaved
    var p = 0;
    for (final l in lacing) {
      current.addAll(body.sublist(p, math.min(p + l, body.length)));
      p += l;
      if (l < 255) {                               // a packet ends here
        packets.add(current);
        current = <int>[];
        if (packets.length == 2) break;
      }
    }
    if (current.length > 16 << 20) break;          // a comment header this size is a picture, not worth reading on
  }
  if (packets.length < 2) return const {};
  final b = Uint8List.fromList(packets[1]);
  final int skip;
  if (b.length >= 8 && latin1.decode(b.sublist(0, 8)) == 'OpusTags') {
    skip = 8;
  } else if (b.length >= 7 && b[0] == 3 && latin1.decode(b.sublist(1, 7)) == 'vorbis') {
    skip = 7;
  } else {
    return const {};
  }
  final out = <String, String>{};
  final d = ByteData.sublistView(b);
  var p = skip + 4 + d.getUint32(skip, Endian.little);
  final count = d.getUint32(p, Endian.little);
  p += 4;
  for (var i = 0; i < count && p + 4 <= b.length; i++) {
    final l = d.getUint32(p, Endian.little);
    if (p + 4 + l > b.length) break;
    final kv = utf8.decode(b.sublist(p + 4, p + 4 + l), allowMalformed: true);
    p += 4 + l;
    final eq = kv.indexOf('=');
    if (eq > 0) _keep(out, kv.substring(0, eq), kv.substring(eq + 1));
  }
  return out;
}
