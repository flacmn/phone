/// The dot-matrix "mn" from the flacmn logo, drawn as dots that light up: flacmn's own way of showing that something
/// is on its way (owner, 2026-10-28), in place of Android's spinning circle and bar. Without a [MnDots.progress] the
/// dots light up one by one as on desktop flacmn until the work is done; with one they light in the same order as it
/// grows.
library;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'theme.dart';

/// The mn's dots on its 14 x 6 grid (column, row), read from assets/flacmn-charcoal.svg.
const mnDots = [
  (0, 0), (0, 1), (0, 2), (0, 3), (0, 4), (0, 5), (1, 1), (1, 2), (1, 3), (1, 4), (1, 5), (2, 0), (2, 1), (3, 0),
  (3, 1), (3, 2), (3, 3), (3, 4), (3, 5), (4, 0), (4, 1), (4, 2), (4, 3), (4, 4), (4, 5), (5, 0), (5, 1), (6, 0),
  (6, 1), (6, 2), (6, 3), (6, 4), (6, 5), (7, 1), (7, 2), (7, 3), (7, 4), (7, 5), (9, 0), (9, 1), (9, 2), (9, 3),
  (9, 4), (9, 5), (10, 1), (10, 2), (10, 3), (10, 4), (10, 5), (11, 0), (11, 1), (12, 0), (12, 1), (12, 2), (12, 3),
  (12, 4), (12, 5), (13, 1), (13, 2), (13, 3), (13, 4), (13, 5),
];
const _cols = 14, _rows = 6;

class MnDots extends StatefulWidget {
  const MnDots({super.key, this.progress, this.width = 42, this.colour = ink, this.label});

  /// 0 to 1 lights that share of the columns; null runs the wave.
  final double? progress;
  final double width;
  final Color colour;
  final String? label;

  @override
  State<MnDots> createState() => _MnDotsState();
}

class _MnDotsState extends State<MnDots> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker((t) => setState(() => _t = t.inMicroseconds / 1e6));
  double _t = 0;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(MnDots old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    final run = widget.progress == null;         // the ticker itself stops while the screen is hidden (TickerMode)
    if (run && !_ticker.isActive) _ticker.start();
    if (!run && _ticker.isActive) _ticker.stop();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return Semantics(
      label: widget.label,
      value: widget.progress == null ? null : '${(widget.progress!.clamp(0, 1) * 100).round()}%',
      // drawn again every frame while it runs: on a layer of its own, so the wash under it isn't painted again too
      child: RepaintBoundary(child: CustomPaint(
        size: Size(widget.width, widget.width * _rows / _cols),
        painter: _Dots(progress: widget.progress, t: still ? _cycle * 0.8 : _t, colour: widget.colour),
      )),
    );
  }
}

// Desktop flacmn's loading animation (iaflac gui/static/logo-loading.svg; owner, 2026-10-29: "match the desktop app:
// the dots lighting up one by one"): every 4.2 s the dots switch on one at a time and stay lit, the m and then the n,
// each column from the bottom up, 1.2% of the cycle apart and 1.5% to come on (eased out); all hold to 90%, then dim
// together by 96% and it starts again. Unlit dots are the colour at 22%.
const _cycle = 4.2, _dim = 0.22, _first = 0.02, _step = 0.011966, _rise = 0.015, _hold = 0.90, _fade = 0.96;
final _order = [...mnDots]..sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : b.$2 - a.$2);

double _litAt(double f, int k) {
  final on = _first + k * _step;
  if (f < on) return 0;
  if (f < on + _rise) return Curves.easeOut.transform((f - on) / _rise);
  if (f < _hold) return 1;
  if (f < _fade) return 1 - (f - _hold) / (_fade - _hold);
  return 0;
}

class _Dots extends CustomPainter {
  _Dots({required this.progress, required this.t, required this.colour});
  final double? progress, t;
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    final pitch = size.width / _cols, r = pitch * 0.45;     // the logo's dots are 0.9 of their spacing
    final paint = Paint();
    final f = progress == null ? (t! / _cycle) % 1 : 0.0;
    for (final (k, (c, row)) in _order.indexed) {
      final double lit;
      if (progress != null) {
        // the dots light one by one in the same order as the share grows, the next one part way
        lit = (progress!.clamp(0.0, 1.0) * _order.length - k).clamp(0.0, 1.0);
      } else {
        lit = _litAt(f, k);
      }
      paint.color = colour.withValues(alpha: _dim + (1 - _dim) * lit);
      canvas.drawCircle(Offset((c + 0.5) * pitch, (row + 0.5) * pitch), r, paint);
    }
  }

  @override
  bool shouldRepaint(_Dots old) => old.progress != progress || old.t != t || old.colour != colour;
}

/// One of the logo's dot-matrix letters, all lit: 'm' (its first 8 columns) or 'n' (its last 5), [height] tall (the
/// grid's 6 rows), as wide as its columns. Home's Albums and Settings draw their m and n with it (owner, 2026-12-03).
class DotLetter extends StatelessWidget {
  const DotLetter(this.letter, {super.key, required this.height, this.colour = ink});
  final String letter;
  final double height;
  final Color colour;

  static List<(int, int)> dotsOf(String letter) => letter == 'm'
      ? [for (final d in mnDots) if (d.$1 <= 7) d]
      : [for (final d in mnDots) if (d.$1 >= 9) (d.$1 - 9, d.$2)];

  static int colsOf(String letter) => letter == 'm' ? 8 : 5;

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size(height / _rows * colsOf(letter), height),
        painter: _Letter(dotsOf(letter), colour),
      );
}

class _Letter extends CustomPainter {
  _Letter(this.dots, this.colour);
  final List<(int, int)> dots;
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    final pitch = size.height / _rows, paint = Paint()..color = colour;
    for (final (c, row) in dots) {
      canvas.drawCircle(Offset((c + 0.5) * pitch, (row + 0.5) * pitch), pitch * 0.45, paint);
    }
  }

  @override
  bool shouldRepaint(_Letter old) => old.colour != colour || old.dots != dots;
}

/// How long the wave takes to light every dot, left to right, from all dim: one cycle's fill.
final mnFillTime = Duration(milliseconds: ((_first + (_order.length - 1) * _step + _rise) * _cycle * 1000).round() + 150);

/// Pull down to read again, with the mn filling in as it's pulled and its wave running while [onRefresh] works; the
/// list keeps iOS's bounce. Replaces Material's RefreshIndicator. Let go, the wave runs at least once all the way
/// across, every dot lit left to right, before it closes, even when the reading was done sooner, so it's seen that
/// the library was looked at again (owner, 2026-11-10).
class PullToRefresh extends StatefulWidget {
  const PullToRefresh({super.key, required this.onRefresh, required this.child, this.colour});
  final Future<void> Function() onRefresh;
  final Widget child;
  final Color? colour;          // the dots: the page's ink (charcoal read 1.0:1 on a charcoal wash: audit 2026-12-01, P7)

  @override
  State<PullToRefresh> createState() => _PullToRefreshState();
}

class _PullToRefreshState extends State<PullToRefresh> {
  static const _far = 72.0, _band = 52.0;   // pulled this far starts it; the band the dots run in meanwhile
  double _pull = 0;
  bool _busy = false;

  Future<void> _go() async {
    setState(() => _busy = true);
    try {
      await Future.wait([widget.onRefresh(), Future<void>.delayed(mnFillTime)]);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool _on(ScrollNotification n) {
    if (n.depth != 0) return false;
    final over = n.metrics.minScrollExtent - n.metrics.pixels + (n is OverscrollNotification && n.overscroll < 0 ? -n.overscroll : 0);
    final dragging = switch (n) {
      ScrollUpdateNotification(:final dragDetails) => dragDetails != null,
      OverscrollNotification(:final dragDetails) => dragDetails != null,
      ScrollStartNotification() => true,
      _ => false,
    };
    if (!_busy && _pull >= _far && !dragging) {
      _go();
    }
    final next = dragging || n is ScrollUpdateNotification ? over.clamp(0.0, 200.0) : 0.0;
    if (next != _pull) setState(() => _pull = next);
    return false;
  }

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollNotification>(
        onNotification: _on,
        child: ScrollConfiguration(
          // the bounce lets a short list be pulled too, on every platform
          behavior: ScrollConfiguration.of(context)
              .copyWith(physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics())),
          child: Stack(children: [
            AnimatedPadding(
              duration: const Duration(milliseconds: 200), curve: Curves.easeOut,
              padding: EdgeInsets.only(top: _busy ? _band : 0),
              child: widget.child,
            ),
            if (_busy || _pull > 4)
              Positioned(
                // below the status bar when the list runs up under it
                top: MediaQuery.paddingOf(context).top, left: 0, right: 0, height: _busy ? _band : _pull,
                child: IgnorePointer(child: Center(child: MnDots(
                    colour: widget.colour ?? ink,
                    progress: _busy ? null : (_pull / _far).clamp(0.0, 1.0),
                    label: _busy ? 'Reading again' : 'Pull to read again'))),
              ),
          ]),
        ),
      );
}
