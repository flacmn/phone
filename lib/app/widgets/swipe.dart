part of '../screens.dart';

/// Swipe a song or album right past about a third of the width to add it to the end of the queue, or left to play it
/// next. With [onRemove] (and no [onNext]), swiping left removes the row instead.
class _Swipe extends StatefulWidget {
  const _Swipe({super.key, required this.child, this.onQueue, this.onNext, this.onRemove, this.background = scr});
  final Widget child;
  final Color background; // the row's own colour (a band), under its press; transparent for a song on its album's wash
  final VoidCallback? onQueue, onNext, onRemove;

  @override
  State<_Swipe> createState() => _SwipeState();
}

class _SwipeState extends State<_Swipe> with TickerProviderStateMixin {
  static const swipeAt = 0.3;
  double _dx = 0, _from = 0, _w = 1;
  int _done = 0; // what the last swipe did (as [_zone]), shown while [_flash] runs
  late final AnimationController _back = AnimationController(vsync: this, duration: const Duration(milliseconds: 180))
    ..addListener(() => setState(() => _dx = _from * (1 - Curves.easeOut.transform(_back.value))));
  // the row charcoal with what was done, held then fading back: about a second in all
  late final AnimationController _flash = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100))
    ..addListener(() => setState(() {}));

  /// The colour, icon and label for a zone; [done] words them as having happened. Add to Queue and Play Next both
  /// charcoal.
  static (Color, Glyph, String) _look(int zone, {bool done = false}) => switch (zone) {
    2 => (ink, Glyph.playNext, done ? 'Playing Next' : 'Play Next'),
    -1 => (bad, Glyph.delete, 'Remove'),
    _ => (ink, Glyph.addToQueue, done ? 'Added to Queue' : 'Add to Queue'),
  };

  /// The band the row uncovers as it's dragged, in [colour] with the icon and label in [fg] at its [side].
  static Widget _band(Color colour, Glyph icon, String label, Color fg, Alignment side) => ColoredBox(
    color: colour,
    child: Align(
      alignment: side,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SpcIcon(icon, color: fg, size: 20),
            const SizedBox(width: 8),
            Text(
              label,
              style: TextStyle(color: fg, fontSize: 13, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    ),
  );

  /// 2: play next, 1: add to queue, -1: remove, 0: nothing.
  int _zone(double dx) => dx > _w * swipeAt
      ? (widget.onQueue != null ? 1 : 0)
      : dx < -_w * swipeAt
      ? (widget.onNext != null
            ? 2
            : widget.onRemove != null
            ? -1
            : 0)
      : 0;

  @override
  void dispose() {
    _back.dispose();
    _flash.dispose();
    super.dispose();
  }

  void _drag(DragUpdateDetails d) {
    final left = widget.onNext != null || widget.onRemove != null;
    final next = (_dx + d.delta.dx).clamp(left ? -_w : 0.0, widget.onQueue != null ? _w : 0.0);
    if (_zone(next) != _zone(_dx) && _zone(next) != 0) HapticFeedback.selectionClick();
    _back.stop();
    setState(() => _dx = next);
  }

  void _end(DragEndDetails _) {
    final zone = _zone(_dx);
    if (zone == -1) {
      setState(() => _dx = 0);
      widget.onRemove!();
      return;
    }
    if (zone == 2) widget.onNext!();
    if (zone == 1) widget.onQueue!();
    if (zone > 0) {
      // the whole row turns charcoal and says what happened
      _done = zone;
      _flash.forward(from: 0);
      SemanticsService.sendAnnouncement(View.of(context), _look(zone, done: true).$3, TextDirection.ltr);
    }
    _from = _dx;
    // with Reduce Motion on the row is back in place at once, not sliding
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      setState(() => _dx = 0);
    } else {
      _back.forward(from: 0);
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      _w = box.maxWidth;
      final zone = _zone(_dx);
      final (colour, icon, label) = zone != 0
          ? _look(zone)
          : _dx > 0
          ? _look(1)
          : widget.onNext != null
          ? _look(2)
          : (line, Glyph.delete, 'Remove');
      // short of the third, the words are fainter; past it, full (and a tick of the haptics)
      final fg = zone == 0 ? inkOn(colour).withValues(alpha: 0.7) : inkOn(colour); // 0.7: 4.8:1 on Remove's grey
      void act(int zone) {
        if (zone == 1) widget.onQueue!();
        if (zone == 2) widget.onNext!();
        if (zone == -1) widget.onRemove!();
        SemanticsService.sendAnnouncement(View.of(context), _look(zone, done: true).$3, TextDirection.ltr);
      }

      // held full for the first half, then fading back to the row
      final lit = _flash.isAnimating ? 1 - Curves.easeIn.transform(((_flash.value - 0.55) / 0.45).clamp(0, 1)) : 0.0;
      // a screen reader can't swipe a row: the swipes are its actions too (VoiceOver's rotor, TalkBack's menu)
      return Semantics(
        customSemanticsActions: {
          if (widget.onQueue != null) const CustomSemanticsAction(label: 'Add to Queue'): () => act(1),
          if (widget.onNext != null) const CustomSemanticsAction(label: 'Play Next'): () => act(2),
          if (widget.onNext == null && widget.onRemove != null)
            const CustomSemanticsAction(label: 'Remove'): () => act(-1),
        },
        child: RawGestureDetector(
          gestures: {
            _AwayFromEdge: GestureRecognizerFactoryWithHandlers<_AwayFromEdge>(
              _AwayFromEdge.new,
              (r) => r
                ..onUpdate = _drag
                ..onEnd = _end
                ..onCancel = () => _end(DragEndDetails()),
            ),
          },
          child: Stack(
            children: [
              // only the strip the row has moved off: a song on its album's wash is see-through, and the band showing
              // through it would turn the whole song stone white
              if (_dx != 0)
                Positioned.fill(
                  child: ClipRect(
                    clipper: _Uncovered(_dx),
                    child: _band(colour, icon, label, fg, _dx > 0 ? Alignment.centerLeft : Alignment.centerRight),
                  ),
                ),
              Transform.translate(
                offset: Offset(_dx, 0),
                child: Material(color: widget.background, child: widget.child),
              ),
              // what the swipe did: the whole row charcoal with the words in paper, for about a second
              if (lit > 0)
                Positioned.fill(
                  child: IgnorePointer(
                    child: Opacity(
                      opacity: lit,
                      child: Builder(
                        builder: (_) {
                          final (c, i, l) = _look(_done, done: true);
                          return ColoredBox(
                            key: const ValueKey('swipe-done'),
                            color: c,
                            child: Center(
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  SpcIcon(i, color: scr, size: 22),
                                  const SizedBox(width: 10),
                                  Flexible(
                                    child: Text(
                                      l,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(color: scr, fontSize: 17, fontWeight: FontWeight.w700),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

/// The part of a swiped row's box that the row has moved off: [dx] wide at the left (right swipe) or the right.
class _Uncovered extends CustomClipper<Rect> {
  _Uncovered(this.dx);
  final double dx;

  @override
  Rect getClip(Size size) => dx > 0
      ? Rect.fromLTWH(0, 0, math.min(dx, size.width), size.height)
      : Rect.fromLTWH(math.max(0, size.width + dx), 0, math.min(-dx, size.width), size.height);

  @override
  bool shouldReclip(_Uncovered old) => old.dx != dx;
}

/// A row's swipe, which leaves the screen's left edge to iOS's swipe back: a drag that starts there goes back a
/// screen rather than queueing.
class _AwayFromEdge extends HorizontalDragGestureRecognizer {
  _AwayFromEdge() : super();
  static const edge = 24.0;

  @override
  bool isPointerAllowed(PointerEvent event) => event.position.dx > edge && super.isPointerAllowed(event);
}

/// The swipe actions for [paths]: right queues, left plays next (or removes, with [onRemove]); the row turns charcoal
/// for a moment and says what happened. A first swipe retires the hint.
_Swipe _queueSwipe(
  BuildContext context,
  Collection c,
  List<String> paths,
  Widget child, {
  Key? key,
  VoidCallback? onRemove,
  Color background = scr,
}) => _Swipe(
  key: key,
  onRemove: onRemove,
  background: background,
  // the row says what was done; on the Deck a note says how many it hasn't got
  onQueue: () async {
    c.doneSwipeHint();
    final missing = await c.addToQueue(paths);
    if (missing > 0 && context.mounted) _note(context, _notOnDeck(c, missing));
  },
  onNext: onRemove != null
      ? null
      : () async {
          c.doneSwipeHint();
          final missing = await c.playNext(paths);
          if (missing > 0 && context.mounted) _note(context, _notOnDeck(c, missing));
        },
  child: child,
);
