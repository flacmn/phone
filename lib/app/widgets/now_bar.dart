part of '../screens.dart';

/// What's playing, under every screen but Now playing: tap to open it.
class NowBar extends StatelessWidget {
  const NowBar({super.key, required this.c});
  final Collection c;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) {
      final a = c.nowAlbum, t = c.nowTrack;
      if (a == null) return const SizedBox.shrink();
      // Down to the screen's bottom edge, with no empty strip under it. On a phone with rounded screen corners
      // (one with a home indicator) the cover and the play button sit as far in from the side as up from the
      // bottom, so the cover's diagonal points at the centre of the screen's rounded corner and its own corner
      // follows the curve.
      final m = NowBar.margin(context);
      const side = NowBar.side;
      // the colour of the screen it's on: an album's page gives
      // its wash, every other page is off-white paper with charcoal words, a thin line along its top either way
      final wash = _WashInk.washOf(context);
      final bg = wash ?? scr, on = wash == null ? ink : inkOn(wash), soft = wash == null ? ink2 : detailOn(wash);
      final edge = wash == null ? line : on.withValues(alpha: 0.14);
      // on Android the navigation bar, see-through over it, takes its icons in the bar's ink. Its words grow with
      // the text size only to 1.3x, as Home's rows do: beyond that the two lines outgrow the 56 pt bar
      // (the lists keep clear of its height) and the title is cut to a letter or two; Now playing has them in full
      return MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.3,
        child: AnnotatedRegion<SystemUiOverlayStyle>(
          value: _statusFor(on),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: bg,
              border: Border(top: BorderSide(color: edge)),
            ),
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: () => openNowPlaying(Navigator.of(context), c),
                child: Semantics(
                  button: true,
                  onTapHint: 'Open Now playing',
                  child: _SkipSwipe(
                    onNext: c.engine.index + 1 < c.queue.length ? c.next : null,
                    onBack: () => c.engine.index > 0 ? c.skipTo(c.engine.index - 1) : c.seek(0),
                    builder: (slide) => Padding(
                      padding: EdgeInsets.fromLTRB(m, 12, m, NowBar.foot(context)),
                      child: Row(
                        children: [
                          // the cover and the song follow the finger, and slide out and in on a skip
                          Expanded(
                            child: slide(
                              Row(
                                children: [
                                  CoverArt(c: c, album: a, size: side, semantics: false),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          t?.title ?? a.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontSize: 15, color: on, fontWeight: FontWeight.w700),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          a.artist,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontSize: 13, color: soft),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          // the song, condensed, where there's room for it beside the title
                          if (MediaQuery.sizeOf(context).width >= 360 && c.nowPath != null) ...[
                            const SizedBox(width: 12),
                            ListenableBuilder(
                              listenable: c.progress,
                              builder: (context, _) =>
                                  MiniWave(c: c, path: c.nowPath!, colour: on, rest: on.withValues(alpha: 0.25)),
                            ),
                          ],
                          const SizedBox(width: 12),
                          SizedBox.square(
                            // as wide as the cover, mirroring it in the other corner; no box drawn
                            dimension: side,
                            child: IconButton(
                              onPressed: c.toggle,
                              style: const ButtonStyle(
                                splashFactory: NoSplash.splashFactory, // no reaction on a press
                                overlayColor: WidgetStatePropertyAll(Colors.transparent),
                              ),
                              color: on,
                              iconSize: 36,
                              icon: c.waiting
                                  ? MnDots(width: 28, colour: on, label: 'Fetching the song')
                                  : SpcIcon(
                                      c.playing ? Glyph.pause : Glyph.play,
                                      semanticLabel: c.playing ? 'Pause' : 'Play',
                                    ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );

  static const side = 56.0; // the cover, and the play button mirroring it
  static double margin(BuildContext context) => MediaQuery.paddingOf(context).bottom > 0 ? 24.0 : 12.0;

  /// The room under the cover and the play button: the margin on the iPhone, where it clears the home indicator; on
  /// Android, whose navigation bar (48 dp of buttons, or the gesture handle) lies see-through over the bar, its height
  /// and 12 more, so the buttons don't sit on the song.
  static double foot(BuildContext context) =>
      _apple(context) ? margin(context) : math.max(margin(context), MediaQuery.paddingOf(context).bottom + 12);

  /// How tall the bar stands from the screen's bottom edge (0 with nothing playing).
  static double height(BuildContext context, Collection c) => c.nowAlbum == null ? 0 : 1 + 12 + side + foot(context);
}

/// A page with the playing bar floating over its foot: the page runs on under the bar (so it shows through, blurred),
/// and its lists keep clear of it through the bottom padding they're given.
class _UnderBar extends StatelessWidget {
  const _UnderBar({required this.c, required this.child});
  final Collection c;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) {
      final mq = MediaQuery.of(context), h = NowBar.height(context, c);
      return Stack(
        children: [
          Positioned.fill(
            child: MediaQuery(
              data: mq.copyWith(padding: mq.padding.copyWith(bottom: math.max(h, mq.padding.bottom))),
              child: child,
            ),
          ),
          Positioned(left: 0, right: 0, bottom: 0, child: NowBar(c: c)),
        ],
      );
    },
  );
}

/// The playing bar's swipe: left for the next song, right for the one before. The cover and the
/// song follow the finger all the way, fading as they go; past a third of the way (or flicked) they slide off, the
/// song changes, and the new one slides in from the other side; short of that they spring back. A swipe from the
/// screen's left edge is left to iOS's swipe back, and a tap still opens Now playing. VoiceOver gets Next and
/// Previous as actions.
class _SkipSwipe extends StatefulWidget {
  const _SkipSwipe({required this.onNext, required this.onBack, required this.builder});
  final VoidCallback? onNext;
  final VoidCallback onBack;
  final Widget Function(Widget Function(Widget child) slide) builder;

  @override
  State<_SkipSwipe> createState() => _SkipSwipeState();
}

class _SkipSwipeState extends State<_SkipSwipe> with SingleTickerProviderStateMixin {
  late final _x = AnimationController.unbounded(vsync: this); // how far the song has moved, in points
  double _width = 300;

  @override
  void dispose() {
    _x.dispose();
    super.dispose();
  }

  Future<void> _end(double velocity) async {
    final dx = _x.value, w = _width;
    final next = (dx < -w / 3 || velocity < -600) && widget.onNext != null;
    final back = !next && (dx > w / 3 || velocity > 600);
    // Reduce Motion: no slide off and in, the song simply changes
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _x.value = 0;
      if (next) widget.onNext?.call();
      if (back) widget.onBack();
      return;
    }
    if (!next && !back) {
      await _x.animateTo(0, duration: const Duration(milliseconds: 220), curve: Curves.easeOutBack);
      return;
    }
    await _x.animateTo(next ? -w : w, duration: const Duration(milliseconds: 160), curve: Curves.easeIn);
    if (!mounted) return;
    // the widget may be a newer one by now: the song may have reached the last one meanwhile (no Next)
    next ? widget.onNext?.call() : widget.onBack();
    _x.value = next ? w * 0.6 : -w * 0.6; // the new song comes in from the other side
    await _x.animateTo(0, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
  }

  Widget _slide(Widget child) => LayoutBuilder(
    builder: (context, box) {
      _width = box.maxWidth;
      return AnimatedBuilder(
        animation: _x,
        builder: (context, child) => Opacity(
          opacity: (1 - _x.value.abs() / _width).clamp(0.0, 1.0),
          child: Transform.translate(offset: Offset(_x.value, 0), child: child),
        ),
        child: child,
      );
    },
  );

  @override
  Widget build(BuildContext context) => Semantics(
    customSemanticsActions: {
      if (widget.onNext != null) const CustomSemanticsAction(label: 'Next song'): widget.onNext!,
      const CustomSemanticsAction(label: 'Previous song'): widget.onBack,
    },
    child: RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: {
        _AwayFromEdge: GestureRecognizerFactoryWithHandlers<_AwayFromEdge>(_AwayFromEdge.new, (r) {
          r
            ..onStart = ((_) => _x.stop())
            ..onUpdate = ((d) {
              final x = _x.value + d.delta.dx;
              _x.value = x < 0 && widget.onNext == null ? x * 0.98 : x; // no next song: it gives a little
            })
            ..onEnd = ((d) => _end(d.velocity.pixelsPerSecond.dx))
            ..onCancel = (() => _end(0));
        }),
      },
      child: widget.builder(_slide),
    ),
  );
}
