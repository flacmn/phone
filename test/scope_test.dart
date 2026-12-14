import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flacmn/audio/scope.dart';
import 'package:flutter_test/flutter_test.dart';

Float32List sine(double hz, int frames, {int rate = 48000, double phase = 0}) =>
    Float32List.fromList([for (var i = 0; i < frames; i++) math.sin(2 * math.pi * hz * i / rate + phase) * 0.5]);

Float32List interleave(Float32List l, Float32List r) =>
    Float32List.fromList([for (var i = 0; i < l.length; i++) ...[l[i], r[i]]]);

void main() {
  test('trace colour: the album colour at 40% lightness', () {
    expect(traceColour('#ff0000'), const Color(0xFFCC0000));
    final grey = traceColour('#808080');                                 // no hue: saturation raised to 45%
    expect(grey, isNot(const Color(0xFF666666)));
  });

  test('XY of a tone stays inside the screen', () {
    final xy = XY();
    final l = sine(220, 2048), r = sine(220, 2048, phase: 0.3);
    late List<Offset> pts;
    for (var i = 0; i < 20; i++) {
      pts = xy.points(l, r, 480, 320, rate: 48000);
    }
    for (final p in pts) {
      expect(p.dx, inInclusiveRange(0, 480));
      expect(p.dy, inInclusiveRange(0, 320));
    }
  });

  test('one gain keeps the shape whatever the box; the glow keeps 100 ms', () {
    final l = sine(220, 2048), r = sine(330, 2048, phase: 0.4);
    double aspect(double w, double h) {
      final xy = XY();
      late List<Offset> pts;
      for (var i = 0; i < 20; i++) {
        pts = xy.points(l, r, w, h, rate: 48000, now: Duration(milliseconds: 16 * i));
      }
      double span(double Function(Offset) f) => pts.map(f).reduce(math.max) - pts.map(f).reduce(math.min);
      return span((p) => p.dx) / span((p) => p.dy);
    }
    final square = aspect(480, 480), wide = aspect(960, 240);
    // per-axis gains would stretch it to the box (4x); one gain leaves only the log curve's widening (as on desktop)
    expect(wide / square, inInclusiveRange(0.8, 2.5));

    final xy = XY();
    for (var i = 0; i < 20; i++) {
      xy.points(l, r, 480, 480, rate: 48000, now: Duration(milliseconds: 16 * i));
    }
    expect(xy.glow, isNotEmpty);
    expect(xy.glow.every((f) => const Duration(milliseconds: 16 * 19) - f.$1 < const Duration(milliseconds: 100)),
        isTrue);
  });

  test('the smoothing keeps a tone whole and turns the treble down, not off', () {
    double peak(Float32List a) => a.sublist(200, a.length - 200).map((v) => v.abs()).reduce(math.max);
    expect(peak(XY.smooth(sine(200, 4800), 48000)), greaterThan(0.45));     // 200 Hz at 0.5: kept
    expect(peak(XY.smooth(sine(8000, 4800), 48000)), inInclusiveRange(0.15, 0.2));   // 8 kHz at 0.5: about a third
  });

  test('the buffer plays blocks out smoothly, one block behind', () {
    final b = ScopeBuffer();
    final block = interleave(sine(100, 4800), sine(100, 4800));         // 100 ms at 48 kHz, as iOS sends
    var t = Duration.zero;
    b.add(block, 48000, t);
    b.tick(t);
    final starts = <double>[];
    for (var f = 0; f < 6; f++) {                                       // 60 fps for 100 ms
      t += const Duration(microseconds: 16667);
      b.tick(t);
      starts.add(b.latest(256).$1.first);
    }
    expect(starts.toSet(), hasLength(starts.length));                   // the trace moves every frame
    expect(b.level, greaterThan(0.5));
    t += const Duration(seconds: 1);                                    // no more audio: paused
    for (var f = 0; f < 30; f++) {
      b.tick(t += const Duration(milliseconds: 16));
    }
    expect(b.level, lessThan(0.01));
  });
}
