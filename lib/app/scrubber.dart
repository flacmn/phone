/// Now playing's scrubber: the song's waveform across the whole width, the part played in the album's colour
/// ([scopeColour]) and the rest the UI's light grey. Drag along it and let go to play from there; a tap does nothing,
/// so a stray touch can't jump the song. No dot: the edge of the coloured part marks the place.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../audio/waveform.dart';
import 'collection.dart';
import 'theme.dart';

class Scrubber extends StatefulWidget {
  const Scrubber({
    super.key,
    required this.c,
    required this.path,
    required this.colour,
    required this.position,
    required this.duration,
    this.playing = false,
    this.rest = line,
    this.times = ink3,
    this.picked = ink,
  });
  final Collection c;
  final String path; // the song playing
  final Color colour; // the album's
  final Color rest,
      times,
      picked; // the part still to play, the times, and the times while picking (on a wash: its ink)
  final double position, duration;
  final bool playing;

  @override
  State<Scrubber> createState() => _ScrubberState();
}

class _ScrubberState extends State<Scrubber> with TickerProviderStateMixin {
  static const _height = 44.0;
  late final _grow = AnimationController(vsync: this, duration: const Duration(milliseconds: 400));
  Float32List? _shape; // the song's waveform, once read
  bool _loading = false; // ...being read
  Duration _asked = Duration.zero; // when it was last asked for, on the collection's clock
  double _width = 1;
  bool _held = false; // this touch picks a place
  bool _moved = false; // ...and has moved far enough to be a drag, not a tap
  double _downX = 0;
  double? _choice; // the place being picked, seconds
  double? _pending; // the place picked, until the engine says it's there
  Duration _posAt = Duration.zero; // when [Scrubber.position] last changed, on the collection's clock
  Timer? _settle;
  late final Ticker _ticker = createTicker((_) {
    // the played part's edge moves every screen frame
    _frame.value++;
    if (!widget.playing) _ticker.stop(); // paused: nothing moves
  });
  final _frame = ValueNotifier<int>(0);

  @override
  void initState() {
    super.initState();
    _posAt = widget.c.clock.elapsed;
    _load();
    _ticker.start();
  }

  @override
  void didUpdateWidget(Scrubber old) {
    super.didUpdateWidget(old);
    if (old.position != widget.position) _posAt = widget.c.clock.elapsed;
    if (old.path != widget.path) {
      _reset();
      _load();
    } else if (_shape == null && !_loading && widget.c.clock.elapsed - _asked > const Duration(seconds: 2)) {
      _load(); // not there last time (a streamed song whose fetch broke off): ask again
    }
    if (_pending != null && (widget.position - _pending!).abs() < 1.5) _pending = null;
    if (widget.playing && !_ticker.isActive) _ticker.start();
  }

  @override
  void dispose() {
    _settle?.cancel();
    _ticker.dispose();
    _frame.dispose();
    _grow.dispose();
    super.dispose();
  }

  void _load() {
    final path = widget.path;
    _shape = null;
    _grow.value = 0;
    _loading = true;
    _asked = widget.c.clock.elapsed;
    widget.c.waveform(path).then((s) {
      if (!mounted || widget.path != path) return;
      _loading = false;
      _asked = widget.c.clock.elapsed;
      if (s == null) return;
      setState(() => _shape = s);
      _grow.forward();
    });
  }

  void _reset() {
    _settle?.cancel();
    _held = false;
    _choice = _pending = null;
  }

  double get _shown => (_choice ?? _pending ?? widget.position).clamp(0, widget.duration);

  /// Where the song is now, for drawing every frame: the engine says a few times a second, so while it plays the time
  /// since is added (up to half a second), and the edge of the played part glides rather than stepping.
  double _now() {
    final p = _choice ?? _pending;
    if (p != null || !widget.playing) return _shown;
    final since = (widget.c.clock.elapsed - _posAt).inMicroseconds / 1e6;
    return (widget.position + math.min(0.5, since)).clamp(0, widget.duration);
  }

  double _at(double x) => (x / _width).clamp(0.0, 1.0) * widget.duration;

  void _down(DragDownDetails d) {
    _held = widget.duration > 0;
    _moved = false;
    _downX = d.localPosition.dx;
  }

  /// The drag is the only gesture here, so it has the touch from the start: it counts once the finger has moved past
  /// the touch slop, and a tap never moves the song.
  void _drag(Offset at) {
    if (!_held || (!_moved && (at.dx - _downX).abs() < kTouchSlop)) return;
    _moved = true;
    setState(() => _choice = _at(at.dx));
  }

  /// A touch that came to nothing (a tap, or a gesture elsewhere took it): the song stays where it was.
  void _cancel() {
    _choice = null;
    _relax();
  }

  void _choose() {
    final v = _choice;
    setState(() {
      _held = false;
      _choice = null;
      _pending = v;
    });
    if (v != null) {
      widget.c.seek(v);
      _settle?.cancel();
      _settle = Timer(const Duration(seconds: 2), () {
        // the engine went elsewhere: follow it again
        if (mounted) setState(() => _pending = null);
      });
    }
  }

  void _relax() {
    if (!mounted) return;
    setState(() => _held = false);
  }

  void _nudge(double by) => widget.c.seek((widget.position + by).clamp(0, widget.duration));

  @override
  Widget build(BuildContext context) {
    final pos = _shown, dur = widget.duration;
    final picking = _choice != null;
    final time = TextStyles.label.copyWith(color: picking ? widget.picked : widget.times);
    return Column(
      children: [
        Semantics(
          slider: true,
          label: 'Position',
          value: '${fmtTime(pos)} of ${fmtTime(dur)}',
          increasedValue: fmtTime((pos + 10).clamp(0, dur)),
          decreasedValue: fmtTime((pos - 10).clamp(0, dur)),
          onIncrease: dur > 0 ? () => _nudge(10) : null,
          onDecrease: dur > 0 ? () => _nudge(-10) : null,
          child: LayoutBuilder(
            builder: (context, box) {
              _width = box.maxWidth;
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragDown: _down,
                onHorizontalDragStart: (d) => _drag(d.localPosition),
                onHorizontalDragUpdate: (d) => _drag(d.localPosition),
                onHorizontalDragEnd: (_) {
                  if (_held) _choice == null ? _cancel() : _choose();
                },
                onHorizontalDragCancel: _cancel,
                // drawn every frame while playing: on a layer of its own, so Now playing's wash isn't painted again too
                child: RepaintBoundary(
                  child: CustomPaint(
                    size: Size(box.maxWidth, _height),
                    painter: _WavePainter(
                      shape: _shape,
                      played: () => dur > 0 ? _now() / dur : 0,
                      colour: widget.colour,
                      rest: widget.rest,
                      frame: _frame,
                      grow: _grow,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: ExcludeSemantics(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(fmtTime(pos), style: time),
                Text('−${fmtTime(dur - pos)}', style: time),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

const _bar = 2.5, _gap = 1.5, _line = 1.5; // a waveform bar's width and the gap after it; a bar's least half-height

/// The song's waveform as bars from edge to edge, centred, each at [rise] (0 to 1) of its height: at 0 they're a
/// dashed line. The tallest leaves 4 px above and below.
Path _bars(Size size, Float32List? shape, double rise) {
  final w = size.width, mid = size.height / 2, top = mid - 4;
  final path = Path();
  final n = ((w + _gap) / (_bar + _gap)).floor();
  if (n <= 0) return path;
  final step = n > 1 ? (w - _bar) / (n - 1) : 0.0;
  final bars = shape == null ? null : waveBars(shape, n);
  for (var i = 0; i < n; i++) {
    final v = bars == null ? 0.0 : bars[i];
    final hh = _line + (v * top - _line).clamp(0.0, top) * rise;
    path.addRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(i * step, mid - hh, _bar, 2 * hh), const Radius.circular(_bar / 2)),
    );
  }
  return path;
}

class _WavePainter extends CustomPainter {
  _WavePainter({
    required this.shape,
    required this.played,
    required this.colour,
    required this.rest,
    required Listenable frame,
    required this.grow,
  }) : super(repaint: Listenable.merge([frame, grow]));
  final Float32List? shape;
  final double Function() played; // 0 to 1, read as each frame is drawn
  final Color colour, rest;
  final Animation<double> grow; // the waveform rises out of a dashed line once it's read

  Path? _path; // the bars, kept from frame to frame: only the played part's edge moves
  (Size, double)? _pathFor;

  @override
  void paint(Canvas canvas, Size size) {
    final rise = Curves.easeOut.transform(grow.value);
    if (_pathFor != (size, rise)) {
      _path = _bars(size, shape, rise);
      _pathFor = (size, rise);
    }
    final bars = _path!;
    final x = size.width * played().clamp(0.0, 1.0);
    _split(canvas, size, x, colour, (c) => canvas.drawPath(bars, Paint()..color = c), rest: rest);
  }

  @override
  bool shouldRepaint(_WavePainter old) => old.shape != shape || old.colour != colour || old.rest != rest;
}

/// What [draw] draws, solid up to [x] (where the song is) and the UI's light grey after it, not a paler album colour.
/// The grey is opaque, so the parts don't darken where they overlap.
void _split(Canvas canvas, Size size, double x, Color colour, void Function(Color) draw, {Color rest = line}) {
  draw(rest);
  canvas
    ..save()
    ..clipRect(Rect.fromLTRB(-2, 0, x, size.height));
  draw(colour);
  canvas.restore();
}

/// The song playing, condensed for the playing bar: its waveform in a short strip, played in the
/// album's colour and the rest light grey, following the engine's reports. Shows nothing until the shape is read.
class MiniWave extends StatelessWidget {
  const MiniWave({
    super.key,
    required this.c,
    required this.path,
    required this.colour,
    this.width = 96,
    this.rest = line,
  });
  final Collection c;
  final String path;
  final Color colour, rest; // played, and still to play
  final double width;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: FutureBuilder<Float32List?>(
      future: c.waveform(path),
      builder: (context, snap) => SizedBox(
        width: width,
        height: 28,
        child: snap.data == null
            ? null
            : CustomPaint(
                painter: _MiniPainter(
                  shape: snap.data!,
                  colour: colour,
                  rest: rest,
                  played: c.engine.duration > 0 ? c.engine.position / c.engine.duration : 0,
                ),
              ),
      ),
    ),
  );
}

class _MiniPainter extends CustomPainter {
  _MiniPainter({required this.shape, required this.played, required this.colour, required this.rest});
  final Float32List shape;
  final double played;
  final Color colour, rest;

  @override
  void paint(Canvas canvas, Size size) {
    final bars = _bars(size, shape, 1);
    _split(
      canvas,
      size,
      size.width * played.clamp(0.0, 1.0),
      colour,
      (c) => canvas.drawPath(bars, Paint()..color = c),
      rest: rest,
    );
  }

  @override
  bool shouldRepaint(_MiniPainter old) =>
      old.shape != shape || old.played != played || old.colour != colour || old.rest != rest;
}
