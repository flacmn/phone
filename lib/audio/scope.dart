/// The oscilloscope: the newest samples from the engine, and the XY figure's maths, from flacmn deck's scope.py. Keep the drawing maths in step with it.
library;

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

/// The engine's sample blocks, played out against the clock. iOS hands over the mixer's audio in blocks of up to
/// about 100 ms, so drawing the newest block as it lands would jump about ten times a second. Instead the read point
/// moves at the sample rate, about one block behind what has arrived, and the trace moves smoothly at the screen's
/// frame rate.
class ScopeBuffer {
  static const _size = 1 << 15;          // frames kept: about 0.7 s at 48 kHz
  final _l = Float32List(_size), _r = Float32List(_size);
  int _written = 0;                      // frames received so far
  double _read = 0;                      // the frame the trace ends at
  int _block = 1024;                     // the size of the last block, in frames
  int rate = 44100;
  double level = 0;                      // eases to 0 when the samples stop (paused), so the trace settles flat
  Duration? _lastData, _lastTick;

  void add(Float32List interleaved, int sampleRate, Duration now) {
    rate = sampleRate;
    final n = interleaved.length ~/ 2;
    for (var i = 0; i < n; i++) {
      final k = (_written + i) & (_size - 1);
      _l[k] = interleaved[2 * i];
      _r[k] = interleaved[2 * i + 1];
    }
    _written += n;
    _block = n;
    _lastData = now;
  }

  /// Move the read point on to [now] (call once per frame; a second call in the same frame, from another view of the
  /// scope, is ignored).
  void tick(Duration now) {
    if (_lastTick != null && now - _lastTick! < const Duration(milliseconds: 4)) return;
    final dt = _lastTick == null ? 0.0 : (now - _lastTick!).inMicroseconds / 1e6;
    _lastTick = now;
    _read += dt * rate;
    final newest = _written.toDouble();
    if (_read > newest) _read = newest;                                  // caught up: wait for the next block
    if (_read < newest - 2 * _block) _read = newest - _block.toDouble(); // fell behind (or just started): skip on
    final live = _lastData != null && (now - _lastData!).inMilliseconds < 250 ? 1.0 : 0.0;
    level += (live - level) * 0.25;
  }

  /// The [n] frames ending at the read point, scaled by [level]: (left, right).
  (Float32List, Float32List) latest([int n = 2048]) {
    final l = Float32List(n), r = Float32List(n);
    final end = _read.floor();
    for (var i = 0; i < n; i++) {
      final f = end - n + i;
      if (f < 0 || f < _written - _size) continue;                       // before the first sample, or overwritten
      final k = f & (_size - 1);
      l[i] = _l[k] * level;
      r[i] = _r[k] * level;
    }
    return (l, r);
  }
}

/// The album's colour as a mid-dark shade (lightness 40%, saturation at least 45%) that reads on the off-white
/// (`trace_colour`).
Color traceColour(String hex) {
  final r = int.parse(hex.substring(1, 3), radix: 16) / 255,
      g = int.parse(hex.substring(3, 5), radix: 16) / 255,
      b = int.parse(hex.substring(5, 7), radix: 16) / 255;
  final mx = math.max(r, math.max(g, b)), mn = math.min(r, math.min(g, b)), d = mx - mn;
  var h = 0.0;
  if (d > 0) {
    final rc = (mx - r) / d, gc = (mx - g) / d, bc = (mx - b) / d;
    h = (r == mx ? bc - gc : g == mx ? 2 + rc - bc : 4 + gc - rc) / 6 % 1.0;
  }
  final s = d > 0 ? d / (1 - (mx + mn - 1).abs()) : 0.0;
  final (rr, gg, bb) = _hlsToRgb(h, 0.40, math.min(1.0, math.max(0.45, s)));
  return Color.fromARGB(255, (rr * 255).round(), (gg * 255).round(), (bb * 255).round());
}

/// Python's colorsys.hls_to_rgb.
(double, double, double) _hlsToRgb(double h, double l, double s) {
  if (s == 0) return (l, l, l);
  final m2 = l <= 0.5 ? l * (1 + s) : l + s - l * s, m1 = 2 * l - m2;
  double v(double hue) {
    hue %= 1.0;
    if (hue < 1 / 6) return m1 + (m2 - m1) * hue * 6;
    if (hue < 0.5) return m2;
    if (hue < 2 / 3) return m1 + (m2 - m1) * (2 / 3 - hue) * 6;
    return m1;
  }

  return (v(h + 1 / 3), v(h), v(h - 1 / 3));
}

/// XY with more life, as in the mockup: x is the mid plus some of the side, y is the mid a quarter-cycle earlier (the
/// delay follows the dominant pitch), so a tone draws a circle, chords draw rosettes and drums burst outward. Turned
/// 45° anticlockwise so its long diagonal stands upright (the owner's choice for the phone; desktop flacmn turns it 45°
/// clockwise, to lie horizontal). As in desktop flacmn's scope.js (2026-10-21): one automatic gain
/// scales both axes, so the figure keeps its real shape, shrinking fast on peaks and growing back slowly; the radius is
/// put on a log curve ([logK], same angle), which opens up the quiet middle where most music sits; and the last
/// [glowMs] of frames are kept ([glow], at 30 a second) to fade behind the newest. Log 6 and 100 ms are the owner's
/// choice.
class XY {
  /// [cutHz] and [keep] in place of [smoothHz] and [spiky]: lower for a calmer line (the small one in an album).
  XY({this.cutHz = smoothHz, this.keep = spiky});
  final double cutHz, keep;
  static const logK = 6.0, glowMs = 100;

  /// The phone's trace lets smooth curves dominate while keeping the zigzags (the owner's choice, 2026-10-21): each
  /// channel is split at [smoothHz] (a low-pass run forwards then backwards, so nothing shifts in time) and the part
  /// above it is mixed back at [spiky]. A tone's loop leads; cymbals and the sharp edges of beats stay, quieter.
  /// Desktop does neither.
  static const smoothHz = 1200.0, spiky = 0.35;
  double _g = 0;
  final glow = <(Duration, List<Offset>)>[];  // earlier frames, oldest first; the newest frame isn't in it

  /// This frame's figure, and [now] keeps [glow] to the last [glowMs].
  List<Offset> points(Float32List l, Float32List r, double w, double h,
      {int rate = 44100, int n = 360, Duration? now}) {
    l = smooth(l, rate, hz: cutHz, rest: keep);
    r = smooth(r, rate, hz: cutHz, rest: keep);
    var cross = 0;
    for (var i = 0; i + 1 < l.length; i++) {
      if (l[i] + r[i] < 0 && l[i + 1] + r[i + 1] >= 0) cross++;
    }
    final f0 = math.max(30.0, cross * rate / l.length);
    final d = math.max(6, math.min(200, (rate / (4 * f0)).round()));
    double at(Float32List a, int idx) {
      idx = math.min(a.length - 2, idx);
      return (a[idx] + a[idx + 1]) / 2;
    }

    final xs = Float64List(n), ys = Float64List(n);
    var mx = 1e-4, my = 1e-4;
    for (var j = 0; j < n; j++) {
      final i = j * 3, k = i + d;
      final mid = (at(l, k) + at(r, k)) / 2, side = (at(l, k) - at(r, k)) / 2;
      final fx = mid + side * 0.9, fy = (at(l, i) + at(r, i)) / 2 - side * 0.5;
      xs[j] = (fx - fy) * math.sqrt1_2;
      ys[j] = (fx + fy) * math.sqrt1_2;
      mx = math.max(mx, xs[j].abs());
      my = math.max(my, ys[j].abs());
    }
    final ax = w * 0.47, ay = h * 0.45;                                // half the box's width and height
    final t = math.min(40 * ay, math.min(0.95 * ax / mx, 0.95 * ay / my));  // one gain, in pixels: the biggest that fits
    _g = _g == 0 ? t : _g + (t - _g) * (t < _g ? 0.5 : 0.08);
    final g = math.min(_g, t), norm = _asinh(logK);                   // never past this frame's fit: no clipping
    final pts = <Offset>[];
    for (var j = 0; j < n; j++) {
      final u = xs[j] * g, v = ys[j] * g, rad = math.sqrt((u / ax) * (u / ax) + (v / ay) * (v / ay));
      final k = rad > 0 ? _asinh(logK * rad / 0.95) / norm * 0.95 / rad : 1.0;   // log radius, same angle
      pts.add(Offset(w / 2 + u * k, h / 2 - v * k));
    }
    if (now != null) {
      if (_last != null && (_lastAt == null || now - _lastAt! >= const Duration(milliseconds: 33))) {
        glow.add((now, _last!));
        _lastAt = now;
      }
      glow.removeWhere((f) => now - f.$1 >= const Duration(milliseconds: glowMs));
      _last = pts;
    }
    return pts;
  }

  List<Offset>? _last;
  Duration? _lastAt;

  /// [a] with what's above [smoothHz] turned down to [spiky]: a one-pole low-pass, forwards then backwards (zero
  /// phase, started from its own ends), plus [spiky] x the rest.
  static Float32List smooth(Float32List a, int rate, {double hz = smoothHz, double rest = spiky}) {
    if (a.isEmpty) return a;
    final k = 1 - math.exp(-2 * math.pi * hz / rate);
    final out = Float32List.fromList(a);
    var y = out.first;
    for (var i = 0; i < out.length; i++) {
      out[i] = y += (out[i] - y) * k;
    }
    y = out.last;
    for (var i = out.length - 1; i >= 0; i--) {
      out[i] = y += (out[i] - y) * k;
    }
    for (var i = 0; i < out.length; i++) {
      out[i] += rest * (a[i] - out[i]);
    }
    return out;
  }

  static double _asinh(double x) => math.log(x + math.sqrt(x * x + 1));
}

/// The scrubber's live scope (2026-10-27): the sound as it plays, drawn left to
/// right as an ordinary oscilloscope does. The mid of both channels over the last [windowMs], smoothed as [XY.smooth]
/// does, starting at a rising zero crossing so a steady tone stands still (an oscilloscope's trigger), and scaled by
/// one automatic gain that shrinks fast on peaks and grows back slowly, as [XY]'s does. Quiet sound stays small, so
/// the trace settles flat when the music pauses.
class Sweep {
  static const windowMs = 25;
  double _g = 0;

  /// How many frames [points] wants from the scope at [rate]: the window and as much again to find the trigger in.
  static int frames(int rate) => 2 * (rate * windowMs ~/ 1000);

  /// This frame's trace across [w] by [h], a point every 1.5 px; y is centred at h / 2 and reaches [h] / 2 at most.
  List<Offset> points(Float32List l, Float32List r, double w, double h, {int rate = 44100}) {
    final n = rate * windowMs ~/ 1000;
    if (l.length < 2 * n || w <= 0) return const [];
    final mid = XY.smooth(Float32List.fromList([for (var i = 0; i < l.length; i++) (l[i] + r[i]) / 2]), rate);
    var start = 0;
    for (var i = 0; i < n; i++) {                                     // the trigger: the first rising zero crossing
      if (mid[i] < 0 && mid[i + 1] >= 0) {
        start = i + 1;
        break;
      }
    }
    var peak = 0.0;
    for (var i = start; i < start + n; i++) {
      peak = math.max(peak, mid[i].abs());
    }
    final half = h / 2;
    final t = 0.9 * half / math.max(peak, 0.02);                      // the gain that fits; quiet sound isn't raised
    _g = _g == 0 ? t : _g + (t - _g) * (t < _g ? 0.5 : 0.08);
    final g = math.min(_g, t);
    final cols = math.max(2, (w / 1.5).ceil());
    return [
      for (var c = 0; c < cols; c++)
        () {
          final from = start + c * n ~/ cols, to = math.max(from + 1, start + (c + 1) * n ~/ cols);
          var s = 0.0;
          for (var i = from; i < to; i++) {
            s += mid[i];
          }
          return Offset(w * c / (cols - 1), half - (s / (to - from) * g).clamp(-half, half));
        }(),
    ];
  }
}
