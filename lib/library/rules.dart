/// The library rules flacmn shares with flacmn deck (`flacmn-pi/piplayer/library.py`, and `App.artists` in
/// `ui.py`): the artist and A-to-Z orders, quality badges, format labels and artist merging. Keep the two in step;
/// test/library_test.dart checks the same cases as the player's tests/test_library.py.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:unorm_dart/unorm_dart.dart' as unorm;

const audioExt = {'.flac', '.mp3', '.m4a', '.aac', '.alac', '.wav', '.aif', '.aiff', '.ogg', '.opus'};
const losslessExt = {'FLAC', 'WAV', 'AIF', 'AIFF', 'ALAC'};
final coverNames = RegExp(r'^(cover|folder|front)\.(jpe?g|png)$', caseSensitive: false);
final imageExt = RegExp(r'\.(jpe?g|png)$', caseSensitive: false);
final discDir = RegExp(r'^(cd|disc|disk)\s*[-_ ]?\s*\d+\b', caseSensitive: false);

/// The spcmn screen's fallback album colours, for an album with no cover to take a colour from.
const fallback = ['#5C53A2', '#2C4F7C', '#1F6F78', '#7A6A58', '#8C3B5E', '#6E7380', '#6F8F3A', '#5C2A6B', '#B08A1E'];

final _digits = RegExp(r'\d+');

/// Text as alternating words and numbers, so 2 sorts before 10 (`natural`). Even places are lower-case strings, odd
/// places numbers, as Python's `re.split(r"(\d+)")` gives.
List<Object> natural(String s) {
  final out = <Object>[];
  var i = 0;
  for (final m in _digits.allMatches(s)) {
    out
      ..add(s.substring(i, m.start).toLowerCase())
      ..add(BigInt.parse(m.group(0)!));
    i = m.end;
  }
  out.add(s.substring(i).toLowerCase());
  return out;
}

int compareNatural(List<Object> a, List<Object> b) {
  for (var i = 0; i < a.length && i < b.length; i++) {
    final x = a[i], y = b[i];
    final c = x is BigInt ? x.compareTo(y as BigInt) : (x as String).compareTo(y as String);
    if (c != 0) return c;
  }
  return a.length.compareTo(b.length);
}

final _leadingThe = RegExp(r'^the\s+', caseSensitive: false);
final _leadingPunct = RegExp(r'^[^\p{L}\p{M}\p{N}_]+', unicode: true);

/// The library's order: by artist ("The" ignored), then year (undated last), then title (`sort_key`).
int compareArtistOrder(String artistA, String yearA, String titleA, String artistB, String yearB, String titleB) =>
    compareArtistOrderKeys(artistOrderKey(artistA, yearA, titleA), artistOrderKey(artistB, yearB, titleB));

/// An album's place in [compareArtistOrder], worked out once so a long list isn't worked out again per comparison.
typedef ArtistOrderKey = (String artist, String year, String title);

ArtistOrderKey artistOrderKey(String artist, String year, String title) =>
    (artist.replaceFirst(_leadingThe, '').toLowerCase(), year.isEmpty ? '9999' : year, title.toLowerCase());

int compareArtistOrderKeys(ArtistOrderKey a, ArtistOrderKey b) {
  var c = a.$1.compareTo(b.$1);
  if (c != 0) return c;
  c = a.$2.compareTo(b.$2);
  return c != 0 ? c : a.$3.compareTo(b.$3);
}

/// Albums A to Z: by title, ignoring case, a leading "The" and punctuation at the start; numbers in order; ties by
/// artist (`title_key`).
int compareTitleOrder(String titleA, String artistA, String titleB, String artistB) =>
    compareTitleOrderKeys(titleOrderKey(titleA, artistA), titleOrderKey(titleB, artistB));

/// An album's place in [compareTitleOrder], worked out once (see [artistOrderKey]).
typedef TitleOrderKey = (List<Object> title, List<Object> artist);

TitleOrderKey titleOrderKey(String title, String artist) =>
    (natural(title.trim().replaceFirst(_leadingPunct, '').replaceFirst(_leadingThe, '')), natural(artist));

int compareTitleOrderKeys(TitleOrderKey a, TitleOrderKey b) {
  final c = compareNatural(a.$1, b.$1);
  return c != 0 ? c : compareNatural(a.$2, b.$2);
}

/// The letter a title or artist is listed under in the A-to-Z index: its first letter once a leading "The" and
/// punctuation are set aside, accents folded ("Élan" is under E); anything else (a number, a symbol) is "#".
String indexLetter(String name) {
  final t = name.trim().replaceFirst(_leadingPunct, '').replaceFirst(_leadingThe, '');
  if (t.isEmpty) return '#';
  final c = plainName(t.substring(0, 1)).toUpperCase();
  return c.length == 1 && c.codeUnitAt(0) >= 65 && c.codeUnitAt(0) <= 90 ? c : '#';
}

final _marks = RegExp(r'\p{M}', unicode: true);

/// An artist's name with case and accents folded away, so Bjork and Björk are one artist (`App.artists`).
String plainName(String s) => _ascii(s)
    ? s
          .toLowerCase()
          .trim() // nothing to fold: the same, far sooner
    : unorm.nfkd(s.toLowerCase().replaceAll('ß', 'ss').trim()).replaceAll(_marks, '');

bool _ascii(String s) {
  for (var i = 0; i < s.length; i++) {
    if (s.codeUnitAt(i) > 0x7F) return false;
  }
  return true;
}

/// "lossless" (up to 16 bit, 48 kHz), "hires" (lossless above that) or "lossy".
String qualityOf(String ext, {int sr = 0, int bps = 0, double kbps = 0, String codec = ''}) {
  if (!isLossless(ext, kbps: kbps, codec: codec)) return 'lossy';
  return sr > 48000 || bps > 16 ? 'hires' : 'lossless';
}

/// An M4A is lossless when the platform reader says it's ALAC; without that, the player's rule: over 600 kbps. (The
/// player can't tell ALAC from AAC through tinytag, so a quiet ALAC album under 600 kbps shows as lossy there.)
bool isLossless(String ext, {double kbps = 0, String codec = ''}) =>
    losslessExt.contains(ext) || (ext == 'M4A' && (codec == 'alac' || kbps > 600));

/// The format label: "FLAC 16/44.1", "MP3 320" or just the extension.
String formatLabel(String ext, {int sr = 0, int bps = 0, double kbps = 0, String codec = ''}) {
  final lossless = isLossless(ext, kbps: kbps, codec: codec);
  // an .m4a is Apple Lossless or AAC inside: named for what it holds, as desktop flacmn names it
  final name = ext == 'M4A' ? (lossless ? 'ALAC' : 'AAC') : ext;
  if (sr > 0 && bps > 0 && lossless) return '$name $bps/${_g(sr / 1000)}';
  if (kbps > 0 && !lossless) return '$name ${kbps.round()}';
  return name;
}

/// The average bitrate, or the size when there's no duration: "~1,411 kbps", "52 MB".
String rateLabel(int size, double seconds) =>
    seconds > 0 ? '~${_thousands((size * 8 / seconds / 1000).round())} kbps' : '${(size / 1048576).round()} MB';

String fallbackColour(String title) {
  final h = BigInt.parse(md5.convert(utf8.encode(title)).toString(), radix: 16);
  return fallback[(h % BigInt.from(fallback.length)).toInt()];
}

/// A cover's most colourful average, from its pixels shrunk to about 24 x 24 (RGBA bytes): each pixel weighted by
/// how colourful it is, as in the mockup (`cover_colour`).
String? coverColourFromRgba(List<int> rgba) {
  var sw = 0.0, r = 0.0, g = 0.0, b = 0.0;
  for (var i = 0; i + 2 < rgba.length; i += 4) {
    final pr = rgba[i], pg = rgba[i + 1], pb = rgba[i + 2];
    final mx = [pr, pg, pb].reduce((a, b) => a > b ? a : b), mn = [pr, pg, pb].reduce((a, b) => a < b ? a : b);
    final w = (mx - mn + 8).toDouble();
    sw += w;
    r += pr * w;
    g += pg * w;
    b += pb * w;
  }
  if (sw == 0) return null;
  String hex(double v) => (v / sw).round().clamp(0, 255).toRadixString(16).padLeft(2, '0');
  return '#${hex(r)}${hex(g)}${hex(b)}';
}

/// The scope's colour from a cover's pixels (64 x 64, RGBA), as desktop flacmn picks it (`traceColour` in iaflac's
/// nowplaying.js): the pixels are sorted into colour boxes, 8 levels a channel, and the box that is both common and
/// colourful wins. A light one is set to 50% lightness so it reads on the off-white; a black-and-white cover gives its
/// most common dark shade. Null when there's nothing to go on.
String? scopeColourFromRgba(List<int> rgba) {
  final boxes = <int, List<int>>{}; // box -> [count, r, g, b]
  for (var i = 0; i + 2 < rgba.length; i += 4) {
    final e = boxes.putIfAbsent((rgba[i] >> 5) * 64 + (rgba[i + 1] >> 5) * 8 + (rgba[i + 2] >> 5), () => [0, 0, 0, 0]);
    e[0]++;
    e[1] += rgba[i];
    e[2] += rgba[i + 1];
    e[3] += rgba[i + 2];
  }
  List<double>? best, grey;
  var bestScore = -1.0, greyCount = 0;
  for (final [n, r, g, b] in boxes.values) {
    final rgb = [r / n, g / n, b / n];
    final mx = rgb.reduce(math.max), mn = rgb.reduce(math.min), sat = mx > 0 ? (mx - mn) / mx : 0.0;
    if (sat < 0.25 || mx < 60) {
      if (mx <= 150 && n > greyCount) {
        grey = rgb;
        greyCount = n;
      }
      continue;
    }
    final score = n * sat * sat * (mx / 255);
    if (score > bestScore) {
      bestScore = score;
      best = rgb;
    }
  }
  final pixels = rgba.length ~/ 4;
  final pick = best != null && bestScore >= pixels * 0.005 * 0.25 * 0.4 ? best : grey; // colourful enough to count
  if (pick == null) return null;
  var [r, g, b] = [for (final v in pick) v / 255];
  final mx = math.max(r, math.max(g, b)), mn = math.min(r, math.min(g, b)), d = mx - mn, l = (mx + mn) / 2;
  if (l > 0.55) {
    // too light for the off-white: same hue at 50% lightness
    final s = d > 0 ? d / (1 - (mx + mn - 1).abs()) : 0.0;
    var h = 0.0;
    if (d > 0) {
      h = mx == r
          ? ((g - b) / d) % 6
          : mx == g
          ? (b - r) / d + 2
          : (r - g) / d + 4;
    }
    h = (h * 60 + 360) % 360;
    final c = (1 - (2 * 0.5 - 1).abs()) * s, x = c * (1 - ((h / 60) % 2 - 1).abs()), m = 0.5 - c / 2;
    final (r1, g1, b1) = h < 60
        ? (c, x, 0.0)
        : h < 120
        ? (x, c, 0.0)
        : h < 180
        ? (0.0, c, x)
        : h < 240
        ? (0.0, x, c)
        : h < 300
        ? (x, 0.0, c)
        : (c, 0.0, x);
    (r, g, b) = (r1 + m, g1 + m, b1 + m);
  }
  String hex(double v) => (v * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0');
  return '#${hex(r)}${hex(g)}${hex(b)}';
}

/// "01 - Song.flac" -> "Song" (`_clean_name`).
String cleanTrackName(String fileName) => stripExtension(fileName).replaceFirst(RegExp(r'^\d+\s*[-._ ]\s*(-\s*)?'), '');

String stripExtension(String name) {
  final dot = name.lastIndexOf('.');
  return dot > 0 ? name.substring(0, dot) : name;
}

/// The leading number in a tag such as "3/12", or 0.
int leadingNumber(String? v) {
  final m = RegExp(r'^\s*(\d+)').firstMatch(v ?? '');
  return m == null ? 0 : int.parse(m.group(1)!);
}

/// Python's `{:g}` for the sample rate in kHz: 44.1, 96, 88.2.
String _g(double v) {
  var s = v.toStringAsPrecision(6);
  if (s.contains('.')) s = s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  return s;
}

String _thousands(int n) {
  final s = n.abs().toString();
  final out = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) out.write(',');
    out.write(s[i]);
  }
  return out.toString();
}

/// [rgba] (a square [from] pixels a side) shrunk to [to] a side by averaging: each new pixel the mean of the old ones
/// under it, partly covered ones counted by how much. Used to take a cover's 24 px colour from its 64 px decoding.
Uint8List shrinkRgba(List<int> rgba, int from, int to) {
  final out = Uint8List(to * to * 4);
  final k = from / to;
  for (var y = 0; y < to; y++) {
    for (var x = 0; x < to; x++) {
      final acc = [0.0, 0.0, 0.0, 0.0];
      var wsum = 0.0;
      for (var sy = (y * k).floor(); sy < math.min(from, ((y + 1) * k).ceil()); sy++) {
        final wy = math.min(sy + 1, (y + 1) * k) - math.max(sy.toDouble(), y * k);
        for (var sx = (x * k).floor(); sx < math.min(from, ((x + 1) * k).ceil()); sx++) {
          final w = wy * (math.min(sx + 1, (x + 1) * k) - math.max(sx.toDouble(), x * k));
          if (w <= 0) continue;
          final i = (sy * from + sx) * 4;
          for (var c = 0; c < 4; c++) {
            acc[c] += rgba[i + c] * w;
          }
          wsum += w;
        }
      }
      final o = (y * to + x) * 4;
      for (var c = 0; c < 4; c++) {
        out[o + c] = (acc[c] / wsum).round().clamp(0, 255);
      }
    }
  }
  return out;
}

/// The name a compilation is listed under (as desktop flacmn's `organize.VARIOUS`).
const variousArtists = 'Various Artists';

final _various = RegExp(r'^(various( artists)?|v\.?\s?a\.?|va)$');

/// Whether an album artist names no one in particular: "Various Artists", "Various", "VA", "V.A." however written.
bool isVarious(String artist) => _various.hasMatch(plainName(artist));

/// ID3v1's numbered genres (0 to 79, the original list), which an MP3's TCON or an M4A's predefined genre may give
/// as "(17)" or "17".
const _id3Genres = [
  'Blues',
  'Classic Rock',
  'Country',
  'Dance',
  'Disco',
  'Funk',
  'Grunge',
  'Hip-Hop',
  'Jazz',
  'Metal',
  'New Age',
  'Oldies',
  'Other',
  'Pop',
  'R&B',
  'Rap',
  'Reggae',
  'Rock',
  'Techno',
  'Industrial',
  'Alternative',
  'Ska',
  'Death Metal',
  'Pranks',
  'Soundtrack',
  'Euro-Techno',
  'Ambient',
  'Trip-Hop',
  'Vocal',
  'Jazz+Funk',
  'Fusion',
  'Trance',
  'Classical',
  'Instrumental',
  'Acid',
  'House',
  'Game',
  'Sound Clip',
  'Gospel',
  'Noise',
  'Alternative Rock',
  'Bass',
  'Soul',
  'Punk',
  'Space',
  'Meditative',
  'Instrumental Pop',
  'Instrumental Rock',
  'Ethnic',
  'Gothic',
  'Darkwave',
  'Techno-Industrial',
  'Electronic',
  'Pop-Folk',
  'Eurodance',
  'Dream',
  'Southern Rock',
  'Comedy',
  'Cult',
  'Gangsta',
  'Top 40',
  'Christian Rap',
  'Pop/Funk',
  'Jungle',
  'Native American',
  'Cabaret',
  'New Wave',
  'Psychedelic',
  'Rave',
  'Showtunes',
  'Trailer',
  'Lo-Fi',
  'Tribal',
  'Acid Punk',
  'Acid Jazz',
  'Polka',
  'Retro',
  'Musical',
  'Rock & Roll',
  'Hard Rock',
];

final _genreSplit = RegExp(r'[\n\u0000;]');
final _id3Number = RegExp(r'^\((\d+)\)');
final _digitsOnly = RegExp(r'^\d+$');

/// The genres in a GENRE tag as read: several values a line apart (one per comment), or "Rock; Pop" in one, or ID3's
/// "(17)" or "17" for Rock ("(17)(9)" for two; "(17)Rock" names it). Each once, however capitalised, in the order
/// given.
List<String> genresOf(String? tag) {
  if (tag == null || tag.isEmpty) return const [];
  final out = <String>[], seen = <String>{};
  void add(String g) {
    if (g.isNotEmpty && seen.add(plainName(g))) out.add(g);
  }

  String named(int n) => n < _id3Genres.length ? _id3Genres[n] : '';
  for (var g in tag.split(_genreSplit)) {
    g = g.trim();
    if (_digitsOnly.hasMatch(g)) {
      add(named(int.parse(g)));
      continue;
    }
    final numbered = <String>[];
    for (var m = _id3Number.firstMatch(g); m != null; m = _id3Number.firstMatch(g)) {
      numbered.add(named(int.parse(m.group(1)!)));
      g = g.substring(m.end).trim();
    }
    if (g.isNotEmpty) {
      add(g); // "(17)Rock": the words win over the number
    } else {
      numbered.forEach(add);
    }
  }
  return out;
}
