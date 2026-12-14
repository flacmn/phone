part of '../screens.dart';

/// Whether the app is on Apple's side (iOS): its alerts and its words for the phone ("iPhone", "On My iPhone",
/// "Files"). Android gets Material's alerts and plain words. Read from the theme, so a test can set it.
bool _apple(BuildContext context) => switch (Theme.of(context).platform) {
  TargetPlatform.iOS || TargetPlatform.macOS => true,
  _ => false,
};

/// The phone, as the screens name it: "iPhone" on iOS, "phone" on Android.
String _device(BuildContext context) => _apple(context) ? 'iPhone' : 'phone';

/// The app's own folder, as the phone's file browser shows it.
String _ownFolder(BuildContext context) =>
    _apple(context) ? 'On My iPhone › flacmn' : 'Android › data › com.spcmn.flacmn › files';

void _open(BuildContext context, Widget screen) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));

/// Open Now playing.
void openNowPlaying(NavigatorState nav, Collection c) =>
    nav.push(MaterialPageRoute<void>(builder: (_) => NowPlaying(c: c)));

/// The status bar's clock and icons in a wash's [ink]: light on a dark wash, dark on a light one. On Android the same
/// for the navigation bar, both bars see-through over the page (edge to edge): Flutter's ready-made light and dark
/// styles paint Android's navigation bar solid black, which showed under every wash and the playing bar.
SystemUiOverlayStyle _statusFor(Color ink) {
  final light = ink.computeLuminance() > 0.5;
  return (light ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
    statusBarColor: Colors.transparent,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarDividerColor: Colors.transparent,
    systemNavigationBarIconBrightness: light ? Brightness.light : Brightness.dark,
    systemNavigationBarContrastEnforced: false,
    systemStatusBarContrastEnforced: false,
  );
}

/// The ink of the wash a page is on, for the plain rows and notes on it (their own colours otherwise), and the wash's
/// colour, for what's painted on it (Settings' groups).
class _WashInk extends InheritedWidget {
  const _WashInk({required this.ink, this.wash, required super.child});
  final Color ink;
  final Color? wash;

  static Color? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_WashInk>()?.ink;
  static Color? washOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_WashInk>()?.wash;

  @override
  bool updateShouldNotify(_WashInk old) => old.ink != ink || old.wash != wash;
}

/// Words on the page a widget is on: the wash's ink, or charcoal on paper.
Color _inkIn(BuildContext context) => _WashInk.of(context) ?? ink;

/// Details on the page a widget is on: [_soft] on a wash, the muted grey on paper.
Color _detailIn(BuildContext context) => _soft(context, _WashInk.of(context)) ?? ink3;

/// Details in [ink] on the wash a widget is on: the wash's own [detailOn] (80 %, stronger where that would read under
/// 4.5:1), or [ink] at 80 % off a wash.
Color? _soft(BuildContext context, Color? ink) {
  if (ink == null) return null;
  final w = _WashInk.washOf(context);
  return w != null && inkOn(w) == ink ? detailOn(w) : ink.withValues(alpha: 0.8);
}

/// A screen with the now-playing bar under it.
class _Page extends StatelessWidget {
  const _Page({
    required this.c,
    required this.title,
    required this.body,
    this.subtitle,
    this.actions,
    this.bar = true,
    this.wash,
    this.clear = false,
    this.back,
  });
  final Collection c;
  final String title; // in the bar, beside the back arrow
  final String? subtitle;
  final Widget body;
  final List<Widget>? actions;
  final bool bar; // the playing bar under it (not on Up Next, opened from Now playing)
  final Color? wash; // the whole page on a watercolour wash of this colour (an album), bar and all
  final bool clear; // on a wash, the body starts below the bar rather than running under it
  final Color? back; // the back arrow's colour, if not the bar's ink (an album: off-white)

  @override
  Widget build(BuildContext context) {
    final inner = bar
        ? _UnderBar(
            c: c,
            child: clear && wash != null ? SafeArea(bottom: false, child: body) : body,
          )
        : body;
    if (wash case final w?) {
      // the bar sits on the wash too, see-through, its arrow, title (if any) and "…" in the wash's ink
      // once something scrolls under it, the bar takes the wash, so its arrow and "…" never sit on a cover of their
      // own lightness
      return _Scrolled(
        builder: (context, under) => Scaffold(
          extendBodyBehindAppBar: true,
          appBar: _appBar(fg: inkOn(w), bg: under ? w : null, back: back, wash: w),
          body: CustomPaint(
            painter: Watercolor(w, title.hashCode ^ w.toARGB32()),
            child: _WashInk(ink: inkOn(w), wash: w, child: inner),
          ),
        ),
      );
    }
    // (Albums and Artists sit on shelves: [_ShelfPage])
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: _statusFor(ink),
      child: Scaffold(appBar: _appBar(), body: inner),
    );
  }

  AppBar _appBar({Color? fg, Color? bg, Color? back, Color? wash}) => AppBar(
    backgroundColor: fg == null ? null : bg ?? Colors.transparent,
    foregroundColor: fg,
    // the arrow (the leading icon) in its own colour; the "…" stays in the bar's ink
    iconTheme: back == null ? null : IconThemeData(color: back),
    actionsIconTheme: back == null || fg == null ? null : IconThemeData(color: fg),
    systemOverlayStyle: fg == null ? null : _statusFor(fg),
    actions: actions,
    centerTitle: false,
    titleSpacing: 0,
    title: title.isEmpty
        ? null
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: barTitle),
              // the wash's detail colour, 4.5:1 on any wash (the ink at 80 % read 3.2:1 on mid-tones)
              if (subtitle != null)
                Text(subtitle!, style: TextStyle(fontSize: 12, color: wash != null ? detailOn(wash) : ink3)),
            ],
          ),
  );
}

/// The back arrow over Albums and Artists: no disc, the thicker arrow ([BackGlyph]), in [colour]. Every page's back
/// arrow is this one: a [BackButton] draws it through the theme.
class BackArrow extends StatelessWidget {
  const BackArrow({super.key, required this.colour});
  final Color colour;

  @override
  Widget build(BuildContext context) => BackButton(
    color: colour,
    style: const ButtonStyle(
      splashFactory: NoSplash.splashFactory,
      overlayColor: WidgetStatePropertyAll(Colors.transparent),
      minimumSize: WidgetStatePropertyAll(Size(48, 48)),
    ),
  );
}

/// A bar's title, one size on every page.
const barTitle = TextStyle(fontSize: 20, fontWeight: FontWeight.w700);

/// The back arrow's colour over [wash]: off-white paper, wherever it reads at 3:1
/// (WCAG 1.4.11, non-text); on a light wash, where paper wouldn't, the nearest shade of paper that does.
Color backOn(Color wash) {
  if (contrastRatio(scr, wash) >= 3) return scr;
  final hsl = HSLColor.fromColor(scr);
  for (var l = hsl.lightness; l >= 0; l -= 0.01) {
    final c = hsl.withLightness(l).toColor();
    if (contrastRatio(c, wash) >= 3) return c;
  }
  return inkOn(wash);
}

/// Whether the page's list has scrolled from its top, for a bar that's see-through only over the page's own top.
class _Scrolled extends StatefulWidget {
  const _Scrolled({required this.builder});
  final Widget Function(BuildContext context, bool under) builder;

  @override
  State<_Scrolled> createState() => _ScrolledState();
}

class _ScrolledState extends State<_Scrolled> {
  bool _under = false;

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollNotification>(
    onNotification: (n) {
      if (n.depth == 0 && n.metrics.axis == Axis.vertical) {
        final under = n.metrics.pixels > 0;
        if (under != _under) setState(() => _under = under);
      }
      return false;
    },
    child: widget.builder(context, _under),
  );
}

/// The colour the pages that aren't an album's are washed in: none, paper.
/// An album's page and Now playing keep the album's colour, as do the playing bar and an album's or song's sheet.
Color? _washColour(Collection c) => null;

/// Albums and Artists glide on at half the speed of a flick; a drag still follows the finger.
class _Unhurried extends BouncingScrollPhysics {
  const _Unhurried({super.parent});

  @override
  _Unhurried applyTo(ScrollPhysics? ancestor) => _Unhurried(parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(ScrollMetrics position, double velocity) =>
      super.createBallisticSimulation(position, velocity * 0.5);
}
