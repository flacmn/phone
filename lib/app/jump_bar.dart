// A slider down the right edge of a long list (to scroll through A to Z): dragged, the list follows it and a square by the finger says where it is (the letter in A to Z, the
// decade in Year …).

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'theme.dart';

/// [builder]'s scroll view (given the controller to scroll with) with a slider down its right edge. [label] names the
/// thing at a place in the list ([count] of them, in order), shown while the slider is held; null shows none. The
/// slider is only there when the list is more than about two screens long.
class JumpBar extends StatefulWidget {
  const JumpBar({
    super.key,
    required this.count,
    required this.builder,
    this.label,
    this.colour = ink,
    this.top = 0,
    this.bottom = 0,
  });
  final int count;
  final Widget Function(ScrollController controller) builder;
  final String? Function(int i)? label;
  final Color colour;
  final double top, bottom; // kept clear above and below the slider (the list's own padding)

  /// The slider's width, from the right edge: the cards' own margin is 16, so it takes little of the last one.
  static const width = 22.0;
  static const thumb = 44.0; // the thumb's length: a finger's width

  @override
  State<JumpBar> createState() => _JumpBarState();
}

class _JumpBarState extends State<JumpBar> {
  final _ctl = ScrollController();
  double? _held; // where the slider is held, 0 to 1, while it is
  String? _said; // the label shown, for a tick each time it changes
  bool _long = false; // long enough for a slider

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  bool _measure(ScrollMetricsNotification n) {
    if (n.depth != 0) return false;
    final long = n.metrics.maxScrollExtent > n.metrics.viewportDimension * 1.5;
    if (long != _long) {
      // after this frame: the notification comes during layout
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _long = long);
      });
    }
    return false;
  }

  /// Where the list is, 0 to 1.
  double get _at {
    if (_ctl.positions.length != 1) return 0;
    final p = _ctl.position;
    return p.maxScrollExtent <= 0 ? 0 : (p.pixels / p.maxScrollExtent).clamp(0.0, 1.0);
  }

  void _hold(double y, double track) {
    final f = ((y - JumpBar.thumb / 2) / (track - JumpBar.thumb)).clamp(0.0, 1.0);
    if (_ctl.positions.length != 1) return;
    _ctl.jumpTo(f * _ctl.position.maxScrollExtent);
    final said = widget.count == 0 ? null : widget.label?.call((f * (widget.count - 1)).round());
    if (said != _said && said != null) HapticFeedback.selectionClick();
    setState(() {
      _held = f;
      _said = said;
    });
  }

  void _let() => setState(() {
    _held = null;
    _said = null;
  });

  @override
  Widget build(BuildContext context) {
    final list = NotificationListener<ScrollMetricsNotification>(onNotification: _measure, child: widget.builder(_ctl));
    // the list always in the same place in the tree, so it keeps its place when the slider comes or goes
    return LayoutBuilder(
      builder: (context, box) {
        final track = box.maxHeight - widget.top - widget.bottom;
        final on = _long && widget.count >= 2 && track >= JumpBar.thumb * 3;
        return Stack(
          children: [
            list,
            if (on)
              Positioned(
                top: widget.top,
                bottom: widget.bottom,
                right: 0,
                width: JumpBar.width,
                // a screen reader scrolls the list itself
                child: ExcludeSemantics(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onVerticalDragStart: (d) => _hold(d.localPosition.dy, track),
                    onVerticalDragUpdate: (d) => _hold(d.localPosition.dy, track),
                    onVerticalDragEnd: (_) => _let(),
                    onVerticalDragCancel: _let,
                    child: ListenableBuilder(
                      listenable: _ctl,
                      builder: (context, _) {
                        final f = _held ?? _at;
                        return Stack(
                          children: [
                            Positioned(
                              top: f * (track - JumpBar.thumb),
                              right: 6,
                              width: _held != null ? 6 : 4,
                              height: JumpBar.thumb,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: widget.colour.withValues(alpha: _held != null ? 0.85 : 0.3),
                                  borderRadius: BorderRadius.circular(3),
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
            if (on && _held != null && _said != null)
              Positioned(
                top: widget.top + _held! * (track - JumpBar.thumb) + JumpBar.thumb / 2 - 32,
                right: JumpBar.width + 12,
                child: IgnorePointer(
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 64, minHeight: 64),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    alignment: Alignment.center,
                    color: widget.colour,
                    child: Text(
                      _said!,
                      maxLines: 1,
                      textScaler: TextScaler.noScaling,
                      style: TextStyle(
                        fontSize: _said!.length <= 2 ? 30 : 18,
                        fontWeight: FontWeight.w700,
                        color: widget.colour.computeLuminance() > 0.5 ? ink : scr,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
