/// The live oscilloscope as an XY figure, redrawn every screen frame. It matches desktop flacmn's XY view (scope.js in
/// iaflac): the same maths ([XY]), the colour picked from the album's cover, the older part of the trace fading like
/// phosphor so the newest line reads clearly, one gain for both axes with the radius on a log curve, the last 100 ms
/// of frames fading behind the newest (afterglow), and a 4.5 pt line. The box is the whole page (the owner's choice): each
/// axis fills its box, so the figure stands taller than desktop's, whose box is 2:1.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../audio/scope.dart';
import '../library/labels.dart';
import '../library/library.dart';
import 'collection.dart';
import 'theme.dart';

/// The trace's phosphor: how strong a part of the line is, from 0 (oldest) to 1 (newest). Desktop uses 0.15 + 0.85 x²;
/// the phone's older parts lighten much faster (x⁴, from 0.04; the owner's choice, 2026-10-21).
double phosphor(double x) => 0.04 + 0.96 * x * x * x * x;

/// How the afterglow fades: an earlier frame starts at this strength and falls by e every [glowFadeMs]. Desktop
/// starts at 0.45 and falls every 40 ms; the phone's fades much faster (the owner's choice, 2026-10-21).
const glowStart = 0.25, glowFadeMs = 12.0;

/// An album's scope colour: the one chosen for it on the computer (sent with it: labels.dart), else the one picked
/// from its cover, or charcoal when there's no cover to pick from, as desktop flacmn does (owner, 2026-11-18: no
/// flacmn blue).
Color scopeColour(Album a) {
  final t = albumTrace(a.dir, a.trace);
  return t.isNotEmpty ? hexColour(t) : noCoverTrace;
}

/// An album with no colour (no cover to pick one from): off-white in light mode, charcoal in dark mode, as the system
/// is set (owner, 2026-11-16; flacmn blue until then), as desktop flacmn does.
Color get noCoverTrace =>
    WidgetsBinding.instance.platformDispatcher.platformBrightness == Brightness.dark ? ink : scr;

class ScopeView extends StatefulWidget {
  const ScopeView({super.key, required this.collection, required this.colour, this.stroke = 4.5, this.calm = false});
  final Collection collection;
  final Color colour;     // [scopeColour] of the album playing
  final double stroke;    // the line's width: thinner for the small one marking the song playing in an album
  /// A calmer line for a small scope (owner, 2026-10-27: "so it doesn't look so noisy", "it is flashing too much"):
  /// no afterglow, one solid colour with no fading along the line, and a new figure 20 times a second, the line easing
  /// towards it between ([_Ease]) rather than jumping. Its shape keeps the big scope's zigzags (owner, 2026-10-28:
  /// "too smooth" when cut at 300 Hz and eased over 100 ms).
  final bool calm;

  @override
  State<ScopeView> createState() => _ScopeViewState();
}

class _ScopeViewState extends State<ScopeView> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _frame = ValueNotifier<int>(0);
  final _xy = XY();
  late final _ease = widget.calm ? _Ease() : null;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((_) {
      widget.collection.scope.tick(widget.collection.clock.elapsed);
      _frame.value++;
    })..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _frame.dispose();
    super.dispose();
  }

  @override
  // drawn every frame: on a layer of its own, so the row or page it sits on (a watercolour wash) isn't painted again.
  // With Reduce Motion on, a still dot in its colour, as when paused (audit 2026-12-03, P2-1; brand §5.4: a still,
  // legible state under reduced motion)
  Widget build(BuildContext context) {
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      if (_ticker.isActive) _ticker.stop();
      return LayoutBuilder(builder: (context, box) {
        final d = math.min(9.0, box.biggest.shortestSide * 0.45);
        return Center(child: DecoratedBox(key: const ValueKey('scope-still'),
            decoration: BoxDecoration(color: widget.colour, shape: BoxShape.circle),
            child: SizedBox.square(dimension: d.isFinite ? d : 9)));
      });
    }
    if (!_ticker.isActive) _ticker.start();
    return RepaintBoundary(child: CustomPaint(
        painter: _ScopePainter(widget.collection.scope, _xy, widget.colour, widget.collection.clock, _frame, widget.stroke,
            glows: !widget.calm, ease: _ease),
        size: Size.infinite,
      ));
  }
}

class _ScopePainter extends CustomPainter {
  _ScopePainter(this.scope, this.xy, this.colour, this.clock, Listenable repaint, this.stroke,
      {this.glows = true, this.ease})
      : super(repaint: repaint);
  final _Ease? ease;
  final ScopeBuffer scope;
  final double stroke;
  final bool glows;       // the afterglow of earlier frames, and the line fading behind the beam
  final XY xy;
  final Color colour;
  final Stopwatch clock;

  @override
  void paint(Canvas canvas, Size size) {
    final (l, r) = scope.latest(2048);
    final now = clock.elapsed;
    final e = ease;
    final List<Offset> pts;
    if (e == null) {
      pts = xy.points(l, r, size.width, size.height, rate: scope.rate, now: glows ? now : null);
    } else {
      if (e.at == null || now - e.at! >= _Ease.every) {
        e.target = xy.points(l, r, size.width, size.height, rate: scope.rate);
        e.at = now;
      }
      pts = e.step();
    }
    if (pts.length < 2) return;
    for (final (at, glow) in xy.glow) {         // afterglow: earlier frames, fading as they age
      _trace(canvas, glow, glowStart * math.exp(-(now - at).inMicroseconds / 1000 / glowFadeMs));
    }
    _trace(canvas, pts, 1);
  }

  void _trace(Canvas canvas, List<Offset> pts, double mul) {
    const parts = 6;                             // oldest to newest, each brighter: the phosphor fades behind the beam
    final per = (pts.length / parts).ceil();
    for (var part = 0; part < parts; part++) {
      final from = part * per, to = ((part + 1) * per).clamp(0, pts.length - 1);
      if (from >= to) break;
      final path = Path()..moveTo(pts[from].dx, pts[from].dy);
      for (var i = from + 1; i <= to; i++) {
        path.lineTo(pts[i].dx, pts[i].dy);
      }
      canvas.drawPath(
          path,
          Paint()
            ..color = colour.withValues(alpha: glows ? mul * phosphor((part + 1) / parts) : 1)
            ..style = PaintingStyle.stroke
            ..strokeWidth = stroke
            ..strokeJoin = StrokeJoin.round
            ..strokeCap = StrokeCap.round
            ..isAntiAlias = true);
    }
  }

  @override
  bool shouldRepaint(_ScopePainter old) => old.colour != colour || old.stroke != stroke;
}

/// A small scope's line between figures: a new one every [every], and each screen frame the line moves a share of the
/// way towards it, so the shape flows instead of flashing.
class _Ease {
  static const every = Duration(milliseconds: 50);
  static const share = 0.5;
  Duration? at;                   // when [target] was taken
  List<Offset> target = const [];
  List<Offset> _shown = const [];

  List<Offset> step() {
    if (_shown.length != target.length) return _shown = target;
    return _shown = [for (var i = 0; i < target.length; i++) Offset.lerp(_shown[i], target[i], share)!];
  }
}
