/// The screens: Home (with the most played albums), Artists, Albums A to Z, Album, Playlists (with your albums
/// ranked by listening), Search (your most listened albums until you type), Now playing with the scope, Up Next, Music
/// Folder and Receive. A bar at the
/// bottom shows what's playing everywhere but Now playing. Any song or album can be queued by swiping it right, or
/// played next, queued or added to a playlist from its actions: an album's "…" button, or a long press on a song.
library;

import 'dart:async' show StreamSubscription, Timer, unawaited;
import 'dart:math' as math;

import 'package:flacmn_audio/flacmn_audio.dart' show RecordingStarted, Repeat;
import 'package:flutter/foundation.dart' show LicenseRegistry, defaultTargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
// the logo, compiled from its SVG at build time (pubspec's transformer); the compat entry draws it as a picture, as
// flutter_svg did (VectorGraphic's own constructor rasterises it), so it looks the same to the pixel
import 'package:vector_graphics/vector_graphics_compat.dart';
import 'package:path/path.dart' as p;

import '../library/connections.dart';
import '../library/gain.dart';
import '../library/labels.dart';
import '../library/library.dart';
import '../library/playlists.dart';
import '../library/rules.dart';
import '../sync/receive.dart';
import '../sync/room.dart';
import '../sync/stream.dart';
import 'collection.dart';
import 'dots.dart';
import 'fill.dart';
import 'icons.dart';
import 'jump_bar.dart';
import 'receiver.dart';
import 'scope_view.dart';
import 'scrubber.dart';
import 'tap.dart';
import 'theme.dart';
import 'watercolor.dart';

part 'room_screen.dart';

/// Whether the app is on Apple's side (iOS): its alerts and its words for the phone ("iPhone", "On My iPhone",
/// "Files"). Android gets Material's alerts and plain words. Read from the theme, so a test can set it.
bool _apple(BuildContext context) =>
    switch (Theme.of(context).platform) { TargetPlatform.iOS || TargetPlatform.macOS => true, _ => false };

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
  const _Page({required this.c, required this.title, required this.body, this.subtitle, this.actions, this.bar = true,
      this.wash, this.clear = false, this.back});
  final Collection c;
  final String title;                   // in the bar, beside the back arrow (owner, 2026-10-29: not large under it)
  final String? subtitle;
  final Widget body;
  final List<Widget>? actions;
  final bool bar;                       // the playing bar under it (not on Up Next, opened from Now playing)
  final Color? wash;                    // the whole page on a watercolour wash of this colour (an album), bar and all
  final bool clear;                     // on a wash, the body starts below the bar rather than running under it
  final Color? back;                    // the back arrow's colour, if not the bar's ink (an album: off-white)

  @override
  Widget build(BuildContext context) {
    final inner = bar ? _UnderBar(c: c, child: clear && wash != null ? SafeArea(bottom: false, child: body) : body)
        : body;
    if (wash case final w?) {
      // the bar sits on the wash too, see-through, its arrow, title (if any) and "…" in the wash's ink
      // once something scrolls under it, the bar takes the wash, so its arrow and "…" never sit on a cover of their
      // own lightness (owner, 2026-11-09, audit P6)
      return _Scrolled(builder: (context, under) => Scaffold(
        extendBodyBehindAppBar: true,
        appBar: _appBar(fg: inkOn(w), bg: under ? w : null, back: back, wash: w),
        body: CustomPaint(painter: Watercolor(w, title.hashCode ^ w.toARGB32()),
            child: _WashInk(ink: inkOn(w), wash: w, child: inner)),
      ));
    }
    // (Albums and Artists had a page of their own here, on Home's wash with a floating back arrow, until they went on
    // shelves, owner 2026-12-03: [_ShelfPage])
    return AnnotatedRegion<SystemUiOverlayStyle>(value: _statusFor(ink),
        child: Scaffold(appBar: _appBar(), body: inner));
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
              : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: barTitle),
                  // the wash's detail colour, 4.5:1 on any wash (audit 2026-12-01, P3: the ink at 80 % read 3.2:1 on mid-tones)
                  if (subtitle != null) Text(subtitle!, style: TextStyle(fontSize: 12, color: wash != null ? detailOn(wash) : ink3)),
                ]),
        );
}

/// The back arrow over Albums and Artists (owner, 2026-11-10: "get rid of the circle around the back button and
/// instead have a thicker off white back button"): no disc, the thicker arrow ([BackGlyph]), in [colour]. Since the
/// audit of 2026-12-03 (P2-2) every page's back arrow is this one: a [BackButton] draws it through the theme.
class BackArrow extends StatelessWidget {
  const BackArrow({super.key, required this.colour});
  final Color colour;

  @override
  Widget build(BuildContext context) => BackButton(
        color: colour,
        style: const ButtonStyle(splashFactory: NoSplash.splashFactory,
            overlayColor: WidgetStatePropertyAll(Colors.transparent),
            minimumSize: WidgetStatePropertyAll(Size(48, 48))),
      );
}

/// A bar's title, one size on every page (audit 2026-12-03, P3-3: 18 pt on some, 20 on Albums, Artists and Playlists).
const barTitle = TextStyle(fontSize: 20, fontWeight: FontWeight.w700);

/// The back arrow's colour over [wash]: off-white paper, as the owner asked (2026-11-10), wherever it reads at 3:1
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

/// Home (owner, 2026-12-03, the "Combined" mockup): off-white paper with charcoal words, whatever is playing. The
/// full flacmn logo small at the top left and Settings at the top right; Albums, Artists, Playlists and Search in big
/// bold words with hairlines between them, centred between the top and the shelf; under them a shelf of the most
/// played albums (Recently added before anything has played), square covers of varying sizes standing on a charcoal
/// line, running off the right edge. Now playing is its own screen, reached from the playing bar.
class Home extends StatelessWidget {
  const Home({super.key, required this.c});
  final Collection c;

  @override
  Widget build(BuildContext context) => _DeckAlert(c: c, child: ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          final size = MediaQuery.sizeOf(context), w = size.width;
          final k = math.min(w / 390, size.height / 844).clamp(0.7, 1.3);   // 390 x 844 pt: an iPhone 15
          final most = c.shownByListening();
          final noMusic = c.library.albums.isEmpty && c.scanning == null;
          final page = Scaffold(
            backgroundColor: scr,
            body: SafeArea(
              bottom: false,                    // the playing bar runs down to the screen's edge
              child: Column(children: [
                // with music, flacmn is Home's first big word (a button to About; owner, 2026-12-03); with none, the
                // words aren't shown, so the small logo and Settings stay up here
                if (noMusic)
                  SizedBox(
                    height: 48,
                    child: Row(children: [
                      const SizedBox(width: 20),
                      createCompatVectorGraphic(loader: const AssetBytesLoader('assets/flacmn-charcoal.svg'),
                          width: 64, semanticsLabel: 'flacmn'),
                      const Spacer(),
                      IconButton(
                        tooltip: 'Settings',
                        onPressed: () => _open(context, SettingsScreen(c: c)),
                        icon: const SpcIcon(Glyph.settings, size: 22, color: ink),
                      ),
                      const SizedBox(width: 8),
                    ]),
                  ),
                if (c.status != null)
                  // one line; the folders the phone can't play say why when tapped
                  GestureDetector(
                    onTap: c.status == c.unplayableNote ? () => _tell(context, 'Can\'t play here', c.unplayableWhy) : null,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
                      child: Text(c.status!, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12, color: ink3)),
                    ),
                  ),
                if (noMusic)
                  // with no music yet, only Settings (top right) and the ways in (owner, 2026-11-17, the UX audit, R14)
                  Expanded(child: Padding(padding: const EdgeInsets.fromLTRB(24, 32, 24, 16), child: _FirstRun(c: c)))
                else ...[
                  Expanded(child: _HomeWords(c: c, scale: k)),
                  // sideways (under 500 pt tall) the shelf gives its room to the four words: with it only two showed
                  // (audit 2026-12-03, P2-3); the same covers are in Albums and Playlists › Most played
                  if (size.height >= 500) ...[
                    _HomeShelf(c: c, most: [for (final m in most) m.album], scale: k),
                  ],
                ],
                if ((c.error ?? c.receiver.error) != null)
                  // a row in the playing bar's own style, with Skip when there's a next song; a tap or a song that
                  // plays clears it. A copy from a computer that stopped says so here too (audit 2026-12-03: only
                  // Receive said it, and Home's "Receiving …" line just went)
                  InkWell(
                    onTap: c.dismissError,
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(24, 6, 12, 6),
                      decoration: const BoxDecoration(border: Border(top: BorderSide(color: line))),
                      child: Row(children: [
                        Expanded(child: Text((c.error ?? c.receiver.error)!, maxLines: 2, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 14, color: ink))),
                        if (c.nowAlbum != null && c.hasNext)
                          TextButton(
                            onPressed: () {
                              c.dismissError();
                              c.next();
                            },
                            child: const Text('Skip', style: TextStyle(fontSize: 15, color: ink, fontWeight: FontWeight.w700)),
                          ),
                        IconButton(onPressed: c.dismissError, tooltip: 'Dismiss',
                            icon: const SpcIcon(Glyph.close, size: 18, color: ink3)),
                      ]),
                    ),
                  ),
                NowBar(c: c),
                if (c.nowAlbum == null)                                  // no bar: keep clear of the screen's edge
                  SizedBox(height: MediaQuery.paddingOf(context).bottom),
              ]),
            ),
          );
          return AnnotatedRegion<SystemUiOverlayStyle>(value: _statusFor(ink), child: page);
        },
      ));
}

/// One of Home's words. (Albums' m and Settings' n were the logo's dot letters for an evening, 2026-12-03; the mn
/// moved to a window over the Most played shelf, `_MnWindow`.)
class _HomeWord extends StatelessWidget {
  const _HomeWord(this.label, this.style);
  final String label;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => Text(label, maxLines: 1, textScaler: TextScaler.noScaling, style: style);
}

/// Home's five words, as big as the room between the top and the shelf allows (58 pt on an iPhone 15), hairlines
/// between them, centred in that room; at a large text size or on a short screen they scroll rather than overflow.
class _HomeWords extends StatelessWidget {
  const _HomeWords({required this.c, required this.scale});
  final Collection c;
  final double scale;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final words = <(String, Widget Function())>[
          ('Albums', () => Albums(c: c)),
          ('Artists', () => Artists(c: c)),
          ('Playlists', () => Playlists(c: c)),
          ('Search', () => Search(c: c)),
          ('Settings', () => SettingsScreen(c: c)),   // a word like the others (owner, 2026-12-03), not an icon
        ];
        // a row is the word (1.1 high) and 16 pt over and under it at 58 pt: 1.65 of the word's size; the words 50 pt
        // on an iPhone 15 (owner, 2026-12-03: "shrink the size … slightly"; 58 until then)
        // a row: the word (1.1) and 0.2 over and under it; a column of the mn kept clear under the last
        final fit = (box.maxHeight - _mnPitch(context, scale) - 20) / (words.length * 1.53);
        // as big as the room allows, up to 54 pt on an iPhone 15 (owner, 2026-12-03: "fill the empty space", 60 pt, then "slightly smaller")
        final size = math.max(26.0, math.min(54 * scale, fit));
        final pad = size * 0.2;                // less room round each word, more for the word (owner, 2026-12-03)
        final column = Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final (label, screen) in words)
              InkWell(
                onTap: () => _open(context, screen()),
                child: Semantics(button: true, child: Container(
                  padding: EdgeInsets.symmetric(vertical: pad),
                  // a line under each, Search's too (owner, 2026-12-03)
                  decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: line))),
                  // no arrows (owner, 2026-12-03: added, then "get rid of the arrows")
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: _HomeWord(label, TextStyle(fontSize: size, height: 1.1, fontWeight: FontWeight.w700,
                        letterSpacing: -0.02 * size, color: ink)),
                  ),
                )),
              ),
          ]),
        );
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxHeight),
            // low in their room, a column (the mn's) above the shelf's caption (owner, 2026-12-04: "lower the buttons")
            child: Align(alignment: Alignment.bottomCenter,
                // under the words: a column clear over the Most played caption, and the caption's 20 (owner,
                // 2026-12-04: "increase the spacing between most played and the settings button")
                child: Padding(padding: EdgeInsets.only(bottom: _mnPitch(context, scale) + 20), child: column)),
          ),
        );
      });
}

/// Home's shelf: the most played albums (up to 10), or the most recently added before anything has played, square
/// covers all one size (owner, 2026-12-03, later: larger, and no varying sizes; no line under them), sliding
/// sideways; tap one to open it.
/// A column of Home's mn: the screen's width / 15 (its 14 columns and half of one clear at each edge), or less where a
/// short, wide window wouldn't leave the words room (a cover, 8½ columns, at most 230 pt on an iPhone 15's height).
double _mnPitch(BuildContext context, double scale) =>
    math.min(MediaQuery.sizeOf(context).width / 15, 230 * scale / 8.5);

/// Whether Home's covers drift on their own ([_HomeShelf]): off in the widget tests (test/flutter_test_config.dart),
/// whose pumpAndSettle would wait for ever on it, but for the test of the drift itself.
bool homeShelfDrifts = true;

class _HomeShelf extends StatefulWidget {
  const _HomeShelf({required this.c, required this.most, required this.scale});
  final Collection c;
  final List<Album> most;       // the albums played, the most first
  final double scale;

  /// How fast the covers drift sideways on their own, in points a second.
  static const drift = 14.0;

  @override
  State<_HomeShelf> createState() => _HomeShelfState();
}

/// The covers drift slowly sideways on their own, round and round (owner, 2026-12-04: "I want the most played album
/// to slowly scroll sideways on idle at the home screen, immediately"): from the start, stopping while a finger is on
/// them and going on as soon as it lets go and a flick has run out. Still with Reduce Motion or a screen reader.
class _HomeShelfState extends State<_HomeShelf> with SingleTickerProviderStateMixin {
  final _ctl = ScrollController();
  late final _ticker = createTicker(_tick);
  Duration _last = Duration.zero;
  bool _held = false;

  Collection get c => widget.c;

  @override
  void initState() {
    super.initState();
    if (homeShelfDrifts) _ticker.start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _ctl.dispose();
    super.dispose();
  }

  bool get _still =>
      !homeShelfDrifts || MediaQuery.disableAnimationsOf(context) || MediaQuery.accessibleNavigationOf(context);

  void _tick(Duration now) {
    // a long gap (the app away, Home covered) isn't a jump: at most a tenth of a second's drift a frame
    final dt = math.min((now - _last).inMicroseconds / 1e6, 0.1);
    _last = now;
    if (_held || _still || _ctl.positions.length != 1) return;
    final p = _ctl.position;
    if (p.isScrollingNotifier.value || p.maxScrollExtent <= 0) return;   // a flick still running
    _ctl.jumpTo(p.pixels + _HomeShelf.drift * dt);
  }

  @override
  Widget build(BuildContext context) {
    final most = widget.most, scale = widget.scale;
    final recent = c.shown.recentlyAdded(10);
    final played = most.isNotEmpty;
    final albums = played ? most.take(10).toList() : [for (final i in recent) c.shown.albums[i]];
    if (albums.isEmpty) return const SizedBox.shrink();
    // each cover the width of the mn's m over it (owner, 2026-12-04): 8 of the logo's 14 columns, the mn as wide as
    // the screen less 20 pt either side (`_MnWindow`), so the first cover sits under the m
    // (a short, wide window keeps the old height share instead: the words need the room)
    // 8½ columns (owner, 2026-12-04: "the width of the m plus half a dot so the intersection is right between the m
    // and n"): the seam between the first two covers falls in the middle of the mn's gap
    // the mn's column: its 14 and half of one clear at each edge (owner, 2026-12-04: "the gap between the screen edges
    // is a half dot width"), as `_MnWindow` draws it
    final pitch = _mnPitch(context, scale);
    final side = pitch * 8.5;
    // the mn sits a column above the playing bar, and the caption a column above the mn (owner, 2026-12-04: "lower
    // the mn so it is a dot width above the now playing bar, place the most played a dot width above the mn"); the
    // covers run down to the bar, under the mn's paper; where a cover is too short for the caption above the mn, the
    // shelf grows at the top
    // the caption under the mn, in the column between it and the playing bar (owner, 2026-12-04: "put most played
    // below")
    // the covers centred between the words' last line and the playing bar, a column clear either side, the caption
    // along the covers' foot in the column under them (owner, 2026-12-04: "center the covers between the bottom of
    // the settings button and the now playing bar and have most played lie along the bottom of the cover")
    // the mn's foot a column above the playing bar (owner, 2026-12-04: "make the mn a dot width above the now playing
    // bar"), the covers still centred on it: their last quarter column runs under the bar, unseen behind the paper
    return SizedBox(
      height: (side + 6 * pitch) / 2 + pitch,
      child: Stack(clipBehavior: Clip.none, children: [
        Positioned(
          left: pitch / 2, right: 0, top: 0, height: side,          // the first cover under the m's first column
          child: Listener(
            onPointerDown: (_) => _held = true,
            onPointerUp: (_) => _held = false,
            onPointerCancel: (_) => _held = false,
            // round and round while it drifts (the covers again after the last); one run when it stands still
            child: ListView.builder(
            controller: _ctl,
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.only(right: pitch / 2),
            itemCount: albums.length > 1 && !_still ? null : albums.length,
            // edge to edge under the mn (owner, 2026-12-04; a gap of one mn column was tried and taken off)
            itemBuilder: (context, i) {
              final a = albums[i % albums.length];
              return _Press(
                onTap: () => _open(context, AlbumScreen(c: c, album: a)),
                onLongPress: () => _albumActions(context, c, a),
                child: Semantics(button: true, label: '${a.title}, ${a.artist}', excludeSemantics: true,
                    customSemanticsActions: _albumSemantics(context, c, a),
                    child: c.outOfReach(a)
                        ? Opacity(opacity: 0.4, child: CoverArt(c: c, album: a, size: side, semantics: false))
                        : CoverArt(c: c, album: a, size: side, semantics: false)),
              );
            },
          )),
        ),
        // the logo's mn over the covers, paper all round its dots: the covers show only through the dots, sliding
        // under it (owner, 2026-12-04: "place the mn dot logo at the bottom of the screen overlaying the most played
        // albums covers", "the region outside of the dots fully opaque"); taps go through to the covers
        // a point past the covers each way, so no hairline of a cover's edge shows round the paper
        Positioned(left: -1, right: -1, top: -1, height: side + 2,
            child: IgnorePointer(child: ExcludeSemantics(child: CustomPaint(painter: _MnWindow(pitch))))),
        // the caption back on top (owner, 2026-12-04: "put most played back on top but keep the spacing"): along
        // the covers' top, in the column the words leave clear above them
        // its foot a column above the mn's top (owner, 2026-12-04: "drop the most played to be one dot gap above the
        // mn"), over the covers' paper
        Positioned(
          left: 20, right: 20, top: (side - 6 * pitch) / 2 - pitch - 16,
          child: Semantics(header: true, label: played ? 'Most played' : 'Recently added', child: ExcludeSemantics(
              child: Text(played ? 'MOST PLAYED' : 'RECENTLY ADDED', maxLines: 1,
                  style: TextStyles.caption.copyWith(color: ink)))),
        ),
      ]),
    );
  }
}

/// Home's mn window: paper over the whole shelf but the logo's dots (`mnDots`, its 14 x 6 grid), the grid as large as
/// [pitch] allows (half a column clear either side), centred on the covers.
class _MnWindow extends CustomPainter {
  const _MnWindow(this.pitch);
  final double pitch;           // a column: the screen's width / 15, half a column clear at each edge

  @override
  void paint(Canvas canvas, Size size) {
    const cols = 14, rows = 6;
    // in the middle of the covers both ways (owner, 2026-12-04: "the albums should be centered vertically on the mn")
    final o = Offset((size.width - pitch * cols) / 2, (size.height - pitch * rows) / 2);
    final holes = Path();
    for (final (c, row) in mnDots) {
      holes.addOval(Rect.fromCircle(center: o + Offset((c + 0.5) * pitch, (row + 0.5) * pitch), radius: pitch * 0.45));
    }
    canvas.drawPath(Path.combine(PathOperation.difference, Path()..addRect(Offset.zero & size), holes),
        Paint()..color = scr);   // fully opaque (owner, 2026-12-04, after trying 85, 95 and 99 %)
  }

  @override
  bool shouldRepaint(_MnWindow old) => old.pitch != pitch;
}

/// A song from flacmn deck that couldn't play because the deck couldn't be reached says so in flacmn's alert, over
/// whichever screen it was played from (owner, 2026-11-09: "when trying to play a song while not connected to the
/// deck I want an error to come up"). Home is under every screen, so it listens here.
///
/// The same for every other failure and note ([Collection.say]; audit 2026-12-03): a failed play, the Deck's answer,
/// a pairing to make again, a folder that couldn't be added, a copy that stopped, said in a note over the screen it
/// happened on (a note is a live region: VoiceOver reads it), and kept in Home's row. On Home itself the row says it.
class _DeckAlert extends StatefulWidget {
  const _DeckAlert({required this.c, required this.child});
  final Collection c;
  final Widget child;

  @override
  State<_DeckAlert> createState() => _DeckAlertState();
}

class _DeckAlertState extends State<_DeckAlert> {
  bool _up = false;
  StreamSubscription<({String text, bool failure})>? _notes;
  String? _copyError;                   // the copy's failure last said

  @override
  void initState() {
    super.initState();
    widget.c.addListener(_check);
    _notes = widget.c.notes.listen(_said);
    widget.c.receiver.addListener(_copy);
  }

  @override
  void dispose() {
    widget.c.removeListener(_check);
    widget.c.receiver.removeListener(_copy);
    _notes?.cancel();
    super.dispose();
  }

  bool get _homeUp => ModalRoute.of(context)?.isCurrent ?? true;

  void _said(({String text, bool failure}) n) {
    if (!mounted || (n.failure && _homeUp)) return;     // on Home, its row says a failure
    _note(context, n.text);
  }

  /// A copy from a computer that stopped, said where the listener is (Receive says it on its own screen).
  void _copy() {
    final r = widget.c.receiver, e = r.error;
    if (e == _copyError) return;
    _copyError = e;
    if (e == null || !mounted || r.watched > 0 || _homeUp) return;
    _note(context, e);
  }

  void _check() {
    final why = widget.c.deckUnreachable;
    if (why == null || _up || !mounted) return;
    _up = true;
    widget.c.deckUnreachable = null;          // said once; cleared without notifying, as this runs inside a notify
    _tell(context, 'Can\'t play this song', why).whenComplete(() => _up = false);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The colour the pages that aren't an album's are washed in: none, paper (owner, 2026-12-03: "get rid of the album
/// color on pages every where other than the album itself"; the album in Now playing from 2026-11-02 until then).
/// An album's page and Now playing keep the album's colour, as do the playing bar and an album's or song's sheet.
Color? _washColour(Collection c) => null;

/// Albums and Artists glide on at half the speed of a flick (owner, 2026-11-02: "go slower"; tried first on Home's
/// covers, then moved here); a drag still follows the finger.
class _Unhurried extends BouncingScrollPhysics {
  const _Unhurried({super.parent});

  @override
  _Unhurried applyTo(ScrollPhysics? ancestor) => _Unhurried(parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(ScrollMetrics position, double velocity) =>
      super.createBallisticSimulation(position, velocity * 0.5);
}

/// Home before there's any music: the three ways to bring some in.
class _FirstRun extends StatelessWidget {
  const _FirstRun({required this.c});
  final Collection c;

  @override
  Widget build(BuildContext context) {
    final apple = _apple(context), on = _WashInk.of(context);    // on a wash kept from before: its ink
    Widget way(Glyph icon, String title, String sub, VoidCallback? onTap) => _Row(
          inset: 0,
          leading: SpcIcon(icon, color: _soft(context, on) ?? ink2),
          title: title, detail: sub, lines: 2,
          trailing: SpcIcon(Glyph.chevron, color: _soft(context, on) ?? ink3),
          onTap: onTap,
        );
    return SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Semantics(header: true, child: Text('Add your music',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: on ?? ink))),
          way(Glyph.folder, 'Choose a folder',
              apple ? 'In Files: iCloud Drive, On My iPhone or a USB drive' : 'On this phone or its memory card',
              c.scanning == null ? c.addFolder : null),
          way(Glyph.laptop, 'Copy from a computer', apple ? 'Into the flacmn folder in Files' : 'Into ${_ownFolder(context)}',
              () => _tell(context, 'Copy from a computer', apple
                  ? 'Mac: Finder › iPhone › Files › flacmn. PC: Apple Devices › Files › flacmn. Drag album folders in.'
                  : 'USB › File transfer. Drag album folders into ${_ownFolder(context)}.')),
          way(Glyph.computer, 'Receive from computer', 'From flacmn on your computer, same Wi-Fi',
              () => _open(context, ReceiveScreen(c: c))),
          // a quiet way to a Deck's pairing for someone who has one, before any is paired; the Deck stays out of the
          // rest of the app until then (owner, 2026-12-03, answering the audit; 2026-11-25)
          if (!hasDeck(c)) _ConnectDeck(c: c, inset: 0),
        ]),
      );
  }
}

/// "Connect a Deck", quietly (the detail colour), opening the Deck's pairing page: on the first screen and on Receive
/// while no Deck is paired (owner, 2026-12-03).
class _ConnectDeck extends StatelessWidget {
  const _ConnectDeck({required this.c, this.inset = 16});
  final Collection c;
  final double inset;

  @override
  Widget build(BuildContext context) => _Row(
        inset: inset, dim: true,
        leading: SpcIcon(Glyph.network, color: _detailIn(context)),
        title: 'Connect a Deck',
        onTap: () => _open(context, DeckScreen(c: c)),
      );
}

/// A press that shows over its child (a cover included: an InkWell's fill sits under it), the ink at 12 %, for the
/// covers on Home's shelf, Artists' and Playlists' shelves and Most played (audit 2026-12-03, P3-4: no press state).
class _Press extends StatefulWidget {
  const _Press({required this.child, required this.onTap, this.onLongPress});
  final Widget child;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  State<_Press> createState() => _PressState();
}

class _PressState extends State<_Press> {
  bool _down = false;

  void _set(bool v) {
    if (_down != v && mounted) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _set(true),
        onTapUp: (_) => _set(false),
        onTapCancel: () => _set(false),
        onTap: widget.onTap,
        onLongPress: widget.onLongPress == null ? null : () {
          _set(false);
          HapticFeedback.mediumImpact();
          widget.onLongPress!();
        },
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(color: _down ? _inkIn(context).withValues(alpha: 0.12) : Colors.transparent),
          child: widget.child,
        ),
      );
}

/// An album's cover, or its colour with the artist's initials when there's none.
class CoverArt extends StatelessWidget {
  const CoverArt({super.key, required this.c, required this.album, this.size = 44, this.semantics = true});
  final Collection c;
  final Album album;
  final double size;
  /// Read out as "Cover of …" (off in a row that already says the album's name, so the row isn't heard as an image)
  final bool semantics;

  @override
  Widget build(BuildContext context) => Semantics(
        label: semantics ? 'Cover of ${album.title}' : null,
        image: semantics,
        excludeSemantics: true,                // the initials of a blank cover aren't read out
        child: SizedBox.square(
          dimension: size,
          child: ClipRect(                      // square corners (owner, 2026-10-28)
            child: FutureBuilder<Uint8List?>(
              initialData: c.coverNow(album),
              future: c.coverBytes(album),
              builder: (context, snap) => snap.data != null
                  ? _image(snap.data!, MediaQuery.maybeDevicePixelRatioOf(context) ?? 3)
                  : _blank(),
            ),
          ),
        ),
      );

  /// Two decoded sizes per cover, shared by every screen (the same bytes give the same image key): one for lists and
  /// the playing bar, one for the big covers. A big cover not decoded yet shows the small one meanwhile, so a cover
  /// growing into the album's page or Now playing never flashes blank (owner, 2026-10-29: the animations flickered).
  /// Since 2026-11-02 a third, between them, for the bands' 96 pt covers (288 px), which took the 1080 px one: each
  /// row decoded a big cover as it scrolled in, and the decoded covers didn't all fit in memory, so scrolling back
  /// decoded them again (owner: Albums scrolled slowly).
  ///
  /// Since the audit of 2026-12-03 (P1-4) the big one is decoded at the size it's drawn (its points times the screen's
  /// pixels per point), rounded up to a few shared steps: a 172 pt card at 3x took the 1080 px step, 4.7 MB a cover
  /// against 1.2 MB at 576, so Albums and Home's shelf decoded again on every scroll back.
  Widget _image(Uint8List bytes, double dpr) {
    final small = ResizeImage(MemoryImage(bytes), width: 192, policy: ResizeImagePolicy.fit);
    Widget smallImage() => Image(image: small, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, _, _) => _blank());
    final px = size * dpr;
    if (px <= 192) return smallImage();
    return Image(
      image: ResizeImage(MemoryImage(bytes), width: decodeStep(px), policy: ResizeImagePolicy.fit),
      fit: BoxFit.cover, gaplessPlayback: true,
      frameBuilder: (_, child, frame, sync) => frame == null && !sync ? smallImage() : child,
      errorBuilder: (_, _, _) => _blank(),
    );
  }

  /// The width a cover drawn [px] pixels wide is decoded at: the first shared step that covers it.
  static int decodeStep(double px) => const [384, 576, 768, 1080].firstWhere((w) => px <= w, orElse: () => 1080);

  // no cover: the colour an album without one takes (off-white, charcoal in dark mode: `noCoverTrace`) with desktop's
  // picture mark in its ink, as desktop's card (desktop is the design reference, 2026-11-30; charcoal with the artist's
  // initials from 2026-11-18, when desktop's was charcoal)
  // on paper the off-white tile had no edge (1.00:1, audit 2026-12-03, P2-9): there it's desktop's sunk tint
  // (`.cover-blank`, --surface-sunk), so a grid keeps its squares
  Widget _blank() {
    final fill = contrastRatio(noCoverTrace, scr) < 1.1 ? sunk : noCoverTrace;
    return ColoredBox(
      color: fill,
      child: Center(child: SpcIcon(Glyph.image, size: size * 0.3, color: detailOn(fill))),
    );
  }
}

/// An album's sheet (Play Next, Add to Queue, Add to Playlist, the artist), from a press and hold on its card or cover.
void _albumActions(BuildContext context, Collection c, Album a) =>
    _songActions(context, c, [for (final t in a.tracks) t.path], a.title, album: a);

/// A screen reader's actions on an album in a list: Play Next and Add to Queue, each said once done.
Map<CustomSemanticsAction, VoidCallback> _albumSemantics(BuildContext context, Collection c, Album a) {
  final paths = [for (final t in a.tracks) t.path];
  return {
    const CustomSemanticsAction(label: 'Play Next'): () => _queued(context, c, paths, next: true),
    const CustomSemanticsAction(label: 'Add to Queue'): () => _queued(context, c, paths, next: false),
  };
}

/// Play Next or Add to Queue from a sheet or a screen reader's action, said in a note, as Add to Playlist says
/// "Added to …" (audit 2026-12-03: the sheet closed and nothing showed, so people queued an album twice). Playing on
/// the Deck, the songs it hasn't got are left out, and the note says how many.
Future<void> _queued(BuildContext context, Collection c, List<String> paths, {required bool next}) async {
  final n = paths.where((x) => c.entry(x) != null).length;
  final missing = next ? await c.playNext(paths) : await c.addToQueue(paths);
  if (!context.mounted) return;
  final done = next ? 'Playing Next' : 'Added to Queue';
  _note(context, missing == 0 ? done : missing >= n ? 'Not on ${_deckName(c)}'
      : '$done · ${_notOnDeck(c, missing)}');
}

/// "3 songs aren't on Deck".
String _notOnDeck(Collection c, int n) => n == 1 ? '1 song isn\'t on ${_deckName(c)}' : '$n songs aren\'t on ${_deckName(c)}';

/// An album's or a song's quality, quietly: a dot (green for lossless and hi-res, grey for lossy) and the words, with the
/// format after them when given. On its own ([short]), just the dot and the format, as the lists show it.
class QualityPill extends StatelessWidget {
  const QualityPill(this.q, {super.key, this.detail = '', this.short = false, this.label, this.ink});
  final String q;
  final Color? ink;             // the words' colour (on a band, near-black)
  final String detail;
  final bool short;
  final AlbumLabel? label;      // where the album came from and what its check found (labels.dart)

  @override
  Widget build(BuildContext context) {
    final shown = shownQuality(q, label);
    final detail = withUnits(this.detail);              // every number with its unit
    final more = [if (shown.source.isNotEmpty) shown.source, if (detail.isNotEmpty) detail,
      if (shown.note.isNotEmpty) shown.note].join(' · ');
    // a list shows just the format, unless the album's source or check has something to say
    final known = shown.source.isNotEmpty || shown.note.isNotEmpty;
    final text = short && detail.isNotEmpty && !known ? detail
        : short && known ? [shown.word, if (detail.isNotEmpty) detail].join(' · ')
        : [shown.word, if (more.isNotEmpty) more].join(' · ');
    return Semantics(
      label: short ? [shown.word, if (more.isNotEmpty) more].join(', ') : text,
      excludeSemantics: true,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 7, height: 7,
            decoration: BoxDecoration(color: shown.q == 'lossy' ? faint : green, shape: BoxShape.circle)),
        const SizedBox(width: 6),
        Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: ink == null ? TextStyles.label : TextStyles.label.copyWith(color: ink))),
      ]),
    );
  }
}

/// What the album rows (bands, 2026-11-02 to 2026-11-16; Search's albums until the audit of 2026-12-03) left: the
/// large-text switch the lists still use.
abstract final class _AlbumRow {
  /// From about twice the text size (AX3 and up) a row drops its cover, which is on the album's page anyway, so the
  /// title has the width, and wraps to two lines (owner, 2026-11-09, audit P3).
  static bool large(BuildContext context) => MediaQuery.textScalerOf(context).scale(10) >= 20;
}

/// A card's quality: a dot and one plain word (owner, 2026-11-30: the quality words of all three apps, superseding the
/// codec or resolution that desktop's card foot showed, and 2026-11-09's codec and "Hi-res"): "Hi-res", "Lossless" or
/// "Compressed" as [shownQuality] gives them (what desktop's check found counts, the source label is left to the
/// album's page), or "Mixed" when its songs are lossless and lossy both. `dot`: "good" (green) or "grey".
({String dot, String word}) cardQuality(Album a, AlbumLabel? l) {
  final qs = {for (final t in a.tracks) if (t.quality.isNotEmpty) t.quality};
  if (qs.contains('lossy') && qs.length > 1) return (dot: 'grey', word: 'Mixed');
  final shown = shownQuality(a.quality, l);
  return (dot: shown.q == 'lossy' ? 'grey' : 'good', word: shown.word);
}

/// The line under the artist in Albums and an artist's albums: the quality's dot and word ([cardQuality]), then where the
/// album is, "Downloaded" (on the phone) or "flacmn stream" (the wordmark, as on the album's page), all one size and
/// with no box round them (owner, 2026-11-09: "get rid of the box around the downloaded and flacmn stream … make
/// sure the downloaded and stream are the same font size").
class _Where extends StatelessWidget {
  const _Where({required this.album, required this.colour, this.streaming = false, this.away = false});
  final Album album;
  final Color colour;
  // streamed from a Deck the last try couldn't reach: "Out of reach" in place of the stream mark (audit 2026-12-03)
  final bool away;
  // "Downloaded" only once a deck or server streams to the phone: before that every album is on it and the word tells
  // nothing (owner, 2026-11-30: "'on this phone' is only needed on mobile AFTER streaming has been set up")
  final bool streaming;

  static const _size = 12.0;

  // the quality alone on a card (owner, 2026-12-04, after taking it off the same day: "add the quality back and get
  // rid of the flacmn stream and downloaded in the album cards view, just show it in the full album view"): where an
  // album is (Downloaded, flacmn stream, Out of reach) is on its page only
  @override
  Widget build(BuildContext context) {
    final style = TextStyles.label.copyWith(color: colour, fontSize: _size, height: 1);
    final card = cardQuality(album, albumLabels.of(album.dir)), fmt = card.word;
    if (fmt.isEmpty) return const SizedBox.shrink();
    return Semantics(
      label: fmt,
      excludeSemantics: true,
      child: Row(key: const ValueKey('where-quality'), mainAxisSize: MainAxisSize.min, children: [
        Container(width: 7, height: 7, decoration: BoxDecoration(
            color: card.dot == 'grey' ? faint : green, shape: BoxShape.circle)),
        const SizedBox(width: 6),
        Flexible(child: Text(fmt, maxLines: 1, overflow: TextOverflow.ellipsis, style: style)),
      ]),
    );
  }
}

/// A row on a watercolour wash ([Watercolor]); its press shows above the wash. (Its foot shaded, as if the row below
/// lay on it, was tried and taken off, owner 2026-11-02.)
class _Wash extends StatelessWidget {
  const _Wash({required this.colour, required this.seed, required this.child});
  final Color colour;
  final int seed;
  final Widget child;

  // a hairline along its top in its ink, as between an album's songs (owner, 2026-11-02)
  @override
  Widget build(BuildContext context) => RepaintBoundary(
      child: CustomPaint(painter: Watercolor(colour, seed),
          child: DecoratedBox(
            decoration: BoxDecoration(border: Border(top: BorderSide(color: inkOn(colour).withValues(alpha: 0.14)))),
            child: Material(type: MaterialType.transparency, child: child),
          )));
}

/// The album playing, in its row: the small live scope (or, paused, a dot), in the row's ink.
class _NowMark extends StatelessWidget {
  const _NowMark({required this.c, required this.colour});
  final Collection c;
  final Color colour;

  @override
  Widget build(BuildContext context) => Semantics(label: c.engine.playing ? 'Playing' : 'Paused',
      child: SizedBox.square(dimension: 20, child: c.engine.playing
          ? ScopeView(collection: c, colour: colour, stroke: 1.2, calm: true)
          : Center(child: DecoratedBox(decoration: BoxDecoration(color: colour, shape: BoxShape.circle),
              child: const SizedBox.square(dimension: 9)))));
}

class Albums extends StatelessWidget {
  const Albums({super.key, required this.c});
  final Collection c;

  /// A to Z, as desktop flacmn's Albums (owner, 2026-11-17, the UX audit: the phone matches the desktop; most
  /// listened first, from 2026-11-16, was the desktop's order until it went A to Z the same day).
  static List<Album> ordered(Collection c) {
    final lib = c.shown;
    return [for (final i in lib.titleOrder()) lib.albums[i]];
  }

  /// The ways Albums can list them (2026-12-04, the feature audit): the switch's words, by [Collection.albumViews].
  static const views = {'title': 'A–Z', 'artist': 'Artist', 'year': 'Year', 'genre': 'Genre', 'added': 'Added',
      'songs': 'Songs'};

  @override
  Widget build(BuildContext context) => _ShelfPage(c: c, title: 'Albums', body: ListenableBuilder(
        listenable: c,                    // a rescan (iCloud, a received album) can add albums or change their order
        builder: (context, _) {
          final lib = c.shown;
          if (lib.albums.isEmpty) {
            // the ways to add music, not a dead end (the UX audit, R14); pull down still reads the folders again
            return PullToRefresh(onRefresh: c.refresh, colour: ink, child: ListView(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 24), children: [_FirstRun(c: c)]));
          }
          final options = {
            ...views,
            // the custom tags made on the computer, each a way to list albums (owner, 2026-12-09)
            if (c.customTagsOn) for (final t in c.customTags) 'tag:${t.key}': t.name,
          };
          return Column(children: [
            _ViewSwitch(options: options, selected: c.albumsViewNow, onSelect: (v) => c.browse(view: v)),
            Expanded(child: _SwipeViews(views: options.keys.toList(), selected: c.albumsViewNow,
                onSelect: (v) => c.browse(view: v),
                child: KeyedSubtree(key: ValueKey(c.albumsBy), child: _view(context, lib)))),
          ]);
        },
      ));

  Widget _view(BuildContext context, Library lib) {
    if (c.albumsViewNow.startsWith('tag:')) return _byTag(context, lib, c.albumsViewNow.substring(4));
    switch (c.albumsViewNow) {
      case 'songs':
        return _AllSongs(c: c);
      case 'genre':
        final genres = lib.genres();
        if (genres.isEmpty) return const _Empty(text: 'No genres in the tags');
        final bottom = 16 + MediaQuery.paddingOf(context).bottom;
        return JumpBar(count: genres.length, bottom: bottom, label: (i) => indexLetter(genres[i].$1),
            builder: (ctl) => PullToRefresh(onRefresh: c.refresh, colour: ink, child: ListView.builder(
          controller: ctl,
          physics: const _Unhurried(parent: AlwaysScrollableScrollPhysics()),
          padding: EdgeInsets.only(bottom: bottom),
          itemCount: genres.length,
          itemBuilder: (context, i) {
            final (name, idx) = genres[i];
            final n = idx.length == 1 ? '1 album' : '${idx.length} albums';
            return Semantics(label: '$name, $n', excludeSemantics: true, button: true, child: _Row(
              title: name, strong: true,
              leading: CoverArt(c: c, album: lib.albums[idx.first], size: 36, semantics: false),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(n, style: TextStyles.label.copyWith(fontSize: 13, color: ink2)),
                const SizedBox(width: 4),
                const SpcIcon(Glyph.chevron, color: ink3),
              ]),
              onTap: () => _open(context, AlbumsOf(c: c, title: name,
                  albums: [for (final ai in idx) lib.albums[ai]])),
            ));
          },
        )));
      case 'year':
        final decades = lib.decades();
        final order = [for (final (_, idx) in decades) for (final i in idx) lib.albums[i]];
        final decadeOf = [for (final (name, idx) in decades) for (final _ in idx) name];
        return _CardGrid(onRefresh: c.refresh, count: order.length,
            sections: [for (final (name, idx) in decades) (name, idx.length)],
            label: (i) => decadeOf[i],
            card: (i) => _albumCard(context, c, order[i]));
      default:
        final idx = switch (c.albumsBy) {
          // the library's own order (artist, year, title), Various Artists last as in Artists
          'artist' => [for (final (_, idx) in lib.artists()) ...idx],
          'added' => lib.recentlyAdded(lib.albums.length),
          _ => lib.titleOrder(),
        };
        // the cards again, two to a row with the details under each cover (owner, 2026-12-03, later: "go back to the
        // old album view (two across with the album details below)"; shelves for the day before)
        return _CardGrid(onRefresh: c.refresh, count: idx.length,
            label: (i) => switch (c.albumsBy) {
              'artist' => indexLetter(lib.albums[idx[i]].artist),
              'added' => _monthOf(lib.albums[idx[i]].added),
              _ => indexLetter(lib.albums[idx[i]].title),
            },
            card: (i) => _albumCard(context, c, lib.albums[idx[i]]));
    }
  }
}

extension on Albums {
  /// Albums by one custom tag's choices, in the order made on the computer, then "Not set": a row per choice with
  /// albums, opening them as cards, as Genre's rows do.
  Widget _byTag(BuildContext context, Library lib, String key) {
    final tag = c.customTags.firstWhere((t) => t.key == key);
    final groups = <String, List<Album>>{for (final o in tag.options) o: []};
    final unset = <Album>[];
    for (final i in lib.titleOrder()) {
      final a = lib.albums[i], v = albumLabels.of(a.dir)?.custom[key];
      if (v == null || v.isEmpty) {
        unset.add(a);
      } else {
        (groups[v] ??= []).add(a);       // a choice since taken out on the computer: still listed
      }
    }
    final rows = [for (final e in groups.entries) if (e.value.isNotEmpty) (e.key, e.value), if (unset.isNotEmpty) ('Not set', unset)];
    if (rows.length <= 1 && unset.isNotEmpty) return _Empty(text: 'No albums with ${tag.name} yet');
    return PullToRefresh(onRefresh: c.refresh, colour: ink, child: ListView.builder(
      physics: const _Unhurried(parent: AlwaysScrollableScrollPhysics()),
      padding: EdgeInsets.only(bottom: 16 + MediaQuery.paddingOf(context).bottom),
      itemCount: rows.length,
      itemBuilder: (context, i) {
        final (name, albums) = rows[i];
        final n = albums.length == 1 ? '1 album' : '${albums.length} albums';
        return Semantics(label: '${tag.name} $name, $n', excludeSemantics: true, button: true, child: _Row(
          title: name, strong: name != 'Not set',
          leading: CoverArt(c: c, album: albums.first, size: 36, semantics: false),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(n, style: TextStyles.label.copyWith(fontSize: 13, color: ink2)),
            const SizedBox(width: 4),
            const SpcIcon(Glyph.chevron, color: ink3),
          ]),
          onTap: () => _open(context, AlbumsOf(c: c, title: '${tag.name}: $name', albums: albums)),
        ));
      },
    ));
  }
}

/// The month an album arrived in ("Dec 2026"), for Added's slider.
String? _monthOf(int added) {
  if (added <= 0) return null;
  final d = DateTime.fromMillisecondsSinceEpoch(added * 1000);
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${months[d.month - 1]} ${d.year}';
}

/// An album's card as Albums shows it.
Widget _albumCard(BuildContext context, Collection c, Album a) => _Card(
      cover: (side) => CoverArt(c: c, album: a, size: side, semantics: false),
      title: a.title, playing: c.nowAlbum?.dir == a.dir, c: c,
      sub: a.year.isEmpty ? a.artist : '${a.artist} · ${a.year}',
      foot: _Where(album: a, colour: _CardGrid.soft(context), streaming: hasDeck(c), away: c.outOfReach(a)),
      actions: _albumSemantics(context, c, a),
      dim: c.outOfReach(a),
      // no swipe on cards (owner, 2026-11-16 and 2026-12-03): a press and hold gives the album's sheet, as a
      // song's, on every list an album is in (audit 2026-12-03: an artist's cards swiped, Albums' didn't)
      onLongPress: () => _albumActions(context, c, a),
      onTap: () => _open(context, AlbumScreen(c: c, album: a)),
    );

/// Some albums under a title (a genre's), as Albums' cards.
class AlbumsOf extends StatelessWidget {
  const AlbumsOf({super.key, required this.c, required this.title, required this.albums});
  final Collection c;
  final String title;
  final List<Album> albums;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final shown = [for (final a in albums) if (!c.outOfReach(c.latest(a))) c.latest(a)];
        return _Page(c: c, title: title, clear: true, body: _CardGrid(count: shown.length,
          label: (i) => indexLetter(shown[i].title),
          card: (i) => _albumCard(context, c, shown[i])));
      });
}

/// Every song A to Z (2026-12-04, the feature audit): built as it scrolls, its order worked out once per library.
/// A song tapped plays on through its album, as Search's do; swiped, it queues.
class _AllSongs extends StatelessWidget {
  const _AllSongs({required this.c});
  final Collection c;

  @override
  Widget build(BuildContext context) {
    final lib = c.shown, songs = lib.songOrder();
    if (songs.isEmpty) return const _Empty();
    final bottom = 16 + MediaQuery.paddingOf(context).bottom;
    return JumpBar(count: songs.length + 1, bottom: bottom, top: 8,   // + Shuffle all, first
        label: (i) {
          final (ai, ti) = songs[i == 0 ? 0 : i - 1];
          return indexLetter(lib.albums[ai].tracks[ti].title);
        },
        builder: (ctl) => PullToRefresh(onRefresh: c.refresh, colour: ink, child: ListView.builder(
      controller: ctl,
      physics: const _Unhurried(parent: AlwaysScrollableScrollPhysics()),
      padding: EdgeInsets.only(bottom: bottom),
      itemCount: songs.length + 1,
      itemBuilder: (context, i) {
        if (i == 0) {                           // every song in a random order (owner, 2026-12-09)
          return _Row(title: 'Shuffle all', leading: const SpcIcon(Glyph.shuffle), strong: true,
              onTap: () {
                c.playShuffled([for (final (ai, ti) in songs) lib.albums[ai].tracks[ti].path]);
                openNowPlaying(Navigator.of(context), c);
              });
        }
        final (ai, ti) = songs[i - 1];
        final a = lib.albums[ai];
        return _queueSwipe(context, c, [a.tracks[ti].path], background: Colors.transparent, _SongRow(
            c: c, path: a.tracks[ti].path, mark: true,
            onTap: () => c.play([for (final t in a.tracks) t.path], ti)));
      },
    )));
  }

}

/// A row of words to choose how a list is laid out (Albums: A–Z, Artist, Year, Genre, Added, Songs; Artists: A–Z,
/// Most albums), the chosen one in the ink, underlined; it scrolls sideways where it doesn't fit.
class _ViewSwitch extends StatefulWidget {
  const _ViewSwitch({required this.options, required this.selected, required this.onSelect});
  final Map<String, String> options;
  final String selected;
  final ValueChanged<String> onSelect;

  @override
  State<_ViewSwitch> createState() => _ViewSwitchState();
}

class _ViewSwitchState extends State<_ViewSwitch> {
  final _words = <String, GlobalKey>{};

  @override
  void didUpdateWidget(_ViewSwitch old) {
    super.didUpdateWidget(old);
    // a swipe to a word off the edge brings it in (owner, 2026-12-04: the row follows the swipe)
    if (old.selected != widget.selected) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final at = _words[widget.selected]?.currentContext;
        if (at != null && at.mounted) {
          Scrollable.ensureVisible(at, alignment: 0.5, duration: const Duration(milliseconds: 200),
              curve: Curves.easeOut);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final options = widget.options, selected = widget.selected, onSelect = widget.onSelect;
    return SizedBox(
        height: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.6).scale(15) + 30,
        child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 8),
            children: [
          for (final MapEntry(:key, :value) in options.entries)
            Semantics(key: _words.putIfAbsent(key, GlobalKey.new), button: true, selected: key == selected, child: _Press(
              onTap: () => onSelect(key),
              child: Container(
                constraints: const BoxConstraints(minWidth: 44),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                alignment: Alignment.center,
                child: Container(
                  padding: const EdgeInsets.only(bottom: 3),
                  decoration: key == selected
                      ? const BoxDecoration(border: Border(bottom: BorderSide(color: ink, width: 2))) : null,
                  child: Text(value, textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.6),
                      style: TextStyle(fontSize: 15, color: key == selected ? ink : ink2,
                          fontWeight: key == selected ? FontWeight.w700 : FontWeight.w400)),
                ),
              ),
            )),
        ]),
      );
  }
}

/// A list that a swipe left or right anywhere on it changes to the next or the previous of [views] (owner,
/// 2026-12-04: "swipe between filters"): Albums' A–Z, Artist, Year …, Artists' A–Z and Most albums. Not from the left
/// edge, which goes back. The new view slides in from the side it came from.
class _SwipeViews extends StatefulWidget {
  const _SwipeViews({required this.views, required this.selected, required this.onSelect, required this.child});
  final List<String> views;
  final String selected;
  final ValueChanged<String> onSelect;
  final Widget child;

  /// How far, or how fast, a swipe goes to change the view.
  static const far = 64.0, fast = 500.0;

  @override
  State<_SwipeViews> createState() => _SwipeViewsState();
}

class _SwipeViewsState extends State<_SwipeViews> {
  double _dx = 0;
  int _dir = 1;                         // where the new view comes from: 1 the right, -1 the left

  @override
  void didUpdateWidget(_SwipeViews old) {
    super.didUpdateWidget(old);
    final was = old.views.indexOf(old.selected), now = widget.views.indexOf(widget.selected);
    if (was != now && was >= 0 && now >= 0) _dir = now > was ? 1 : -1;
  }

  void _end(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0, dx = _dx;
    _dx = 0;
    if (dx.abs() < _SwipeViews.far && (v.abs() < _SwipeViews.fast || dx.abs() < 16)) return;
    final i = widget.views.indexOf(widget.selected) + (dx < 0 ? 1 : -1);
    if (i < 0 || i >= widget.views.length) return;
    HapticFeedback.selectionClick();
    widget.onSelect(widget.views[i]);
  }

  @override
  Widget build(BuildContext context) => RawGestureDetector(
        behavior: HitTestBehavior.translucent,
        gestures: {
          _SidewaysAwayFromEdge: GestureRecognizerFactoryWithHandlers<_SidewaysAwayFromEdge>(
            _SidewaysAwayFromEdge.new,
            (r) => r
              ..onStart = ((_) => _dx = 0)
              ..onUpdate = ((d) => _dx += d.primaryDelta ?? 0)
              ..onEnd = _end
              ..onCancel = (() => _dx = 0),
          ),
        },
        child: ClipRect(child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          switchInCurve: Curves.easeOut,
          transitionBuilder: (child, a) => FadeTransition(opacity: a, child: SlideTransition(
              position: Tween(begin: Offset(0.12 * _dir, 0), end: Offset.zero).animate(a), child: child)),
          child: KeyedSubtree(key: ValueKey(widget.selected), child: widget.child),
        )),
      );
}

/// A sideways drag that doesn't start at the screen's left edge, where iOS's swipe back is.
class _SidewaysAwayFromEdge extends HorizontalDragGestureRecognizer {
  @override
  bool isPointerAllowed(PointerEvent event) => event.position.dx > 28 && super.isPointerAllowed(event);
}

/// Albums, Artists and Playlists (owner, 2026-12-03, the "Albums screen" mockup; Artists and Playlists "the same" the
/// same day): off-white paper with charcoal words, a back arrow, the title and Search in a bar, then [body].
class _ShelfPage extends StatelessWidget {
  const _ShelfPage({required this.c, required this.title, required this.body});
  final Collection c;
  final String title;
  final Widget body;

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: _statusFor(ink),
        child: Scaffold(
          backgroundColor: scr,
          body: _UnderBar(c: c, child: SafeArea(bottom: false, child: Column(children: [
            // at least 48 high, taller with a large text size: the title's top was cut at 3.1x, 62 pt in a 48 pt bar
            // (audit 2026-12-03, P1-3); the title grows to twice its size, as far as a word as long as "Playlists"
            // fits beside the arrow and Search on a 320 pt phone
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(children: [
                const SizedBox(width: 2),
                if (Navigator.canPop(context)) const BackArrow(colour: ink),
                Expanded(child: Semantics(header: true, namesRoute: true, child: Text(title,
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 2),
                    style: barTitle.copyWith(color: ink)))),
                IconButton(
                  tooltip: 'Search',
                  onPressed: () => _open(context, Search(c: c)),
                  icon: const SpcIcon(Glyph.search, size: 22, color: ink),
                ),
                const SizedBox(width: 8),
              ]),
            ),
            Expanded(child: body),
          ]))),
        ),
      );
}

/// One thing on a shelf: its cover, its title and the line under it, and what a screen reader hears.
class _ShelfItem {
  const _ShelfItem({required this.cover, required this.title, required this.sub,
      required this.label, required this.onTap, this.playing = false, this.c});
  final Widget Function(double side) cover;
  final String title, sub, label;
  final bool playing;
  final Collection? c;
  final VoidCallback onTap;
}

/// Shelves (owner, 2026-12-03; Artists and Playlists): square covers [across] to a row, all one size (owner, the same
/// day, later: "get rid of the varying card size everywhere"); under each its title (the live scope while it plays)
/// and one line (an artist's album count, a playlist's song count). [top] goes above the shelves (Playlists' New
/// playlist and Most played). Pulled down, [onRefresh].
class _Shelves extends StatelessWidget {
  const _Shelves({required this.items, this.top = const [], this.onRefresh, this.across = 3, this.label});
  final List<_ShelfItem> items;
  /// What the A-to-Z slider says at item i ([JumpBar]).
  final String? Function(int i)? label;
  final List<Widget> top;
  final Future<void> Function()? onRefresh;
  // three to a row in Albums and Artists (owner, 2026-12-03: two for a while the same day, then "go back to the three
  // album/artist view"), two in Playlists
  final int across;

  static const pad = 20.0;
  double get gap => across == 3 ? 6.0 : 10.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final width = box.maxWidth - 2 * pad - (across - 1) * gap;
        final rows = (items.length + across - 1) ~/ across;
        final mq = MediaQuery.paddingOf(context);
        Widget list(ScrollController ctl) => ListView.builder(
          controller: ctl,
          physics: const _Unhurried(parent: AlwaysScrollableScrollPhysics()),
          padding: EdgeInsets.only(bottom: pad + mq.bottom),
          itemCount: top.length + rows,
          itemBuilder: (context, n) {
            if (n < top.length) return top[n];
            final r = n - top.length;
            final row = items.sublist(r * across, math.min(items.length, (r + 1) * across));
            final side = (width / across).floorToDouble();
            return Padding(
              padding: const EdgeInsets.fromLTRB(pad, 18, pad, 0),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final (i, x) in row.indexed) ...[
                  if (i > 0) SizedBox(width: gap),
                  _ShelfCover(item: x, side: side),
                ],
              ]),
            );
          },
        );
        return JumpBar(count: items.length, label: label, top: 8, bottom: pad + mq.bottom, builder: (ctl) =>
            onRefresh == null ? list(ctl) : PullToRefresh(onRefresh: onRefresh!, colour: ink, child: list(ctl)));
      });
}

/// One thing on a shelf: its cover, then its title (with the live scope while it plays) and the line under it.
class _ShelfCover extends StatelessWidget {
  const _ShelfCover({required this.item, required this.side});
  final _ShelfItem item;
  final double side;

  @override
  Widget build(BuildContext context) {
    final x = item;
    final scale = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.6);
    return _Press(
      onTap: x.onTap,
      child: Semantics(
        button: true,
        label: x.label,
        excludeSemantics: true,
        child: SizedBox(
          width: side,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            x.cover(side),
            const SizedBox(height: 8),
            Row(children: [
              Flexible(child: Text(x.title, maxLines: 1, overflow: TextOverflow.ellipsis, textScaler: scale,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: ink, height: 1.25))),
              if (x.playing && x.c != null) ...[const SizedBox(width: 4),
                SizedBox.square(dimension: 12, child: FittedBox(child: _NowMark(c: x.c!, colour: ink)))],
            ]),
            const SizedBox(height: 2),
            Text(x.sub, maxLines: 1, overflow: TextOverflow.ellipsis, textScaler: scale,
                style: const TextStyle(fontSize: 12, color: ink2, height: 1.25)),
          ]),
        ),
      ),
    );
  }
}

/// Cards two to a row (an artist's albums; Albums, Artists and Playlists until they went on shelves, 2026-12-03).
class _CardGrid extends StatelessWidget {
  const _CardGrid({required this.count, required this.card, this.onRefresh, this.sections, this.label});
  final int count;
  /// What the A-to-Z slider says at card i ([JumpBar]): its letter, its decade …
  final String? Function(int i)? label;
  final Widget Function(int i) card;
  final Future<void> Function()? onRefresh;
  /// Headings over runs of cards, in order: each heading and how many cards follow it (Albums by year: decades).
  final List<(String, int)>? sections;

  static const gap = 12.0, pad = 16.0, under = 81.0;   // under the cover: the title, the line under it and the foot
  // (81, was 78: room for the foot on two lines on a narrow card, final re-check 2026-12-01)

  /// The cards' words: the wash's ink when on one, else the page's.
  static Color soft(BuildContext context) => _soft(context, _WashInk.of(context)) ?? ink2;

  /// How many cards to a row in [width]: two on a phone held upright, more where the screen is wider (sideways, a
  /// tablet), so a cover is never taller than the list it's in (audit 2026-12-03, P2-4: a 400 pt cover in 250 pt).
  static int across(double width) => math.max(2, ((width - 2 * pad + gap) / (200 + gap)).floor());

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final n = across(box.maxWidth);
        final side = (box.maxWidth - 2 * pad - (n - 1) * gap) / n;
        final mq = MediaQuery.paddingOf(context);
        final delegate = SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: n, crossAxisSpacing: gap,
            mainAxisSpacing: 18, mainAxisExtent: side + MediaQuery.textScalerOf(context).scale(under)
                + (_AlbumRow.large(context) ? MediaQuery.textScalerOf(context).scale(18) : 0));
        Widget run(int from, int count, {double top = 4, double bottom = 0}) => SliverPadding(
              padding: EdgeInsets.fromLTRB(pad, top, pad, bottom),
              sliver: SliverGrid.builder(gridDelegate: delegate, itemCount: count,
                  itemBuilder: (context, i) => _CardSide(side: side, child: card(from + i))),
            );
        final parts = <Widget>[];
        if (sections == null) {
          parts.add(run(0, count, bottom: pad + mq.bottom));
        } else {
          var from = 0;
          for (final (i, (heading, n)) in sections!.indexed) {
            parts.add(SliverToBoxAdapter(child: _Heading(heading)));
            parts.add(run(from, n, bottom: i == sections!.length - 1 ? pad + mq.bottom : 8));
            from += n;
          }
        }
        Widget grid(ScrollController ctl) => CustomScrollView(controller: ctl,
            physics: const _Unhurried(parent: AlwaysScrollableScrollPhysics()), slivers: [
          SliverToBoxAdapter(child: SizedBox(height: mq.top)),
          ...parts,
        ]);
        return JumpBar(count: count, label: label, colour: _inkIn(context), top: mq.top + 8, bottom: pad + mq.bottom,
            builder: (ctl) => onRefresh == null ? grid(ctl)
                : PullToRefresh(onRefresh: onRefresh!, colour: _inkIn(context), child: grid(ctl)));
      });
}

/// Album cards in rows, as Albums lays them out, inside a list of other things (Search's albums).
class _AlbumCardRows extends StatelessWidget {
  const _AlbumCardRows({required this.c, required this.albums});
  final Collection c;
  final List<Album> albums;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        const gap = _CardGrid.gap, pad = _CardGrid.pad;
        final n = _CardGrid.across(box.maxWidth), side = (box.maxWidth - 2 * pad - (n - 1) * gap) / n;
        final streaming = hasDeck(c);
        return Padding(
          padding: const EdgeInsets.fromLTRB(pad, 4, pad, 8),
          child: _CardSide(side: side, child: Column(children: [
            for (var i = 0; i < albums.length; i += n)
              Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  for (var j = i; j < i + n; j++) ...[
                    if (j > i) const SizedBox(width: gap),
                    SizedBox(width: side, child: j >= albums.length ? null : Builder(builder: (context) {
                      final a = c.latest(albums[j]);
                      return _Card(
                        cover: (side) => CoverArt(c: c, album: a, size: side, semantics: false),
                        title: a.title, playing: c.nowAlbum?.dir == a.dir, c: c,
                        sub: a.year.isEmpty ? a.artist : '${a.artist} · ${a.year}',
                        foot: _Where(album: a, colour: _CardGrid.soft(context), streaming: streaming,
                            away: c.outOfReach(a)),
                        actions: _albumSemantics(context, c, a),
                        dim: c.outOfReach(a),
                        onLongPress: () => _albumActions(context, c, a),
                        onTap: () => _open(context, AlbumScreen(c: c, album: a)),
                      );
                    })),
                  ],
                ]),
              ),
          ])),
        );
      });
}

/// Hands a card its cover's size.
class _CardSide extends InheritedWidget {
  const _CardSide({required this.side, required super.child});
  final double side;
  static double of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_CardSide>()!.side;
  @override
  bool updateShouldNotify(_CardSide old) => old.side != side;
}

/// One card: the cover square and full width (square corners), then the title (with the live scope while it plays),
/// a line under it and a foot (owner, 2026-11-16, as desktop flacmn's album cards; no rank number since 2026-11-17).
class _Card extends StatelessWidget {
  const _Card({required this.cover, required this.title, required this.sub, required this.onTap,
      this.foot, this.playing = false, this.c, this.actions, this.onLongPress, this.dim = false});
  final Widget Function(double side) cover;
  final String title, sub;
  final Widget? foot;
  final bool playing;
  final Collection? c;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;      // an album: its sheet (Play Next, Add to Queue …), as a song's
  final Map<CustomSemanticsAction, VoidCallback>? actions;
  final bool dim;                       // streamed from a Deck out of reach: its cover faded

  @override
  Widget build(BuildContext context) {
    final side = _CardSide.of(context), on = _WashInk.of(context) ?? ink, soft = _CardGrid.soft(context);
    return InkWell(
      highlightColor: on.withValues(alpha: 0.08),
      onTap: onTap,
      onLongPress: onLongPress == null ? null : () {
        HapticFeedback.mediumImpact();
        onLongPress!();
      },
      child: Semantics(button: true, customSemanticsActions: actions, child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
        dim ? Opacity(opacity: 0.4, child: cover(side)) : cover(side),
        const SizedBox(height: 12),                     // desktop's card: 12 under the cover, 16 / 13 / 12, lines 3 apart
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          // from about twice the text size the title takes two lines, as the rows' did (owner, 2026-11-09, audit P3)
          // a word wider than the card is set smaller rather than broken in the middle ("Homog / enic" at 2x: the UX
          // audit, R23); two lines from about twice the text size, as before
          Flexible(child: LayoutBuilder(builder: (context, box) {
            final base = TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: on, height: 1.2);
            return Text(title, maxLines: _AlbumRow.large(context) ? 2 : 1, overflow: TextOverflow.ellipsis,
                style: base.copyWith(fontSize: 16 * _wordFit(context, title, base, box.maxWidth)));
          })),
          if (playing && c != null) ...[const SizedBox(width: 6), SizedBox.square(dimension: 16,
              child: FittedBox(child: _NowMark(c: c!, colour: on)))],
        ]),
        const SizedBox(height: 3),
        Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: soft)),
        if (foot != null) ...[const SizedBox(height: 3), foot!],
      ])),
    );
  }
}

/// Said once, at the top of Albums and an album, until it's closed or a swipe has been used.
class _SwipeHint extends StatelessWidget {
  const _SwipeHint({required this.c});
  final Collection c;

  @override
  // on the page's own wash in its ink, a hairline under it (audit 2026-12-03, P3-9: a stone band across a coloured
  // album page)
  Widget build(BuildContext context) {
    final on = _inkIn(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: on.withValues(alpha: 0.18)))),
      child: Row(children: [
        SpcIcon(Glyph.swipe, size: 18, color: on),
        const SizedBox(width: 10),
        Expanded(
          child: Text('Swipe right: Add to Queue · left: Play Next',
              style: TextStyle(fontSize: 12, color: _soft(context, _WashInk.of(context)) ?? ink2)),
        ),
        IconButton(tooltip: 'Got it', icon: SpcIcon(Glyph.close, size: 18, color: on), onPressed: c.doneSwipeHint),
      ]),
    );
  }
}

class Artists extends StatelessWidget {
  const Artists({super.key, required this.c});
  final Collection c;

  /// Each artist with their albums and the album their row takes its cover and colour from: their most listened (their
  /// first, when none has been played).
  List<({String name, List<Album> albums, Album cover})> _rows() {
    final lib = c.shown;
    final ranked = {for (final (i, r) in c.albumsByListening().indexed) r.album.dir: i};
    return [
      for (final (name, idx) in c.artistsBy == 'albums' ? lib.artistsByCount() : lib.artists())
        if ([for (final ai in idx) lib.albums[ai]] case final albums)
          (name: name, albums: albums,
              cover: minBy(albums, (a) => ranked[a.dir] ?? ranked.length + albums.indexOf(a))),
    ];
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          // A to Z, as desktop flacmn's Artists (owner, 2026-11-17, the UX audit; most listened first until then)
          final rows = [for (final r in _rows()) (r: r)];
          return _ShelfPage(
            c: c, title: 'Artists',
            body: rows.isEmpty
                ? const _Empty()
                : Column(children: [
                    // A to Z, or the most albums first (2026-12-04, the feature audit); kept
                    _ViewSwitch(options: const {'name': 'A–Z', 'albums': 'Most albums'}, selected: c.artistsBy,
                        onSelect: (v) => c.browse(sort: v)),
                    Expanded(child: _SwipeViews(views: const ['name', 'albums'], selected: c.artistsBy,
                        onSelect: (v) => c.browse(sort: v), child: _Shelves(onRefresh: c.refresh,
                        label: (i) => c.artistsBy == 'albums' ? '${rows[i].r.albums.length}' : indexLetter(rows[i].r.name),
                        items: [
                    for (final (:r) in rows)
                      _ShelfItem(
                        cover: (side) => FutureBuilder<Uint8List?>(
                          future: c.artistImage(r.name, r.albums),
                          builder: (context, snap) => snap.data != null
                              ? ExcludeSemantics(child: Image.memory(snap.data!, width: side, height: side,
                                  fit: BoxFit.cover, cacheWidth: 384, gaplessPlayback: true,
                                  errorBuilder: (_, _, _) => CoverArt(c: c, album: r.cover, size: side)))
                              : CoverArt(c: c, album: r.cover, size: side, semantics: false),
                        ),
                        title: r.name, c: c,
                        playing: r.albums.any((a) => a.dir == c.nowAlbum?.dir),
                        sub: r.albums.length == 1 ? '1 album' : '${r.albums.length} albums',
                        label: '${r.name}, ${r.albums.length == 1 ? '1 album' : '${r.albums.length} albums'}',
                        onTap: () => _open(context, ArtistScreen(c: c, name: r.name, albums: r.albums)),
                      ),
                  ]))),
                  ]),
          );
        },
      );
}

/// The first of [xs] with the least [key].
T minBy<T>(List<T> xs, int Function(T) key) => xs.reduce((a, b) => key(b) < key(a) ? b : a);

/// An artist's albums.
class ArtistScreen extends StatelessWidget {
  const ArtistScreen({super.key, required this.c, required this.name, required this.albums});
  final Collection c;
  final String name;
  final List<Album> albums;

  // on a wash of their most listened album (their first, when none has been played), as their row in Artists is
  // (owner, 2026-11-02)
  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        // their albums as the library has them now: a rescan may have brought one (received) or taken one off
        final albums = [
          for (final a in this.albums.map((a) => c.artistOf(c.latest(a))?.albums).nonNulls.firstOrNull ?? this.albums)
            if (!c.outOfReach(c.latest(a))) a,       // a Deck out of reach: its albums gone, as in Albums
        ];
        return _Page(
          // on paper (owner, 2026-12-03: no album colour but on the album's own page)
          c: c, title: name, clear: true,
          // their albums as cards, as Albums (owner, 2026-11-16)
          body: _CardGrid(count: albums.length, label: (i) => c.latest(albums[i]).year.isEmpty ? null
              : c.latest(albums[i]).year, card: (i) {
            final a = c.latest(albums[i]);
            // as Albums' cards: no swipe, a press and hold for the album's sheet (audit 2026-12-03)
            return _Card(
              cover: (side) => CoverArt(c: c, album: a, size: side, semantics: false),
              title: a.title, sub: a.year, c: c, playing: c.nowAlbum?.dir == a.dir,
              foot: _Where(album: a, colour: _CardGrid.soft(context), streaming: hasDeck(c), away: c.outOfReach(a)),
              actions: _albumSemantics(context, c, a),
              dim: c.outOfReach(a),
              onLongPress: () => _albumActions(context, c, a),
              onTap: () => _open(context, AlbumScreen(c: c, album: a)),
            );
          }),
        );
      });
}

/// One album, held by the album itself rather than its place in the library, which a rescan can change.
class AlbumScreen extends StatelessWidget {
  const AlbumScreen({super.key, required this.c, required this.album});
  final Collection c;
  final Album album;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final a = c.latest(album), paths = [for (final t in a.tracks) t.path];
        final minutes = (a.total / 60).round();
        // the whole album on a watercolour wash of its own colour (owner, 2026-11-02), words in its ink
        final wash = scopeColour(a), on = inkOn(wash), detail = detailOn(wash);
        return _Page(
          // the back arrow off-white (owner, 2026-11-12, and again 2026-11-30), not the wash's ink; darkened only where
          // off-white can't be seen, an album with no cover (paper on paper, 1.00:1) or a light one, to 3:1 (owner,
          // 2026-12-03, the audit's P1-2: `backOn`)
          c: c, title: '', wash: wash, back: backOn(wash),
          // clear of the see-through bar over the wash (the status bar and the bar are in the page's top padding)
          body: Builder(builder: (context) => ListView(
              padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top,
                  bottom: 16 + MediaQuery.paddingOf(context).bottom), children: [
            if (c.swipeHint) _SwipeHint(c: c),
            // (owner, 2026-11-16, the desktop's album page on the phone) the cover larger, the title and artist on the
            // left, the details under them, then Play
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
              child: LayoutBuilder(builder: (context, box) {
                // the words left-aligned again (owner, 2026-11-30, after trying the build: "the phone app should go back
                // to its previous left aligned album view"; centred from 2026-11-16, commit a062e57, until then)
                return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  // at about twice the text size and up the cover gives way, so the title and a song still show on the
                  // first screen (it was the whole screen at 3.1x: the UX audit, R23)
                  Center(child: CoverArt(c: c, album: a, size: math.min(math.min(box.maxWidth, 520),
                      _AlbumRow.large(context) ? MediaQuery.sizeOf(context).height * 0.32 : double.infinity))),
                  const SizedBox(height: 18),
                  // the old layout again, centred (owner, 2026-11-30: "go back to the old layout but get rid of the green
                  // dot for quality"): the title and the artist, then the year and length with the quality and format as
                  // one plain mono line, no dot
                  Column(children: [
                    // whole at about twice the text size and up, where two lines cut it (audit 2026-12-03)
                    Text(a.title, textAlign: TextAlign.center, maxLines: _AlbumRow.large(context) ? null : 2,
                        overflow: _AlbumRow.large(context) ? null : TextOverflow.ellipsis,
                        style: TextStyles.title.copyWith(color: on)),
                    const SizedBox(height: 2),
                    TapArea(button: true, child: InkWell(           // as large as a touch target, drawn as one line
                      onTap: () {
                        final found = c.artistOf(a);
                        if (found != null) _open(context, ArtistScreen(c: c, name: found.name, albums: found.albums));
                      },
                      child: Padding(padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Text(a.artist, textAlign: TextAlign.center,       // a link: underlined, on the wash
                              style: TextStyle(fontSize: 17, color: on, decoration: TextDecoration.underline,
                                  decorationColor: detail))),
                    )),
                    const SizedBox(height: 6),
                    // one line of text, wrapping as words do; each "·" held to the fact after it by a non-breaking
                    // space, so a line never ends on one (final UX pass F9; audit 2026-12-03, P3-8: it still could);
                    // touches pass through to the artist link above it
                    IgnorePointer(child: Text(() {
                      final shown = shownQuality(a.quality, albumLabels.of(a.dir));
                      return [if (a.year.isNotEmpty) a.year, minutes > 0 ? '$minutes${nb}min' : fmtTime(a.total), shown.word,
                        if (shown.source.isNotEmpty) shown.source, withUnits(a.fmt), if (sentSmaller(a.dir)) 'sent smaller',
                        if (shown.note.isNotEmpty) shown.note,
                        // where it is, here and not on its card (owner, 2026-12-04): on the phone, once a deck streams
                        // (a streamed album says so in the row under this, with Download)
                        if (a.player.isEmpty && hasDeck(c)) 'Downloaded'].join(' ·$nb');
                    }(), textAlign: TextAlign.center, style: TextStyles.label.copyWith(color: detail))),
                  ]),
                  if (a.player.isNotEmpty) _OnPlayer(c: c, album: a),
                  const SizedBox(height: 16),
                  // Play, and beside it a … for Play Next and Add to Queue (owner, 2026-11-16: in the album, not on its card)
                  Row(children: [Expanded(child: SizedBox(
                    height: 50,
                    // outlined in the wash's ink, as More beside it and desktop's album page (owner, 2026-11-30; a
                    // watercolour of the ink with the words in the album's colour until then); 2 px corners, desktop's
                    // and the brand's (square from 2026-11-16 to 11-30)
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(backgroundColor: Colors.transparent, foregroundColor: on,
                          overlayColor: on, side: BorderSide(color: on, width: 1.2), shape: cornered,
                          textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, fontFamily: font)),
                      onPressed: () {
                        c.play(paths);
                        openNowPlaying(Navigator.of(context), c);
                      },
                      icon: const SpcIcon(Glyph.play), label: const Text('Play'),
                    ),
                  )),
                    // Shuffle beside Play (owner, 2026-12-09: "shuffle should be added outside of the queue"),
                    // outlined as Play and More
                    if (paths.length > 1) ...[
                      const SizedBox(width: 8),
                      SizedBox.square(dimension: 50, child: OutlinedButton(
                          style: OutlinedButton.styleFrom(backgroundColor: Colors.transparent, foregroundColor: on,
                              overlayColor: on, side: BorderSide(color: on, width: 1.2), shape: cornered,
                              padding: EdgeInsets.zero),
                          onPressed: () {
                            c.playShuffled(paths);
                            openNowPlaying(Navigator.of(context), c);
                          },
                          child: SpcIcon(Glyph.shuffle, color: on, semanticLabel: 'Shuffle ${a.title}'),
                        )),
                    ],
                    const SizedBox(width: 8),
                    SizedBox.square(dimension: 50, child: DecoratedBox(
                        decoration: BoxDecoration(border: Border.all(color: on, width: 1.2),   // desktop's outlined More
                            borderRadius: const BorderRadius.all(Radius.circular(corner))),
                        child: _MoreButton(c: c, paths: paths, what: a.title, album: a, colour: on))),
                  ]),
                ]);
              }),
            ),
            // the songs straight on the wash, a hairline between them (owner, 2026-11-02: no lighter steps)
            for (var t = 0; t < a.tracks.length; t++) ...[
              // a heading over each disc of an album on more than one, as desktop's (a tester, release 2026-12, T8)
              if (a.tracks.map((x) => x.disc).toSet().length > 1 && (t == 0 || a.tracks[t].disc != a.tracks[t - 1].disc))
                _Heading('Disc ${a.tracks[t].disc}', ink: on),
              _queueSwipe(context, c, [a.tracks[t].path], _TrackRow(c: c, album: a, index: t,
                  onTap: () => c.play(paths, t)), background: Colors.transparent),
            ],
            // Connections on the album's wash too, in its ink (owner, 2026-11-10: "make the connections section the
            // same color as the album"; a sheet of paper until then)
            if (showConnections) _Connections(c: c, album: a),
          ])),
        );
      },
    );
  }
}

/// Connections is hidden for now (owner, 2026-11-25: work in progress, hidden on desktop too). Set this to true to
/// bring the section back at the foot of an album; everything behind it still runs.
const showConnections = false;

/// flacmn deck stays out of sight until one is paired (owner, 2026-11-25: "I want all the flacmn deck stuff to be
/// turned off by default", and "Add a device" in Settings › Devices "so that when someone gets the deck they can find
/// it there"). Home's deck row and Play on already need a paired deck on this Wi-Fi.
bool hasDeck(Collection c) => c.streamer?.paired.isNotEmpty ?? false;   // paired now, not only remembered

/// Connections, at the foot of an album: the albums nearest it by the people who made them, from the listening matrix
/// desktop flacmn sends (connections.dart), each with who links them. One of yours on the phone opens; the others (by
/// the same people, not in your library) are shown fainter. Nothing at all before desktop flacmn has built Connections.
class _Connections extends StatelessWidget {
  const _Connections({required this.c, required this.album});
  final Collection c;
  final Album album;

  @override
  Widget build(BuildContext context) {
    final m = c.matrix, i = m?.find(album.artist, album.title);
    if (m == null || i == null) return const SizedBox.shrink();
    final near = m.nearby(i, max: 5);
    if (near.isEmpty) return const SizedBox.shrink();
    final on = _inkIn(context);
    return DecoratedBox(
      decoration: BoxDecoration(border: Border(top: BorderSide(color: on.withValues(alpha: 0.14)))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.fromLTRB(24, 24, 24, 6), child: Semantics(header: true, label: 'Connections',
            excludeSemantics: true, child: Text('CONNECTIONS', style: TextStyles.caption.copyWith(color: _detailIn(context))))),
        for (final n in near) _ConnectionRow(c: c, n: n),
      ]),
    );
  }
}

class _ConnectionRow extends StatelessWidget {
  const _ConnectionRow({required this.c, required this.n});
  final Collection c;
  final Connection n;

  @override
  Widget build(BuildContext context) {
    final mine = n.own ? c.library.albums.where((a) =>
        plainName(a.artist) == plainName(n.artist) && plainName(a.title) == plainName(n.title)).firstOrNull : null;
    final via = n.via.take(2).map((v) => v.role == 'artist' ? v.name : '${v.name} (${roleNames[v.role]?.toLowerCase()})');
    final on = _inkIn(context);
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 9),
      child: Opacity(
        opacity: mine != null ? 1 : 0.6,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(n.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyles.row.copyWith(color: on)),
          const SizedBox(height: 2),
          Text([n.artist, if (via.isNotEmpty) 'via ${via.join(', ')}'].join(' · '), maxLines: 1,
              overflow: TextOverflow.ellipsis, style: TextStyles.detail.copyWith(color: _detailIn(context))),
        ]),
      ),
    );
    return mine == null ? row : InkWell(onTap: () => _open(context, AlbumScreen(c: c, album: mine)),
        highlightColor: on.withValues(alpha: 0.12), child: row);
  }
}

/// "flacmn stream": the wordmark, then the word, the word's baseline on the foot of the wordmark's letters (the SVG's
/// box runs a little below them, 6.4 % of its height). Laid out as tall as the wordmark's letters, from the top of its
/// "f" to their foot, so whatever centres it (Download beside it on an album's page, a row's tag in Albums) centres
/// what's seen (owner, 2026-11-09: "the bottom of stream lined up with the bottom of flacmn and both centered on the
/// download button").
class StreamMark extends StatelessWidget {
  const StreamMark({super.key, required this.colour, this.height = 13, this.word = 'stream', this.wordStyle});
  final Color colour;
  final double height;          // the wordmark's box
  final String word;
  final TextStyle? wordStyle;   // the word's own face and size (a list's line), else the words' face to match height

  // where the letters sit in assets/flacmn-charcoal.svg's 7.196-high box: the top of the "f" and the letters' foot
  static const _top = 0.538 / 7.196, _foot = 6.736 / 7.196;

  @override
  Widget build(BuildContext context) => _InkBox(
        height: height * (_foot - _top),
        child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic, children: [
          _SetBaseline(baseline: height * _foot,
              child: createCompatVectorGraphic(loader: const AssetBytesLoader('assets/flacmn-charcoal.svg'),
                  height: height, colorFilter: ColorFilter.mode(colour, BlendMode.srcIn))),
          SizedBox(width: height * 0.3),
          Text(word, style: wordStyle ?? TextStyle(fontSize: height * 15 / 13, color: colour, height: 1)),
        ]),
      );
}

/// Its child as it is, with its baseline at [baseline] from its top (a picture has none of its own, and [Baseline]
/// would put the picture's bottom on it).
class _SetBaseline extends SingleChildRenderObjectWidget {
  const _SetBaseline({required this.baseline, super.child});
  final double baseline;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSetBaseline(baseline);

  @override
  void updateRenderObject(BuildContext context, _RenderSetBaseline renderObject) => renderObject.baseline = baseline;
}

class _RenderSetBaseline extends RenderProxyBox {
  _RenderSetBaseline(this._baseline);
  double _baseline;
  set baseline(double v) {
    if (v == _baseline) return;
    _baseline = v;
    markNeedsLayout();
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) => _baseline;
}

/// Its child laid out freely and drawn with its baseline at [height], taking [height] (the ink above the baseline)
/// as its own: the room under the baseline, which "stream" doesn't use, isn't counted.
class _InkBox extends SingleChildRenderObjectWidget {
  const _InkBox({required this.height, super.child});
  final double height;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderInkBox(height);

  @override
  void updateRenderObject(BuildContext context, _RenderInkBox renderObject) => renderObject.height = height;
}

class _RenderInkBox extends RenderShiftedBox {
  _RenderInkBox(this._height) : super(null);
  double _height;
  set height(double v) {
    if (v == _height) return;
    _height = v;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    final c = child!..layout(constraints.loosen(), parentUsesSize: true);
    final base = c.getDistanceToBaseline(TextBaseline.alphabetic) ?? c.size.height;
    (c.parentData! as BoxParentData).offset = Offset(0, _height - base);
    size = constraints.constrain(Size(c.size.width, _height));
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) => _height;
}

/// An album streamed from flacmn deck says so, with Download to keep it on the phone (into From flacmn), the mn's
/// dots filling as it arrives.
class _OnPlayer extends StatelessWidget {
  const _OnPlayer({required this.c, required this.album});
  final Collection c;
  final Album album;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: c.receiver,
        builder: (context, _) {
          final r = c.receiver, here = r.downloading == album.dir;
          final on = _WashInk.of(context) ?? ink;       // in the album wash's ink, as everything on it (owner, 2026-11-02)
          // Download is drawn 34 high; the TapAreas make its touch 44 or 48 (a box only takes touches inside itself, hence
          // one round the whole and one round the row it's in)
          return TapArea(semantics: false, min: 60, child: Column(mainAxisSize: MainAxisSize.min, children: [
            const SizedBox(height: 6),
            TapArea(semantics: false, child: Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, children: [
              // "flacmn stream", the wordmark then the word, beside Download (owner, 2026-10-30); the word's foot on the
              // wordmark's and the pair centred on Download (owner, 2026-11-09)
              Semantics(
                label: 'Streams from ${shownName(album.player)}',
                child: ExcludeSemantics(child: StreamMark(colour: on, height: 13)),
              ),
              if (here)
                MnDots(width: 28, progress: r.downloaded, colour: on, label: 'Downloading')
              else
                TapArea(child: OutlinedButton(                  // an outline pill (owner, 2026-10-29), in the ink
                  onPressed: r.downloading == null ? () => r.download(album) : null,
                  style: OutlinedButton.styleFrom(foregroundColor: on, shape: cornered,
                      side: BorderSide(color: on, width: 1.2),
                      padding: const EdgeInsets.symmetric(horizontal: 16), minimumSize: const Size(44, 34),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, fontFamily: font)),
                  child: Text('Download · ${_bytes(album.size)}'),
                )),
              // the last try found no way to it: said before Play is tapped (audit 2026-12-03)
              if (!here && c.outOfReach(album) && r.downloadFailed?.dir != album.dir)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('${shownName(album.player)}: out of reach', textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 13, color: on)),
                ),
              if (!here && r.downloadFailed?.dir == album.dir)   // said here: Receive's line isn't on this page
                Container(
                  width: double.infinity,           // a line of its own under Download
                  padding: const EdgeInsets.only(top: 6),
                  child: Semantics(liveRegion: true, child: Text(r.downloadFailed!.message, textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 13, color: on))),
                ),
            ])),
          ]));
        },
      );
}

/// One of an album's songs, on the album's wash: the title (bold while it plays, with a small live scope beside its
/// length) and the length, in the wash's ink; no number (owner, 2026-11-02). A long press gives its actions (Play Next, Add to Queue, Add to Playlist, the artist); a swipe right queues
/// it, left plays it next.
class _TrackRow extends StatelessWidget {
  const _TrackRow({required this.c, required this.album, required this.index, required this.onTap});
  final Collection c;
  final Album album;
  final int index;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // c.isNow: also the song playing from flacmn deck once its album is downloaded (owner, 2026-11-10)
    final t = album.tracks[index], playing = c.isNow(t.path);
    final wash = scopeColour(album), on = inkOn(wash), detail = detailOn(wash);
    return Semantics(
      customSemanticsActions: {
        CustomSemanticsAction(label: 'More for ${t.title}'): () =>
            _songActions(context, c, [t.path], t.title, album: album, track: t),
      },
      child: InkWell(
        onTap: onTap,
        // a press darkens the album's wash a little, as an album's row does, never the stone grey (owner, 2026-11-10:
        // "tracks still turn white when you hold them … the color is kept")
        highlightColor: on.withValues(alpha: 0.14),
        onLongPress: () {
          HapticFeedback.mediumImpact();
          _songActions(context, c, [t.path], t.title, album: album, track: t);
        },
        child: Semantics(button: true, child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(horizontal: 24),
          decoration: BoxDecoration(border: Border(top: BorderSide(color: on.withValues(alpha: 0.14)))),
          child: Row(children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(t.title, style: TextStyle(fontSize: 17, letterSpacing: -0.3, color: on,
                      fontWeight: playing ? FontWeight.w700 : FontWeight.w400)),     // the song playing in bold
                  if (t.artist.isNotEmpty)        // a compilation's or a guest's song: who it's by
                    Text(t.artist, style: TextStyle(fontSize: 13, color: detail)),
                ]),
              ),
            ),
            if (playing) ...[
              // the song playing: a small live XY scope in the album's colour (owner, 2026-10-27); paused, a solid dot
              // in the same colour (owner, 2026-10-28). Beside the time since the songs lost their numbers (2026-11-02)
              _NowMark(c: c, colour: on),
              const SizedBox(width: 10),
            ],
            if (c.isLiked(t.path)) ...[             // liked: a small filled heart in the ink (owner, 2026-11-25)
              SpcIcon(Glyph.heartFilled, size: 14, color: detail, semanticLabel: 'Liked'),
              const SizedBox(width: 10),
            ],
            Text(fmtTime(t.dur), style: TextStyles.label.copyWith(fontSize: 13, color: detail)),
          ]),
        )),
      ),
    );
  }
}

/// What's playing: the cover, the song's details and what it's playing at, the waveform, then the controls: the output
/// picker (AirPlay), previous, play/pause, next and the queue (owner, 2026-11-10).
class NowPlaying extends StatefulWidget {
  const NowPlaying({super.key, required this.c});
  final Collection c;

  @override
  State<NowPlaying> createState() => _NowPlayingState();
}

class _NowPlayingState extends State<NowPlaying> {
  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    // the whole page is a watercolour wash of the album's colour, as an album's page is (owner, 2026-11-02), its words
    // and buttons in the wash's ink
    return ListenableBuilder(listenable: c, builder: (context, _) {
    final w = c.nowAlbum == null ? null : scopeColour(c.nowAlbum!);
    final on = w == null ? ink : inkOn(w), detail = w == null ? ink2 : detailOn(w);
    final page = Scaffold(
      backgroundColor: w == null ? null : Colors.transparent,
      extendBodyBehindAppBar: w != null,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        backgroundColor: w == null ? null : Colors.transparent,
        systemOverlayStyle: w == null ? null : _statusFor(on),
        leading: BackArrow(colour: on),      // back, as every other page (owner, 2026-10-29: not down); one arrow (P2-2)
        actions: [
          if (c.nowPath != null)                   // Play Next, Add to Queue, Add to Playlist, the artist, for this song
            _MoreButton(c: c, paths: [c.nowPath!], what: c.nowTrack?.title ?? '', colour: on),
          const SizedBox(width: 4),
        ],
      ),
      body: ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          final a = c.nowAlbum, t = c.nowTrack, e = c.engine;
          if (a == null) return const _Empty(text: 'Nothing playing');
          final rate = e.outputRate > 0 && e.fileRate > 0 && e.outputRate != e.fileRate
              ? ' · out at ${_kHz(e.outputRate)}'
              : '';
          final left = c.queue.length - e.index - 1;
          final sent = c.nowPath == null ? null : c.streamer?.sentAs(c.nowPath!);
          // what's playing: what flacmn deck sent (a smaller copy, at the Streaming quality), else the file's own
          // format, every number with its unit (owner, 2026-11-10: "put 'Playing at <file quality>'", no Lossy or
          // Lossless word, no source label)
          final fmt = withUnits(sent ?? (t == null || t.fmt.isEmpty ? a.fmt : t.fmt));
          // on flacmn deck: where it plays, the file as it is on the deck's drive
          final where = c.onDeck ? 'Playing on ${shownName(c.deckName ?? 'Deck')} at ' : 'Playing at ';
          final lossy = sent == null ? (t == null || t.quality.isEmpty ? a.quality : t.quality) == 'lossy'
              : sent.startsWith('AAC');
          // sideways (two columns, below) the title keeps to one line, so the controls fit under it unscrolled
          final screen = MediaQuery.sizeOf(context);
          final sideways = screen.width > screen.height && screen.width >= 560;
          final liked = c.nowPath != null && c.isLiked(c.nowPath!);
          final large = _AlbumRow.large(context);
          final details = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            // the title, and the heart at its right (Liked songs, owner 2026-11-25): an outline, filled in the ink
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              // whole from about twice the text size, upright (audit 2026-12-03: "A song with …" at 3.1x); the page
              // scrolls there already
              Expanded(child: Text(t?.title ?? '', maxLines: sideways ? 1 : large ? null : 2,
                  overflow: large && !sideways ? null : TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: on, letterSpacing: -0.3))),
              if (c.nowPath != null)
                Transform.translate(offset: const Offset(10, -6), child: IconButton(
                  key: const ValueKey('like'),
                  iconSize: 26, color: on, tooltip: liked ? 'Unlike' : 'Like',
                  isSelected: liked,
                  constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                  onPressed: () {
                    HapticFeedback.selectionClick();
                    c.toggleLiked(c.nowPath!);
                  },
                  icon: SpcIcon(liked ? Glyph.heartFilled : Glyph.heart),
                )),
            ]),
            const SizedBox(height: 4),
            // the artist and the album on one line when both fit, "Artist · Album"; otherwise a line each so both run
            // the full width before the "…" (owner, 2026-10-28). Each opens its screen. (The TapArea passes a touch
            // just above or below the line on to it.)
            TapArea(semantics: false, child: LayoutBuilder(builder: (context, box) {
              final style = TextStyle(fontSize: 17, color: detail);
              final by = t?.by(a) ?? a.artist;
              // each a link (a button to a screen reader) as large as a touch target, though drawn as one line
              final artist = TapArea(button: true, child: InkWell(
                onTap: () {
                  final found = c.artistOf(a);
                  if (found != null) _open(context, ArtistScreen(c: c, name: found.name, albums: found.albums));
                },
                child: Text(by, maxLines: large ? null : 1, overflow: large ? null : TextOverflow.ellipsis, style: style),
              ));
              final album = TapArea(button: true, child: InkWell(
                onTap: () => _open(context, AlbumScreen(c: c, album: a)),
                child: Text(a.title, maxLines: large ? null : 1, overflow: large ? null : TextOverflow.ellipsis,
                    style: style),
              ));
              // measured in the font the Text widgets use (the theme's), not the platform's default
              final one = TextPainter(text: TextSpan(text: '$by · ${a.title}',
                      style: DefaultTextStyle.of(context).style.merge(style)), maxLines: 1,
                  textScaler: MediaQuery.textScalerOf(context), textDirection: TextDirection.ltr)
                ..layout(maxWidth: box.maxWidth);
              final fits = !one.didExceedMaxLines;
              one.dispose();
              return fits
                  ? Row(children: [artist, Text(' · ', style: style), Flexible(child: album)])
                  // 8 pt between the two lines, so each takes its own touch (audit P7)
                  : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [artist, const SizedBox(height: 8), album]);
            })),
            const SizedBox(height: 8),
            // this song's own format (a playlist can mix them), with the quality's dot (green, grey for lossy)
            if (fmt.isNotEmpty)
              Semantics(
                label: '$where$fmt${c.onDeck ? '' : rate.replaceAll(' · ', ', ')}', excludeSemantics: true,
                child: Row(children: [
                  Container(width: 7, height: 7,
                      decoration: BoxDecoration(color: lossy ? faint : green, shape: BoxShape.circle)),
                  const SizedBox(width: 6),
                  Flexible(child: Text('$where$fmt${c.onDeck ? '' : rate}', key: const ValueKey('playing-at'),
                      maxLines: large ? 3 : 1,
                      overflow: TextOverflow.ellipsis, style: TextStyles.label.copyWith(color: detail))),
                ]),
              ),
          ]);
          // the cover is the page's full width, or smaller where the screen is short; the details follow it, then the
          // waveform, centred between the quality row and the controls (owner, 2026-10-28), then the controls. Spare
          // height goes under the controls, so everything sits fairly high (owner, 2026-10-27).
          final scale = MediaQuery.textScalerOf(context);
          // the gap above the waveform matches what shows between its tallest bar and the play button (the bars' 4 px
          // margin, the times and 8)
          final wave = 2 + scale.scale(12) * 1.4 + 8;
          // on a short screen (a large text size) the cover keeps [minFill] and the page scrolls
          final controls = Column(mainAxisSize: MainAxisSize.min, children: [
            details,
            SizedBox(height: wave.clamp(8.0, 60.0)),
            // on the wash, played in its ink and the rest a faint ink
            ListenableBuilder(       // the place moves four times a second: only the scrubber follows it
              listenable: c.progress,
              builder: (context, _) => Scrubber(c: c, path: c.nowPath!, colour: w == null ? scopeColour(a) : on,
                  position: c.engine.position, duration: c.engine.duration, playing: c.engine.playing,
                  rest: w == null ? line : on.withValues(alpha: 0.25), times: detail, picked: on),
            ),
            const SizedBox(height: 8),
            // the output picker and the queue either side of the skip buttons (owner, 2026-11-10: "move the AirPlay and
            // the queue button to the left and right, respectively, of the skip buttons"); smaller only where they
            // don't fit (a 320 pt phone)
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                // where it plays: the speaker button (iOS always; elsewhere only with a deck to pick, else an empty
                // place, so play stays in the middle)
                defaultTargetPlatform == TargetPlatform.iOS || c.onDeck || c.deckRemote != null
                    ? _Speakers(c: c, colour: on) : const SizedBox.square(dimension: 44),
                const SizedBox(width: 12),
                IconButton(iconSize: 34, color: on, tooltip: 'Previous', onPressed: c.previous,
                    constraints: const BoxConstraints(minWidth: 56, minHeight: 56),
                    icon: const SpcIcon(Glyph.previous)),
                const SizedBox(width: 20),
                Semantics(
                  button: true, label: c.playing ? 'Pause' : 'Play',
                  // a charcoal circle (the album's colour was tried, owner 2026-10-28), painted as a watercolour
                  // wash (owner, 2026-11-02); no ripple or highlight on a press (owner, 2026-10-27)
                  // (on the album's wash, the wash's ink with the album's colour for its mark)
                  child: ClipOval(child: CustomPaint(painter: Watercolor(on, 5), child: Material(
                    type: MaterialType.transparency,
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      splashFactory: NoSplash.splashFactory,
                      highlightColor: Colors.transparent,
                      onTap: c.toggle,
                      child: SizedBox.square(dimension: 72, child: c.waiting     // fetching from flacmn deck
                          ? Center(child: MnDots(width: 36, colour: w ?? scr, label: 'Fetching the song'))
                          : SpcIcon(c.playing ? Glyph.pause : Glyph.play, size: 38, color: w ?? scr)),
                    ),
                  ))),
                ),
                const SizedBox(width: 20),
                IconButton(iconSize: 34, color: on, disabledColor: w == null ? line : on.withValues(alpha: 0.3),
                    tooltip: 'Next',
                    constraints: const BoxConstraints(minWidth: 56, minHeight: 56),
                    onPressed: c.hasNext ? c.next : null, icon: const SpcIcon(Glyph.next)),
                const SizedBox(width: 12),
                IconButton(color: on, iconSize: 26, tooltip: left > 0 ? 'Queue, $left after this' : 'Queue',
                    constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                    onPressed: () => _open(context, UpNext(c: c)), icon: const SpcIcon(Glyph.upNext)),
              ]),
            ),
            // on flacmn deck: its volume, and why it didn't do something (where it plays is the speaker button's)
            if (c.onDeck) _OnDeck(c: c, on: on, detail: detail),
          ]);
          return SafeArea(child: LayoutBuilder(builder: (context, page) {
            // sideways: two columns, the cover on the left, the details, waveform and controls on the right, all on
            // screen (owner, 2026-11-09, audit P2)
            if (page.maxWidth > page.maxHeight && page.maxWidth >= 560) {
              final side = math.min(page.maxHeight - 24, page.maxWidth * 0.42);
              return Row(children: [
                Padding(padding: const EdgeInsets.fromLTRB(24, 12, 0, 12), child: Center(
                    child: CoverArt(c: c, album: a, size: side))),
                Expanded(child: Center(child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(24, 8, 24, 8), child: controls))),
              ]);
            }
            return FillOrScroll(fillFirst: true, minFill: 120,
              fill: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: LayoutBuilder(builder: (context, box) {
                    final side = math.min(box.maxWidth - 24, box.maxHeight);
                    // 12 pt in from each side (owner, 2026-10-28); the spare height above and below it, two fifths
                    // above, so the cover comes down from the top bar and the gap to the title isn't all below it
                    // (owner, 2026-11-10: "the album cover can move down as well. There is an awkward spacing
                    // between the cover and title"; until then it sat just under the bar, the spare all below)
                    // no shadow round it (owner, 2026-11-02: it read as a bleed on the wash)
                    return Align(alignment: const Alignment(0, -0.2), child: CoverArt(c: c, album: a, size: side));
                  }),
                ),
              // 24 kept free under the controls, so they never sit at the bottom: on a short screen the cover gives
              // way (owner, 2026-10-28: "the controls are too low"; 40 until the owner, 2026-11-10: "the song
              // title down to the play pause row can move down slightly")
              fixed: Padding(padding: const EdgeInsets.fromLTRB(24, 16, 24, 24), child: controls),
            );
          }));
        },
      ),
    );
    return w == null ? AnnotatedRegion<SystemUiOverlayStyle>(value: _statusFor(ink), child: page)
        : CustomPaint(painter: Watercolor(w, c.nowAlbum!.title.hashCode ^ w.toARGB32()), child: page);
    });
  }
}

/// Shuffle, repeat and the sleep timer, in a row under the song playing in the Queue (owner, 2026-12-04: added, then
/// "I want these all in the queue view"). Off they're the ink faint; on, the full ink with a dot under, so it shows by
/// shape as well as by strength. Repeat goes off, all, song; it isn't there on flacmn deck, which has no repeat. The
/// sleep timer's time left counts down beside the moon each second ("14:59", "End of song"); a tap sets, changes or
/// stops it.
class _Modes extends StatefulWidget {
  const _Modes({required this.c});
  final Collection c;

  @override
  State<_Modes> createState() => _ModesState();
}

class _ModesState extends State<_Modes> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && widget.c.sleepLeft != null) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.c, on = _inkIn(context), r = c.repeat, left = c.sleepLeft;
    // the time left, or the song's or album's end, beside the moon; null when off (or just run out)
    final sleep = switch (c.sleepTimer?.at) {
      null => null,
      SleepAt.song => 'End of song',
      SleepAt.album => 'End of album',
      SleepAt.time => left == null || left == Duration.zero ? null : Collection.timeLeft(left),
    };
    Widget mode(Glyph g, bool lit, String label, VoidCallback tap, Key key, {String? words}) => Semantics(
          toggled: lit, button: true, label: label, excludeSemantics: true,
          child: InkResponse(
            key: key, onTap: () {
              HapticFeedback.selectionClick();
              tap();
            },
            radius: 22, highlightColor: Colors.transparent, splashFactory: NoSplash.splashFactory,
            child: ConstrainedBox(constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    const SizedBox(height: 7),
                    SpcIcon(g, size: 22, color: lit ? on : on.withValues(alpha: 0.45)),
                    const SizedBox(height: 3),
                    Container(width: 4, height: 4,
                        decoration: BoxDecoration(color: lit ? on : Colors.transparent, shape: BoxShape.circle)),
                  ]),
                  if (words != null) ...[
                    const SizedBox(width: 6),
                    Text(words, key: const ValueKey('sleep-left'), style: TextStyles.label.copyWith(color: on)),
                    const SizedBox(width: 4),
                  ],
                ])),
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
      child: Wrap(spacing: 20, children: [
        mode(Glyph.shuffle, c.shuffle, c.shuffle ? 'Shuffle, on' : 'Shuffle, off', c.toggleShuffle,
            const ValueKey('shuffle')),
        if (!c.onDeck)                      // flacmn deck has no repeat: its queue ends where it ends
          mode(r == Repeat.one ? Glyph.repeatOne : Glyph.repeat, r != Repeat.off,
              switch (r) { Repeat.off => 'Repeat, off', Repeat.all => 'Repeat, all', Repeat.one => 'Repeat, song' },
              c.cycleRepeat, const ValueKey('repeat')),
        mode(Glyph.sleep, sleep != null, sleep == null ? 'Sleep timer, off' : 'Sleep timer, $sleep',
            () => unawaited(_sleepSheet(context, c)), const ValueKey('sleep'), words: sleep),
      ]),
    );
  }
}

/// The sleep timer's choices (2026-12-04), from the Queue's moon: a time, then a fade
/// of 5 s and a pause; or the end of the song or the album playing; or off.
Future<void> _sleepSheet(BuildContext context, Collection c) async {
  final a = c.nowAlbum, wash = a == null ? null : scopeColour(c.latest(a)), on = wash == null ? ink : inkOn(wash);
  final r = await _sheet<({SleepAt? at, int minutes})>(context,
    title: 'Sleep timer', detail: c.sleepWords ?? 'Fades out, then pauses',
    art: SpcIcon(Glyph.sleep, size: 28, color: on), wash: wash,
    acts: [
      for (final m in const [15, 30, 45, 60])
        (icon: Glyph.clock, label: '$m min', value: (at: SleepAt.time, minutes: m), colour: on),
      if (!c.onDeck) ...[                 // the Deck doesn't say when a song ends in time: only a time there
        (icon: Glyph.sleep, label: 'End of song', value: (at: SleepAt.song, minutes: 0), colour: on),
        (icon: Glyph.sleep, label: 'End of album', value: (at: SleepAt.album, minutes: 0), colour: on),
      ],
      if (c.sleepTimer != null) (icon: Glyph.close, label: 'Off', value: (at: null, minutes: 0), colour: on),
    ],
  );
  if (r != null) await c.setSleep(r.value.at, minutes: r.value.minutes);
}

class Playlists extends StatelessWidget {
  const Playlists({super.key, required this.c});
  final Collection c;

  // on paper as Albums and Artists, its playlists on shelves (owner, 2026-12-03: "do the same for the artists and
  // playlists view"; on Home's wash, with cards, until then)
  @override
  Widget build(BuildContext context) => _ShelfPage(c: c, title: 'Playlists', body: ListenableBuilder(
        listenable: c,
        // New playlist and Most played as rows, then the playlists on shelves
        builder: (context, _) => _Shelves(across: 2, top: [
          _Row(
            leading: const SpcIcon(Glyph.add, color: ink),
            title: 'New playlist',
            onTap: () async {
              final name = await _askName(context, 'New playlist');
              if (name != null && context.mounted) _open(context, PlaylistScreen(c: c, pl: c.newPlaylist(name)));
            },
          ),
          // an M3U or M3U8 from Files (feature audit 2026-12-04): its songs found here, by path or by name
          _Row(
            leading: const SpcIcon(Glyph.download, color: ink),
            title: 'Import playlist', detail: 'M3U from Files',
            onTap: () async {
              final r = await c.importPlaylist();
              if (r == null || !context.mounted) return;
              if (r.pl case final pl?) _open(context, PlaylistScreen(c: c, pl: pl));
              _note(context, r.total == 0 ? 'No songs in that file' : '${r.found} of ${r.total} songs found');
            },
          ),
          _Row(
            leading: const SpcIcon(Glyph.ranked, color: ink2),
            title: 'Most played', detail: 'Ranked by plays',
            onTap: () => _open(context, RankedAlbums(c: c)),
          ),
          _Row(                                // 2026-12-04: from the plays history.json keeps
            leading: const SpcIcon(Glyph.clock, color: ink2),
            title: 'Recently played', detail: 'Newest first',
            onTap: () => _open(context, RecentlyPlayed(c: c)),
          ),
          const Divider(),
          if (c.playlists.isEmpty)
            const Padding(padding: EdgeInsets.all(24), child: _Empty(text: 'No playlists yet')),
        ], items: [
          for (final pl in c.playlists)
            if (pl.tracks.length == 1 ? '1 song' : '${pl.tracks.length} songs' case final songs)
              _ShelfItem(
                cover: (side) => _PlaylistCover(c: c, pl: pl, side: side),
                title: pl.name, sub: songs, label: '${pl.name}, $songs',
                onTap: () => _open(context, PlaylistScreen(c: c, pl: pl)),
              ),
        ]),
      ));
}

/// A playlist's cover: its first four albums' covers tiled, one album's alone, or a blank square in the wash's ink.
class _PlaylistCover extends StatelessWidget {
  const _PlaylistCover({required this.c, required this.pl, required this.side});
  final Collection c;
  final Playlist pl;
  final double side;

  @override
  Widget build(BuildContext context) {
    final albums = <Album>[];
    for (final path in pl.tracks) {
      final a = c.entry(path)?.album;
      if (a != null && !albums.any((x) => x.dir == a.dir)) albums.add(a);
      if (albums.length == 4) break;
    }
    if (albums.isEmpty) {
      final on = _WashInk.of(context) ?? ink;
      return SizedBox.square(dimension: side, child: ColoredBox(color: on.withValues(alpha: 0.1),
          child: Center(child: SpcIcon(isLikedList(pl) ? Glyph.heart : Glyph.upNext, size: 28,
              color: on.withValues(alpha: 0.6)))));
    }
    if (albums.length < 4) return CoverArt(c: c, album: albums.first, size: side, semantics: false);
    final half = side / 2;
    return SizedBox.square(dimension: side, child: Wrap(children: [
      for (final a in albums) CoverArt(c: c, album: a, size: half, semantics: false),
    ]));
  }
}

class PlaylistScreen extends StatelessWidget {
  const PlaylistScreen({super.key, required this.c, required this.pl});
  final Collection c;
  final Playlist pl;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          // deleted by a computer's sync while open: edits here would go nowhere, so the page says so instead
          // on Home's wash, as Playlists around it (owner, 2026-11-09, audit P9)
          final w = _washColour(c), on = w == null ? null : inkOn(w);
          if (!c.playlists.contains(pl)) {
            return _Page(c: c, title: pl.name, wash: w, clear: true,
                body: const _Empty(text: 'Deleted on the computer'));
          }
          final total = pl.tracks.fold(0.0, (s, x) => s + (c.entry(x)?.track.dur ?? 0));
          return _Page(
            c: c, title: pl.name, wash: w, clear: true,
            subtitle: '${pl.tracks.length == 1 ? '1 song' : '${pl.tracks.length} songs'} · ${fmtTime(total)}',
            body: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 8, 8),
                child: Row(children: [
                  // outlined in the ink, as the album page's Play (owner, 2026-11-30: "Outlined, as desktop")
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(backgroundColor: Colors.transparent, foregroundColor: on ?? ink,
                        overlayColor: on ?? ink, side: BorderSide(color: on ?? ink, width: 1.2), shape: cornered),
                    onPressed: pl.tracks.isEmpty
                        ? null
                        : () {
                            c.play(pl.tracks);
                            openNowPlaying(Navigator.of(context), c);
                          },
                    icon: const SpcIcon(Glyph.play), label: const Text('Play'),
                  ),
                  if (pl.tracks.length > 1) ...[            // Shuffle beside Play (owner, 2026-12-09)
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(backgroundColor: Colors.transparent, foregroundColor: on ?? ink,
                          overlayColor: on ?? ink, side: BorderSide(color: on ?? ink, width: 1.2), shape: cornered),
                      onPressed: () {
                        c.playShuffled(pl.tracks);
                        openNowPlaying(Navigator.of(context), c);
                      },
                      icon: const SpcIcon(Glyph.shuffle), label: const Text('Shuffle'),
                    ),
                  ],
                  const Spacer(),
                  IconButton(                   // the playlist's actions, as an iOS action sheet
                    icon: SpcIcon(Glyph.more, color: on ?? ink),
                    tooltip: 'More for ${pl.name}',
                    onPressed: () async {
                      final v = (await _sheet<String>(context,
                        title: pl.name, detail: pl.tracks.length == 1 ? '1 song' : '${pl.tracks.length} songs',
                        art: SpcIcon(Glyph.upNext, color: ink2, size: 28),
                        acts: [
                          (icon: Glyph.addToQueue, label: 'Add to Queue', value: 'queue', colour: ink),
                          if (pl.tracks.isNotEmpty)        // as M3U8, through the share sheet (2026-12-04)
                            (icon: Glyph.share, label: 'Export', value: 'export', colour: ink),
                          if (!isLikedList(pl)) ...[           // Liked songs is never renamed or deleted
                            (icon: Glyph.keyboard, label: 'Rename', value: 'rename', colour: ink),
                            (icon: Glyph.delete, label: 'Delete playlist', value: 'delete', colour: red),
                          ],
                        ],
                      ))?.value;
                      if (!context.mounted) return;
                      if (v == 'rename') {
                        final name = await _askName(context, 'Rename playlist', initial: pl.name);
                        if (name != null) c.renamePlaylist(pl, name);
                      } else if (v == 'export') {
                        await c.exportPlaylist(pl);
                      } else if (v == 'queue') {
                        await _queued(context, c, pl.tracks, next: false);
                      } else if (v == 'delete') {
                        final sure = await _confirm(context, 'Delete ${pl.name}?', 'The songs stay in your library.',
                            'Delete', destructive: true);
                        if (!sure || !context.mounted) return;
                        final at = c.deletePlaylist(pl);
                        _undo(context, 'Deleted ${pl.name}', () => c.restorePlaylist(pl, at));
                        Navigator.of(context).pop();
                      }
                    },
                  ),
                ]),
              ),
              Divider(color: on?.withValues(alpha: 0.2)),
              Expanded(
                child: pl.tracks.isEmpty
                    ? _Empty(text: isLikedList(pl) ? 'Tap ♡ in Now playing, or hold a song › Like'
                        : 'Add from an album\'s …, or hold a song')
                    : ReorderableListView.builder(
                        buildDefaultDragHandles: !isLikedList(pl),     // Liked songs: newest liked first
                        itemCount: pl.tracks.length,
                        proxyDecorator: (child, i, _) => _lifted(c, pl.tracks[i], child, wash: w),
                        onReorderItem: (from, to) => c.movePlaylistTrack(pl, from, to),
                        itemBuilder: (context, i) => _queueSwipe(
                          context, c, [pl.tracks[i]], key: ValueKey(('pl', i, pl.tracks[i])),
                          background: w == null ? scr : Colors.transparent,
                          onRemove: () {
                            final gone = c.removeFromPlaylist(pl, i);
                            _undo(context, isLikedList(pl) ? 'Unliked' : 'Removed from ${pl.name}',
                                () => c.insertIntoPlaylist(pl, i, gone));
                          },
                          _SongRow(c: c, path: pl.tracks[i], ink: on, mark: true, onTap: () => c.play(pl.tracks, i)),
                        ),
                      ),
              ),
            ]),
          );
        },
      );
}

/// Search, opened from Home's last row. Before anything is typed it shows your most listened albums as cards; then
/// the artists, albums and songs that have every word typed, partial words included, however the tags capitalise or
/// accent them.
class Search extends StatefulWidget {
  const Search({super.key, required this.c});
  final Collection c;

  @override
  State<Search> createState() => _SearchState();
}

class _SearchState extends State<Search> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    // on the wash Home is on: the album playing, or else the most played (owner, 2026-11-02)
    return ListenableBuilder(listenable: c, builder: (context, _) {
    final w = _washColour(c);
    final on = w == null ? ink : inkOn(w), detail = w == null ? ink3 : detailOn(w);
    final page = Scaffold(
      backgroundColor: w == null ? null : Colors.transparent,
      appBar: AppBar(
        backgroundColor: w == null ? null : Colors.transparent,
        foregroundColor: w == null ? null : on,
        systemOverlayStyle: w == null ? null : _statusFor(on),
        titleSpacing: 0,
        title: TextField(
          controller: _text, textInputAction: TextInputAction.search,
          style: TextStyle(fontSize: 17, color: on), cursorColor: on, cursorWidth: 2,
          decoration: InputDecoration(
            hintText: 'Artists, albums, songs', border: InputBorder.none,
            hintStyle: w == null ? null : TextStyle(color: detail),
            prefixIcon: SpcIcon(Glyph.search, color: detail),
            suffixIcon: _text.text.isEmpty
                ? null
                : IconButton(tooltip: 'Clear search', icon: SpcIcon(Glyph.close, color: detail), onPressed: () {
                    _text.clear();
                    setState(() {});
                  }),
          ),
          onChanged: (_) => setState(() {}),
        ),
      ),
      body: _UnderBar(
        c: c,
        child: ListenableBuilder(
          listenable: c,
          builder: (context, _) {
            final query = _text.text.trim();
            return query.isEmpty
                ? _AlbumCards(c: c, ranked: c.shownByListening(), heading: 'Most played')
                : _SearchResults(c: c, query: query);
          },
        ),
      ),
    );
    return w == null ? AnnotatedRegion<SystemUiOverlayStyle>(value: _statusFor(ink), child: page)
        : CustomPaint(painter: Watercolor(w, w.toARGB32()),
        child: _WashInk(ink: on, wash: w, child: page));
    });
  }
}

/// What Search finds: artists, albums and songs.
class _SearchResults extends StatelessWidget {
  const _SearchResults({required this.c, required this.query});
  final Collection c;
  final String query;

  @override
  Widget build(BuildContext context) {
    final lib = c.shown, r = lib.search(query);
    if (r.artists.isEmpty && r.albums.isEmpty && r.songs.isEmpty) return const _Empty(text: 'Nothing found');
    return ListView(keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, children: [
      if (r.artists.isNotEmpty) const _Heading('Artists'),
      for (final (name, idx) in r.artists.take(20))
        _Row(
          title: name, strong: true,
          leading: CoverArt(c: c, album: lib.albums[idx.first], size: 36, semantics: false),
          press: _pressIn(lib.albums[idx.first]),
          trailing: SpcIcon(Glyph.chevron, color: ink3),
          onTap: () => _open(context, ArtistScreen(c: c, name: name, albums: [for (final ai in idx) lib.albums[ai]])),
        ),
      if (r.albums.isNotEmpty) const _Heading('Albums'),
      // Albums' cards on paper (audit 2026-12-03, P2-5: the album-colour bands retired everywhere else on 2026-12-03)
      if (r.albums.isNotEmpty) _AlbumCardRows(c: c, albums: [for (final ai in r.albums.take(50)) lib.albums[ai]]),
      if (r.songs.isNotEmpty) const _Heading('Songs'),
      for (final (ai, ti) in r.songs.take(50))                    // type more to narrow
        // on Search's wash, in its ink, as everything else on the page (on paper until 2026-11-10, which a dark
        // wash's light ink couldn't be read on)
        _queueSwipe(context, c, [lib.albums[ai].tracks[ti].path], background: Colors.transparent, _SongRow(
            c: c, path: lib.albums[ai].tracks[ti].path, mark: true,    // a song found plays on through its album
            onTap: () => c.play([for (final t in lib.albums[ai].tracks) t.path], ti))),
    ]);
  }
}

/// Your albums ranked by listening: the most played first, as covers two to a row. Tap one to open it.
class RankedAlbums extends StatelessWidget {
  const RankedAlbums({super.key, required this.c});
  final Collection c;

  // on Home's wash, as Playlists (audit P9), following the album playing as Home does: an album played from here
  // changes it when you come back (owner, 2026-11-10; the wash was read once, when the page was built)
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: c,
        builder: (context, _) => _Page(
          c: c, title: 'Most played', wash: _washColour(c), clear: true,
          body: _AlbumCards(c: c, ranked: c.shownByListening()),
        ),
      );
}

/// Recently played (owner, 2026-12-04): the albums played, newest first, as cards, then the songs, newest first,
/// each once. A song plays on through the list, as a playlist's.
class RecentlyPlayed extends StatelessWidget {
  const RecentlyPlayed({super.key, required this.c});
  final Collection c;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          final albums = c.recentAlbums(), songs = c.recentSongs(), paths = [for (final x in songs) x.path];
          return _Page(
            c: c, title: 'Recently played', wash: _washColour(c), clear: true,
            body: albums.isEmpty ? const _Empty(text: 'Nothing played yet') : ListView(children: [
              const _Heading('Albums'),
              _AlbumCardRows(c: c, albums: [for (final x in albums.take(12)) x.album]),
              const _Heading('Songs'),
              for (final (i, x) in songs.indexed)
                _queueSwipe(context, c, [x.path], background: Colors.transparent,
                    _SongRow(c: c, path: x.path, mark: true, onTap: () => c.play(paths, i))),
              SizedBox(height: 16 + MediaQuery.paddingOf(context).bottom),
            ]),
          );
        },
      );
}

/// Ranked albums as cover cards, two to a row, each with its place, title, artist and plays.
class _AlbumCards extends StatelessWidget {
  const _AlbumCards({required this.c, required this.ranked, this.heading});
  final Collection c;
  final List<({Album album, int plays})> ranked;
  final String? heading;

  @override
  Widget build(BuildContext context) {
    if (ranked.isEmpty) return const _Empty(text: 'Nothing played yet');
    return LayoutBuilder(builder: (context, box) {
      const gap = 12.0, pad = 16.0;
      final n = _CardGrid.across(box.maxWidth);           // as Albums: more across where it's wider
      final side = (box.maxWidth - 2 * pad - (n - 1) * gap) / n;
      return CustomScrollView(keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, slivers: [
        if (heading != null) SliverToBoxAdapter(child: _Heading(heading!)),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(pad, 8, pad, pad + MediaQuery.paddingOf(context).bottom),
          sliver: SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: n, crossAxisSpacing: gap, mainAxisSpacing: 16,
                mainAxisExtent: side + MediaQuery.textScalerOf(context).scale(62)),
            itemCount: ranked.length,
            itemBuilder: (context, i) {
              final (:album, :plays) = ranked[i];
              final a = c.latest(album), on = _WashInk.of(context);
              return _Press(                      // a press shows, as on every list (audit 2026-12-03, P3-4)
                onTap: () => _open(context, AlbumScreen(c: c, album: a)),
                onLongPress: () => _albumActions(context, c, a),
                child: Semantics(button: true, customSemanticsActions: _albumSemantics(context, c, a), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  CoverArt(c: c, album: a, size: side, semantics: false),
                  const SizedBox(height: 6),
                  Text('${i + 1}  ${a.title}', maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: on ?? ink, fontWeight: FontWeight.w700)),
                  Text(a.artist, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: _soft(context, on) ?? ink2)),
                  Text(plays == 1 ? '1 play' : '$plays plays',
                      style: TextStyles.label.copyWith(color: _soft(context, on))),
                ])),
              );
            },
          ),
        ),
      ]);
    });
  }
}

class UpNext extends StatelessWidget {
  const UpNext({super.key, required this.c});
  final Collection c;

  @override
  // on a wash of the playing album's colour, as Now playing is (owner, 2026-11-02), the songs in its ink
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        // on paper (owner, 2026-12-03: no album colour but on the album's own page; the album's wash until then)
        const Color? w = null;
        const Color? on = null;
        return _Page(
        c: c, title: 'Queue', bar: false, wash: w,
        actions: [
          TextButton(
            onPressed: () async {
              final gone = await c.clearUpNext();
              if (gone.isNotEmpty && context.mounted) _undo(context, 'Cleared the queue', () => c.addToQueue(gone));
            },
            child: Text('Clear', style: TextStyle(color: on ?? ink)),
          ),
        ],
        body: ListenableBuilder(
          listenable: c,
          builder: (context, _) {
            final next = c.upNext;
            return SafeArea(bottom: false, child: Column(children: [
              if (c.nowPath != null) _Playing(c: c, path: c.nowPath!, ink: on),
              _Modes(c: c),                 // shuffle, repeat and the sleep timer (owner, 2026-12-04)
              _Heading('Next', ink: on),
              Expanded(
                child: next.isEmpty
                    ? const _Empty(text: 'Nothing next')
                    : ReorderableListView.builder(
                        itemCount: next.length,
                        proxyDecorator: (child, i, _) => _lifted(c, next[i], child, wash: w),
                        onReorderItem: c.moveUpNext,
                        itemBuilder: (_, i) => _Swipe(
                          background: w == null ? scr : Colors.transparent,
                          key: ValueKey(('up', c.engine.index, i, next[i])),
                          onRemove: () async {
                            final gone = await c.removeUpNext(i);
                            if (context.mounted) _undo(context, 'Removed from the queue', () => c.insertUpNext(gone));
                          },
                          child: _SongRow(c: c, path: next[i], ink: on,
                              onTap: () => c.skipTo(c.engine.index + 1 + i)),
                        ),
                      ),
              ),
            ]));
          },
        ),
      );
      });
}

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
  int _done = 0;                         // what the last swipe did (as [_zone]), shown while [_flash] runs
  late final AnimationController _back = AnimationController(vsync: this, duration: const Duration(milliseconds: 180))
    ..addListener(() => setState(() => _dx = _from * (1 - Curves.easeOut.transform(_back.value))));
  // the row charcoal with what was done, held then fading back: about a second in all (owner, 2026-11-10)
  late final AnimationController _flash = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100))
    ..addListener(() => setState(() {}));

  /// The colour, icon and label for a zone; [done] words them as having happened. Add to Queue and Play Next both
  /// charcoal (owner, 2026-11-10: "make add to queue and play next both charcoal in the swipe function").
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
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              SpcIcon(icon, color: fg, size: 20),
              const SizedBox(width: 8),
              Text(label, style: TextStyle(color: fg, fontSize: 13, fontWeight: FontWeight.w700)),
            ]),
          ),
        ),
      );

  /// 2: play next, 1: add to queue, -1: remove, 0: nothing.
  int _zone(double dx) => dx > _w * swipeAt
      ? (widget.onQueue != null ? 1 : 0)
      : dx < -_w * swipeAt
          ? (widget.onNext != null ? 2 : widget.onRemove != null ? -1 : 0)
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
    if (zone > 0) {                      // the whole row turns charcoal and says what happened
      _done = zone;
      _flash.forward(from: 0);
      SemanticsService.sendAnnouncement(View.of(context), _look(zone, done: true).$3, TextDirection.ltr);
    }
    _from = _dx;
    // with Reduce Motion on the row is back in place at once, not sliding (audit 2026-12-03, P2-1)
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      setState(() => _dx = 0);
    } else {
      _back.forward(from: 0);
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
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
        final fg = zone == 0 ? inkOn(colour).withValues(alpha: 0.7) : inkOn(colour);   // 0.7: 4.8:1 on Remove's grey (audit 2026-12-01, P5)
        void act(int zone) {
          if (zone == 1) widget.onQueue!();
          if (zone == 2) widget.onNext!();
          if (zone == -1) widget.onRemove!();
          SemanticsService.sendAnnouncement(View.of(context), _look(zone, done: true).$3, TextDirection.ltr);
        }
        // held full for the first half, then fading back to the row
        final lit = _flash.isAnimating ? 1 - Curves.easeIn.transform(((_flash.value - 0.55) / 0.45).clamp(0, 1)) : 0.0;
        // a screen reader can't swipe a row: the swipes are its actions too (VoiceOver's rotor, TalkBack's menu)
        return Semantics(customSemanticsActions: {
          if (widget.onQueue != null) const CustomSemanticsAction(label: 'Add to Queue'): () => act(1),
          if (widget.onNext != null) const CustomSemanticsAction(label: 'Play Next'): () => act(2),
          if (widget.onNext == null && widget.onRemove != null) const CustomSemanticsAction(label: 'Remove'): () => act(-1),
        }, child: RawGestureDetector(
          gestures: {
            _AwayFromEdge: GestureRecognizerFactoryWithHandlers<_AwayFromEdge>(_AwayFromEdge.new, (r) => r
              ..onUpdate = _drag
              ..onEnd = _end
              ..onCancel = () => _end(DragEndDetails())),
          },
          child: Stack(children: [
            // only the strip the row has moved off: a song on its album's wash is see-through, and the band showing
            // through it turned the whole song stone white (owner, 2026-11-10: "tracks still turn white")
            if (_dx != 0)
              Positioned.fill(child: ClipRect(clipper: _Uncovered(_dx),
                  child: _band(colour, icon, label, fg, _dx > 0 ? Alignment.centerLeft : Alignment.centerRight))),
            Transform.translate(offset: Offset(_dx, 0), child: Material(color: widget.background, child: widget.child)),
            // what the swipe did: the whole row charcoal with the words in paper, for about a second (owner,
            // 2026-11-10: "I want the whole card to turn charcoal and say 'Playing Next'"; a small tag at the row's
            // right was tried on 2026-11-09, and before that the whole row lit up in the action's colour)
            if (lit > 0)
              Positioned.fill(
                child: IgnorePointer(
                  child: Opacity(
                    opacity: lit,
                    child: Builder(builder: (_) {
                      final (c, i, l) = _look(_done, done: true);
                      return ColoredBox(
                        key: const ValueKey('swipe-done'),
                        color: c,
                        child: Center(child: Row(mainAxisSize: MainAxisSize.min, children: [
                          SpcIcon(i, color: scr, size: 22),
                          const SizedBox(width: 10),
                          Flexible(child: Text(l, maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: scr, fontSize: 17, fontWeight: FontWeight.w700))),
                        ])),
                      );
                    }),
                  ),
                ),
              ),
          ]),
        ));
      });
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
_Swipe _queueSwipe(BuildContext context, Collection c, List<String> paths, Widget child,
    {Key? key, VoidCallback? onRemove, Color background = scr}) =>
    _Swipe(key: key, onRemove: onRemove, background: background,
        // the row says what was done; on the Deck a note says how many it hasn't got (audit 2026-12-03)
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
        child: child);

/// A song from anywhere in the library: its cover, title, and artist · album. One that's gone from the library (its
/// folder forgotten, or the file moved) shows greyed and is skipped when played.
class _SongRow extends StatelessWidget {
  const _SongRow({required this.c, required this.path, this.onTap, this.selected = false, this.ink, this.mark = false});
  final Collection c;
  final String path;
  final VoidCallback? onTap;
  final bool selected;
  final Color? ink;             // on a wash (Up Next)
  final bool mark;              // the song playing shows as playing (Search, a playlist)

  @override
  Widget build(BuildContext context) {
    final e = c.entry(path);
    if (e == null) return _Row(title: path.split('/').last, detail: 'Not in the library', dim: true, ink: ink);
    if (mark && c.isNow(path)) {
      // the song playing: on a band of its album's colour, bold, with the small live scope beside its length, as an
      // album's song playing is (owner, 2026-11-10: "tracks in search results don't show in the currently playing
      // color")
      final band = scopeColour(e.album), on = inkOn(band);
      return _Wash(colour: band, seed: path.hashCode, child: _WashInk(ink: on, wash: band, child: _Row(
        ink: on, strong: true,
        leading: CoverArt(c: c, album: e.album, size: 36, semantics: false),
        title: e.track.title,
        detail: '${e.track.by(e.album)} · ${e.album.title}',
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          _NowMark(c: c, colour: on),
          const SizedBox(width: 10),
          Text(fmtTime(e.track.dur), style: TextStyles.label.copyWith(fontSize: 13, color: detailOn(band))),
        ]),
        press: on.withValues(alpha: 0.12),
        onTap: onTap,
      )));
    }
    return _Row(
      ink: ink,
      selected: selected,
      leading: CoverArt(c: c, album: e.album, size: 36, semantics: false),
      title: e.track.title,
      detail: '${e.track.by(e.album)} · ${e.album.title}',
      trailing: Text(fmtTime(e.track.dur),
          style: TextStyles.label.copyWith(fontSize: 13, color: _soft(context, ink ?? _WashInk.of(context)))),
      press: ink == null ? _pressIn(e.album) : ink!.withValues(alpha: 0.12),
      onTap: onTap,
    );
  }
}

/// Says what was just removed, with Undo for 4 s (until used, with VoiceOver on).
Future<SnackBarClosedReason> _undo(BuildContext context, String what, VoidCallback undo) =>
    _note(context, what, undo: undo);

/// A short note floating above the playing bar, a dark rounded pill as iOS shows one (not Android's bar along the
/// bottom); with [undo], an Undo. It goes by itself after [noteTime] (owner, 2026-11-10: "Undo button should expire on
/// its own quickly. Right now you have to swipe it away"): Flutter keeps a note with an action up until it's
/// dismissed unless told not to (`persist`). With VoiceOver on, Undo stays up until the next note or it's used
/// (owner, 2026-12-03, the audit: 4 s was too short to reach it, WCAG 2.2.1); 4 s otherwise, as before.
/// What it gives back says how the note went ([SnackBarClosedReason.action]: Undo was used).
Future<SnackBarClosedReason> _note(BuildContext context, String what, {VoidCallback? undo}) {
  final reader = MediaQuery.maybeAccessibleNavigationOf(context) ?? false;
  return (ScaffoldMessenger.of(context)..hideCurrentSnackBar()).showSnackBar(SnackBar(
    content: Text(what),
    duration: undo != null ? noteTime : const Duration(seconds: 3),
    persist: undo != null && reader,
    action: undo == null ? null : SnackBarAction(label: 'Undo', onPressed: undo),
  )).closed;
}

/// How long a note with Undo stays up.
const noteTime = Duration(seconds: 4);

/// Whether an album is one desktop flacmn converted to save space ("Album (AAC 256)"), so its format reads as a
/// choice rather than a fault.
bool sentSmaller(String dir) =>
    RegExp(r'\((AAC|MP3|FLAC|ALAC) [^()]*\)$').hasMatch(p.basename(dir)) && dir.contains('/$receiveFolder/');

/// "…": Play Next, Add to Queue, Add to Playlist and the artist, for one song or a whole album.
class _MoreButton extends StatelessWidget {
  const _MoreButton({required this.c, required this.paths, required this.what, this.colour = ink3, this.album});
  final Collection c;
  final List<String> paths;
  final String what;
  final Color colour;
  final Album? album;

  @override
  Widget build(BuildContext context) => IconButton(
        icon: SpcIcon(Glyph.more, color: colour),
        tooltip: 'More for $what',
        onPressed: () => _songActions(context, c, paths, what, album: album),
      );
}

/// An album's [colour] as a mark (the live scope, the paused dot) on [page]: itself where it reads at 3:1 or more
/// (WCAG 1.4.11, non-text), else charcoal.
Color markOn(Color colour, Color page) => contrastRatio(colour, page) >= 3 ? colour : ink;

/// Play Next's colour on a paper sheet: [tint] where it reads at 3:1 or more on the sheet's raised paper, else
/// charcoal. (A song's or an album's sheet is in the album's colour since 2026-11-10, everything on it in its ink.)
Color sheetTint(Color? tint) => tint != null && contrastRatio(tint, raised) >= 3 ? tint : purple;

/// The actions for a song or an album in flacmn's sheet: what it is at the top, the actions, and Cancel apart, all in
/// the album's colour, painted as its wash, the words and icons in its ink (owner, 2026-11-10: "clicking on the … on an
/// album or track should pull up the menu in the album color").
Future<void> _songActions(BuildContext context, Collection c, List<String> paths, String what,
    {Album? album, Track? track}) async {
  final e = paths.length == 1 ? c.entry(paths.first) : null;
  final a = album ?? e?.album, artist = a == null ? null : c.artistOf(a);
  final by = track != null && a != null ? '${track.by(a)} · ${a.title}' : e != null ? '${e.track.by(e.album)} · ${e.album.title}'
      : a?.artist ?? '';
  final wash = a == null ? null : scopeColour(c.latest(a)), on = wash == null ? ink : inkOn(wash);
  final r = await _sheet<VoidCallback>(context,
    title: what, detail: by.isEmpty ? null : by, art: a == null ? null : CoverArt(c: c, album: a, size: 44),
    wash: wash,
    acts: [
      (icon: Glyph.playNext, label: 'Play Next', value: () => _queued(context, c, paths, next: true),
          colour: wash == null ? purple : on),
      (icon: Glyph.addToQueue, label: 'Add to Queue', value: () => _queued(context, c, paths, next: false), colour: on),
      (icon: Glyph.add, label: 'Add to Playlist…', value: () => _addToPlaylist(context, c, paths), colour: on),
      if (paths.length == 1)                // the heart (Liked songs, owner 2026-11-25)
        c.isLiked(paths.first)
            ? (icon: Glyph.heartFilled, label: 'Unlike', value: () => c.setLiked(paths.first, false), colour: on)
            : (icon: Glyph.heart, label: 'Like', value: () => c.setLiked(paths.first, true), colour: on),
      if (artist != null)
        (icon: Glyph.person, label: 'Go to ${artist.name}',
            value: () => _open(context, ArtistScreen(c: c, name: artist.name, albums: artist.albums)), colour: on),
      // (Send to flacmn deck was here from 2026-11-09 until the owner took it off the phone, 2026-11-10)
    ],
  );
  if (r != null && context.mounted) r.value();
}

/// One action in a [_sheet]: its glyph, its words, what choosing it gives back, and its colour (red: it deletes).
typedef _Act<T> = ({Glyph icon, String label, T value, Color colour});

/// flacmn's one sheet for a set of actions (2026-10-28), in place of Material's bottom sheet and iOS's action sheet:
/// what it's for at the top (a cover or glyph and two lines), the actions as large rows with their glyphs, and Cancel
/// apart. Gives back the chosen action's value (in a record, as it may itself be null), or null on Cancel.
/// With [wash], the sheet and Cancel are painted in that colour, their words in its ink.
Future<({T value})?> _sheet<T>(BuildContext context,
        {required String title, String? detail, Widget? art, required List<_Act<T>> acts, Color? wash}) =>
    showModalBottomSheet<({T value})>(
      context: context,
      backgroundColor: Colors.transparent,
      elevation: 0,
      isScrollControlled: true,                // taller than the default nine-sixteenths on a small or sideways phone
      builder: (sheet) {
        final on = wash == null ? ink : inkOn(wash);
        Widget act(_Act<T> x) => InkWell(
              onTap: () => Navigator.pop(sheet, (value: x.value)),
              highlightColor: wash == null ? null : on.withValues(alpha: 0.12),
              // a button to VoiceOver, as every other row (audit 2026-12-03)
              child: Semantics(button: true, child: Container(
                // 54 high, taller at a large text size, where an action takes two lines rather than being cut short
                constraints: const BoxConstraints(minHeight: 54),
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
                decoration: BoxDecoration(border: Border(top: BorderSide(
                    color: wash == null ? sel : on.withValues(alpha: 0.18)))),
                child: Row(children: [
                  SpcIcon(x.icon, size: 22, color: x.colour),
                  const SizedBox(width: 14),
                  Expanded(child: Text(x.label, maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 17, color: x.colour == red ? red : on))),
                ]),
              )),
            );
        // paper, or the album's wash (painted, as its pages are)
        Widget surface(int seed, Widget child) => wash == null
            ? DecoratedBox(decoration: BoxDecoration(color: raised, borderRadius: BorderRadius.circular(corner)),
                child: child)
            : CustomPaint(painter: Watercolor(wash, seed ^ wash.toARGB32()), child: child);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Flexible(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(corner),
                  child: surface(3, Material(
                    type: MaterialType.transparency,
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
                        child: Row(children: [
                          if (art != null) ...[SizedBox(width: 44, child: Center(child: art)), const SizedBox(width: 12)],
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: on)),
                              if (detail != null)
                                Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis,
                                    style: TextStyles.detail.copyWith(color: wash == null ? null : detailOn(wash))),
                            ]),
                          ),
                        ]),
                      ),
                      Flexible(child: SingleChildScrollView(child: Column(children: [for (final x in acts) act(x)]))),
                    ]),
                  )),
                ),
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(corner),
                child: surface(4, ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: double.infinity, minHeight: 56),
                  child: TextButton(
                    style: TextButton.styleFrom(backgroundColor: wash == null ? raised : Colors.transparent,
                        foregroundColor: on, overlayColor: wash == null ? null : on,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(corner)),
                        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, fontFamily: font)),
                    onPressed: () => Navigator.pop(sheet),
                    child: const Text('Cancel'),
                  ),
                )),
              ),
            ]),
          ),
        );
      },
    );

Future<void> _addToPlaylist(BuildContext context, Collection c, List<String> paths) async {
  final e = paths.length == 1 ? c.entry(paths.first) : null;
  final chosen = await _sheet<Playlist?>(context,
    title: 'Add to Playlist',
    detail: paths.length == 1 ? e?.track.title : '${paths.length} songs',
    art: e == null ? null : CoverArt(c: c, album: e.album, size: 44),
    acts: [
      (icon: Glyph.add, label: 'New playlist…', value: null, colour: ink),
      for (final pl in c.playlists.where((pl) => !isLikedList(pl)))      // Liked songs has the heart
        (icon: Glyph.upNext, label: pl.name, value: pl, colour: ink),
    ],
  );
  if (chosen == null || !context.mounted) return;
  Playlist? pl = chosen.value;
  if (pl == null) {
    final name = await _askName(context, 'New playlist');
    if (name == null || !context.mounted) return;
    pl = c.newPlaylist(name);
  }
  c.addToPlaylist(pl, paths);
  if (context.mounted) {
    _note(context, 'Added to ${pl.name}');
  }
}

Future<String?> _askName(BuildContext context, String title, {String initial = '', bool digits = false}) => _ask(
    context, title, initial: initial, placeholder: digits ? 'Code' : 'Name',
    keyboard: digits ? TextInputType.number : null, action: digits ? 'Connect' : 'Save');

/// An alert with a text field: what's typed, or null on Cancel. flacmn's own alert on both platforms ([_alert]).
Future<String?> _ask(BuildContext context, String title, {String? message, String initial = '', String placeholder = '',
    TextInputType? keyboard, String action = 'Save', bool words = true}) =>
    _alert<String>(context, title: title, message: message, field: (d) => _OwnsText(initial: initial, builder: (text) =>
        _AlertField(text: text, placeholder: placeholder, keyboard: keyboard, words: words, done: d)),
        actions: [('Cancel', null, false), (action, _AlertField.typed, false)]);

/// Holds [_ask]'s text field's controller for as long as the dialog is up: disposed with the dialog's route, after
/// its closing animation, so it's never used once disposed.
class _OwnsText extends StatefulWidget {
  const _OwnsText({required this.initial, required this.builder});
  final String initial;
  final Widget Function(TextEditingController text) builder;

  @override
  State<_OwnsText> createState() => _OwnsTextState();
}

class _OwnsTextState extends State<_OwnsText> {
  late final text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(text);
}

/// An alert asking before [action]: true when it's chosen. [destructive] shows the action in red.
Future<bool> _confirm(BuildContext context, String title, String message, String action,
    {bool destructive = false}) async =>
    await _alert<bool>(context, title: title, message: message,
        actions: [('Cancel', false, false), (action, true, destructive)]) ?? false;

/// An alert that only tells: OK closes it.
Future<void> _tell(BuildContext context, String title, String message) =>
    _alert<void>(context, title: title, message: message, actions: [('OK', null, false)]);

/// flacmn's one alert, alike on iOS and Android (owner, 2026-11-09, audit P11), in the action sheet's style: raised
/// paper with 2 pt corners, the title and message, then each action a full-width row under a hairline, the last one
/// the action (red when it deletes). [field] puts a text field under the message; an action whose value is
/// [_AlertField.typed] answers with what's typed. It scrolls at a large text size rather than overflow.
Future<T?> _alert<T>(BuildContext context, {required String title, String? message,
    Widget Function(void Function(String) done)? field, required List<(String, Object?, bool)> actions}) =>
    showDialog<T>(
      context: context,
      builder: (d) {
        String typed = '';
        void done(String v) => Navigator.pop(d, v as T);
        return Dialog(
          backgroundColor: raised, surfaceTintColor: Colors.transparent, elevation: 0, shape: cornered,
          insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 360), child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Semantics(header: true, child: Text(title,
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: ink))),
                  if (message != null) ...[
                    const SizedBox(height: 6),
                    Text(message, style: const TextStyle(fontSize: 15, color: ink2, height: 1.35)),
                  ],
                  if (field != null) ...[
                    const SizedBox(height: 12),
                    NotificationListener<_Typed>(onNotification: (n) { typed = n.text; return true; },
                        child: field(done)),
                  ],
                ]),
              ),
              for (final (i, (label, value, destructive)) in actions.indexed)
                InkWell(
                  onTap: () => Navigator.pop(d, (identical(value, _AlertField.typed) ? typed : value) as T?),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 50),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                    decoration: const BoxDecoration(border: Border(top: BorderSide(color: line))),
                    child: Semantics(button: true, child: Text(label, textAlign: TextAlign.center, style: TextStyle(
                        fontSize: 17, color: destructive ? red : ink,
                        fontWeight: i == actions.length - 1 && actions.length > 1 ? FontWeight.w700 : FontWeight.w400))),
                  ),
                ),
            ]),
          )),
        );
      },
    );

/// What's typed in an alert's field, passed up to [_alert] as it changes.
class _Typed extends Notification {
  _Typed(this.text);
  final String text;
}

/// An alert's text field, in flacmn's style on both platforms: a charcoal underline, the keyboard's return answers.
class _AlertField extends StatelessWidget {
  const _AlertField({required this.text, required this.placeholder, required this.keyboard, required this.words,
      required this.done});
  final TextEditingController text;
  final String placeholder;
  final TextInputType? keyboard;
  final bool words;
  final void Function(String) done;

  /// An action's value meaning "what's typed".
  static const typed = Object();

  @override
  Widget build(BuildContext context) {
    _Typed(text.text).dispatch(context);
    return TextField(controller: text, autofocus: true, keyboardType: keyboard, autocorrect: words,
        textCapitalization: words ? TextCapitalization.sentences : TextCapitalization.none,
        cursorColor: ink, style: const TextStyle(fontSize: 17, color: ink),
        decoration: InputDecoration(hintText: placeholder, isDense: true,
            enabledBorder: const UnderlineInputBorder(borderSide: BorderSide(color: line)),
            focusedBorder: const UnderlineInputBorder(borderSide: BorderSide(color: ink, width: 2))),
        onChanged: (v) => _Typed(v).dispatch(context),
        onSubmitted: done);
  }
}

/// Settings, as an iOS grouped list: the folders read (with how many albums each holds); Connections, the computers
/// and flacmn decks (Receive from computer, Connect to flacmn deck, Storage); Streaming quality, the most a
/// song from a player is fetched at; the library read again; Licences and Version.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.c});
  final Collection c;

  @override
  // on the wash Home is on (owner, 2026-11-02); its groups stay light cards, their captions in the wash's ink
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        return _Page(
        c: c, title: 'Settings', wash: _washColour(c),
        body: ListenableBuilder(
          listenable: c,
          builder: (context, _) {
            int albumsIn(String f) => c.library.albums.where((a) => p.isWithin(f, a.dir)).length;
            String count(int n) => '$n album${n == 1 ? '' : 's'}';
            final players = [...?c.streamer?.players];
            // the computers paired with, as found on this Wi-Fi or connected now (decks have their own row)
            final r = c.receiver;
            final computers = {
              for (final k in [...r.onWifi, ?r.connected])
                if (r.paired(k) && !k.typed && c.streamer?.playerFor(k) == null && !isDeck(k)) shownName(k.name),
            };
            final pad = MediaQuery.paddingOf(context);     // on a wash the bar is see-through, the list under it
            return ListView(padding: EdgeInsets.fromLTRB(16, 8 + pad.top, 16, 24 + pad.bottom), children: [
              const _GroupCaption('Music folders'),
              _Group(children: [
                for (final (i, f) in c.folders.indexed)
                  _Cell(
                    icon: Glyph.folder, iconColour: purple,
                    title: i == 0 ? (_apple(context) ? 'On My iPhone' : 'On this phone') : f.split('/').last,
                    // what it holds and that albums are removed there: "Storage" was hard to find (a tester, T6)
                    subtitle: i == 0 ? _onPhoneLine(c) : count(albumsIn(f)),
                    // the app's own folder: what's in it, Storage folded in (owner, 2026-11-25), and Files from there
                    chevron: i == 0,
                    onTap: i == 0 ? () => _open(context, StorageScreen(c: c)) : null,
                    trailing: i == 0 ? null : TextButton(
                      style: TextButton.styleFrom(foregroundColor: _WashInk.of(context) ?? red,
                          minimumSize: const Size(44, 44)),
                      // its albums leave at once, with Undo; the folder is forgotten once the note goes (audit
                      // 2026-12-03: one tap took a whole library out, and getting it back meant Files)
                      onPressed: () async {
                        final name = f.split('/').last;
                        await c.leaveFolder(f);
                        if (!context.mounted) return c.forgetFolder(f);
                        final how = await _undo(context, 'Removed $name', () => c.keepFolder(f));
                        if (how != SnackBarClosedReason.action) await c.forgetFolder(f);
                      },
                      child: Text('Remove', semanticsLabel: 'Remove ${f.split('/').last}',
                          style: const TextStyle(fontSize: 15, fontFamily: font)),
                    ),
                  ),
                _Cell(icon: Glyph.add, iconColour: purple, title: 'Add a folder', titleColour: purple,
                    onTap: c.scanning == null ? c.addFolder : null),
                // says what it found (owner, 2026-11-10: "add a message saying 'No new albums found' or the number of
                // new albums found"), on its line and in a note
                _Cell(
                  icon: Glyph.refresh, title: 'Read the library again',
                  subtitle: c.scanning != null ? c.status
                      : c.foundNew != null ? foundWords(c.foundNew!)
                      : c.status?.replaceAll(' · Why?', '') ?? 'Finds added and removed albums',
                  trailing: c.scanning == null ? null : MnDots(width: 24, colour: _WashInk.of(context) ?? ink),
                  onTap: c.scanning == null
                      ? () async {
                          final n = await c.readAgain();
                          if (context.mounted) _note(context, foundWords(n));
                        }
                      : null,
                ),
              ]),
              const SizedBox(height: 24),
              // ReplayGain from the songs' tags, as desktop flacmn's Even loudness writes them (gain.dart)
              const _GroupCaption('Loudness'),
              _Group(children: [
                for (final m in GainMode.values)
                  _Cell(
                    title: m.label, subtitle: m.detail,
                    trailing: c.gainMode == m ? SpcIcon(Glyph.check, color: _WashInk.of(context) ?? ink) : null,
                    onTap: () => c.setGainMode(m),
                    selected: c.gainMode == m,
                  ),
              ]),
              const _GroupFooter('From ReplayGain tags. Songs without them play as they are.'),

              // the categories made on the computer (desktop's Settings › Custom tags), off until switched on here
              // (owner, 2026-12-09: "This custom tagging should be toggleable on the mobile app and if turned on it
              // should be listed as a filter")
              const SizedBox(height: 24),
              const _GroupCaption('Custom tags'),
              _Group(children: [
                // one node for the row, read as a switch: the switch's own node had no words (ux_audit_test)
                Semantics(toggled: c.customTagsOn, child: _Cell(
                  title: 'Show in Albums',
                  subtitle: c.customTags.isEmpty ? 'None made on the computer yet'
                      : c.customTags.map((t) => t.name).join(', '),
                  trailing: ExcludeSemantics(child: Switch.adaptive(value: c.customTagsOn,
                      activeTrackColor: _WashInk.of(context) ?? ink, onChanged: c.setCustomTagsOn)),
                  onTap: () => c.setCustomTagsOn(!c.customTagsOn),
                )),
              ]),
              const _GroupFooter('Made in flacmn on your computer: Settings › Custom tags.'),
              const SizedBox(height: 24),
              // DEVICES, not CONNECTIONS: that's the credits on an album's page and the desktop's tab (the UX audit)
              const _GroupCaption('Devices'),
              _Group(children: [
                // the machines by their own names (owner, 2026-11-10: "Sam's MacBook Air", "Sam's flacmn deck pro")
                _Cell(icon: Glyph.computer, title: 'Receive from computer',
                    subtitle: computers.isEmpty ? 'From flacmn on your computer' : computers.join(', '),
                    chevron: true, onTap: () => _open(context, ReceiveScreen(c: c))),
                // its own row (owner, 2026-11-09: "Add a setting for the flacmn deck specifically")
                if (players.isNotEmpty) _Cell(icon: Glyph.network, title: 'Deck',
                    subtitle: players.map((k) => shownName(k.name)).join(', '),
                    chevron: true, onTap: () => _open(context, DeckScreen(c: c))),
                // a new flacmn deck is paired from here; until then nothing else says "deck" (owner, 2026-11-25)
                // what it pairs, under the owner's name for it (audit 2026-12-03: a computer was taken there)
                _Cell(icon: Glyph.add, iconColour: purple, title: 'Add a device', titleColour: purple,
                    subtitle: 'A Deck or flacmn server', onTap: () => _open(context, DeckScreen(c: c))),
              ]),
              if (players.isNotEmpty) ...[
                const SizedBox(height: 24),
                const _GroupCaption('Streaming quality'),
                _Group(children: [
                  for (final q in StreamQuality.values)
                    _Cell(
                      title: q.label, subtitle: q.detail,
                      trailing: c.streamer?.quality == q ? SpcIcon(Glyph.check, color: _WashInk.of(context) ?? ink) : null,
                      onTap: () => c.setStreamQuality(q),
                      selected: c.streamer?.quality == q,
                    ),
                ]),
                _GroupFooter('Streamed songs at most. Songs on this ${_device(context)} play as they are.'),
                const SizedBox(height: 24),
                const _GroupCaption('Streaming cache'),
                _Group(children: [
                  for (final gb in Streamer.caps)
                    _Cell(
                      title: '$gb GB',
                      trailing: c.streamer?.capGB == gb ? SpcIcon(Glyph.check, color: _WashInk.of(context) ?? ink) : null,
                      onTap: () => c.setStreamCache(gb),
                      selected: c.streamer?.capGB == gb,
                    ),
                ]),
                _GroupFooter('Streamed songs kept, oldest out first. At home the queue is fetched ahead.'),
              ],
              const SizedBox(height: 24),
              const _GroupCaption('About'),
              ..._about(context, c),
            ]);
          },
        ),
      );
      });
}

/// Settings' About group: Licences, Version and the trademark line; also the About page Home's flacmn button opens.
List<Widget> _about(BuildContext context, Collection c) => [
      _Group(children: [
        _Cell(icon: Glyph.document, title: 'Licences', chevron: true,
            onTap: () => _open(context, LicencesScreen(c: c))),
        _Cell(icon: Glyph.info, title: 'Version',
            trailing: Text(appVersion.split('+').first,   // 1.0.0, not the build's +1
                style: TextStyles.detail.copyWith(color: _soft(context, _WashInk.of(context))))),
      ]),
      const _GroupFooter('flacmn™ and the mn mark are trademarks of specmn studio. Open code under the Apache '
          'License 2.0.'),
    ];

/// About flacmn, from Home's flacmn button (owner, 2026-12-03): what Settings' About group holds.
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key, required this.c});
  final Collection c;

  @override
  Widget build(BuildContext context) => _Page(
        c: c, title: 'About', wash: _washColour(c),
        body: Builder(builder: (context) => ListView(
          padding: const EdgeInsets.only(top: 16, bottom: 24),
          children: _about(context, c),
        )),
      );
}

/// One part flacmn is made with, as Settings › Licences lists it: its name, its licence's name, a short notice (its
/// first copyright line) and the full texts.
typedef Licensed = ({String name, String licence, String notice, List<String> texts});

/// The licences Flutter and the app registered ([LicenseRegistry]), one entry per part, sorted by name.
Future<List<Licensed>> readLicences() async {
  final texts = <String, List<String>>{};
  await for (final e in LicenseRegistry.licenses) {
    final text = e.paragraphs.map((p) => '${'    ' * math.max(0, p.indent)}${p.text}').join('\n\n');
    for (final name in e.packages) {
      final list = texts[name] ??= [];
      if (!list.contains(text)) list.add(text);
    }
  }
  return [
    for (final MapEntry(key: name, value: all) in texts.entries)
      (name: name, licence: _licenceNames(all), notice: _notice(all), texts: all),
  ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

/// The licences' names, told from their words: "MIT", "BSD 3-Clause", "Apache 2.0", "SIL Open Font Licence 1.1" ….
String _licenceNames(List<String> texts) {
  String name(String t) {
    bool has(String s) => t.toLowerCase().contains(s.toLowerCase());
    if (has('SIL OPEN FONT LICENSE')) return 'SIL Open Font Licence 1.1';
    if (has('GUST Font License') || has('LaTeX Project Public License')) return 'GUST Font Licence';
    if (has('Apache License')) return 'Apache 2.0';
    if (has('Mozilla Public License')) return 'Mozilla Public Licence 2.0';
    if (has('Boost Software License')) return 'Boost';
    if (has('FreeType Project')) return 'FreeType';
    if (has('UNICODE') && has('Unicode, Inc')) return 'Unicode';
    if (has('Permission is hereby granted, free of charge')) return 'MIT';
    if (has('Redistribution and use in source and binary forms')) {
      return has('Neither the name') || has('names of its contributors') ? 'BSD 3-Clause' : 'BSD 2-Clause';
    }
    if (has('Permission to use, copy, modify, and/or distribute') || has('Permission to use, copy, modify, and distribute')) {
      return 'ISC';
    }
    if (has("provided 'as-is'")) return 'zlib';
    if (has('public domain')) return 'Public domain';
    return 'Its own terms';
  }
  final names = <String>{for (final t in texts) name(t)}.toList();
  return names.length <= 3 ? names.join(', ') : '${names.take(3).join(', ')} and others';
}

/// The first copyright line among [texts], shortened, or "".
String _notice(List<String> texts) {
  final line = RegExp(r'^\s*(Copyright|\(c\)|©).*$', caseSensitive: false, multiLine: true);
  for (final t in texts) {
    final m = line.firstMatch(t);
    if (m == null) continue;
    final s = m[0]!.trim().replaceAll(RegExp(r'\s+'), ' ');
    return s.length > 90 ? '${s.substring(0, 89)}…' : s;
  }
  return '';
}

/// Settings › Licences (owner, 2026-11-10: "clean up the licenses page"), in place of Flutter's own page: on Home's
/// wash as Settings is, the fonts first, then the code, each part a row with its licence's name and its copyright
/// line; its full text a tap away.
class LicencesScreen extends StatelessWidget {
  const LicencesScreen({super.key, required this.c, this.licences});
  final Collection c;
  final Future<List<Licensed>>? licences;        // a test's own; else what's registered

  static const fonts = {'TeX Gyre Heros', 'IBM Plex Mono'};

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: c,
      builder: (context, _) => _Page(
        c: c, title: 'Licences', wash: _washColour(c), clear: true,
        body: FutureBuilder<List<Licensed>>(
          future: licences ?? _all,
          builder: (context, snap) {
            final all = snap.data;
            if (all == null) {
              return Center(child: snap.hasError ? const _Empty(text: 'The licences couldn\'t be read')
                  : MnDots(width: 42, colour: _inkIn(context), label: 'Reading the licences'));
            }
            Widget row(Licensed l) => _Row(
                  title: l.name, strong: true, lines: 2,
                  detail: [l.licence, if (l.notice.isNotEmpty) l.notice].join(' · '),
                  trailing: SpcIcon(Glyph.chevron, color: _detailIn(context)),
                  onTap: () => _open(context, _LicenceText(c: c, part: l)),
                );
            final own = [for (final l in all) if (fonts.contains(l.name)) l];
            final code = [for (final l in all) if (!fonts.contains(l.name)) l];
            return ListView(padding: EdgeInsets.only(bottom: 16 + MediaQuery.paddingOf(context).bottom), children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text('flacmn™ $appVersion is made with these. Tap one for its licence in full.',
                    style: TextStyle(fontSize: 13, color: _inkIn(context))),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(_legalese, style: TextStyle(fontSize: 13, color: _inkIn(context))),
              ),
              if (own.isNotEmpty) ...[const _Heading('Fonts'), for (final l in own) row(l)],
              if (code.isNotEmpty) ...[const _Heading('Code'), for (final l in code) row(l)],
            ]);
          },
        ),
      ));

  static final Future<List<Licensed>> _all = readLicences();
}

/// One part's licence in full, in the wash's ink.
class _LicenceText extends StatelessWidget {
  const _LicenceText({required this.c, required this.part});
  final Collection c;
  final Licensed part;

  @override
  Widget build(BuildContext context) => _Page(
        c: c, title: part.name, subtitle: part.licence, wash: _washColour(c), clear: true,
        body: Builder(builder: (context) => ListView(
          padding: EdgeInsets.fromLTRB(16, 8, 16, 24 + MediaQuery.paddingOf(context).bottom),
          children: [
            for (final (i, t) in part.texts.indexed) ...[
              if (i > 0) Divider(height: 32, color: _inkIn(context).withValues(alpha: 0.2)),
              Text(t, style: TextStyle(fontSize: 13, height: 1.4, color: _inkIn(context))),
            ],
          ],
        )),
      );
}

/// What Read the library again found: "No new albums found", "1 new album found", "3 new albums found".
String foundWords(int n) => n == 0 ? 'No new albums found' : n == 1 ? '1 new album found' : '$n new albums found';

/// The app's own folder in the phone's file browser (iOS: Files, On My iPhone › flacmn), or where to find it.
Future<void> _openOwnFolder(BuildContext context, Collection c, String folder) async {
  if (await c.audio.openFolder(folder) || !context.mounted) return;
  await _tell(context, _ownFolder(context), _apple(context)
      ? 'Files › On My iPhone › flacmn'
      : 'File manager › ${_ownFolder(context)}');
}

/// iOS's grouped list: a caption over a rounded group of cells, and a short footer under it.
class _GroupCaption extends StatelessWidget {
  const _GroupCaption(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
        child: Semantics(header: true, label: text,              // a small mono label, read as written
            child: ExcludeSemantics(child: Text(text.toUpperCase(),
                style: TextStyles.caption.copyWith(color: _soft(context, _WashInk.of(context)))))),
      );
}

/// Settings › Licences: the trademark and the code's licence (TRADEMARKS.md, LICENSE).
const _legalese = '© 2026 specmn studio. flacmn™ and the mn mark are trademarks of specmn studio. '
    'Open code under the Apache License 2.0.';

class _GroupFooter extends StatelessWidget {
  const _GroupFooter(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
        child: Text(text, style: TextStyle(fontSize: 13, color: _soft(context, _WashInk.of(context)) ?? ink3)),
      );
}

class _Group extends StatelessWidget {
  const _Group({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final wash = _WashInk.washOf(context);
    if (wash == null) {
      return Container(
        decoration: BoxDecoration(color: raised, borderRadius: BorderRadius.circular(corner)),
        clipBehavior: Clip.antiAlias,
        child: Material(type: MaterialType.transparency, child: _cells(null)),
      );
    }
    // on a wash, the group is the album's colour too (owner, 2026-11-02), a shade lighter on a dark wash or darker on
    // a light one so it stands out as something to press, painted as its own wash, its cells in that wash's ink
    final hsl = HSLColor.fromColor(wash), dark = lightInkOn(wash);
    final card = hsl.withLightness((hsl.lightness + (dark ? 0.07 : -0.07)).clamp(0.0, 1.0)).toColor();
    final on = inkOn(card);
    return ClipRRect(
      borderRadius: BorderRadius.circular(corner),
      child: CustomPaint(
        painter: Watercolor(card, children.length * 31 + card.toARGB32()),
        child: _WashInk(ink: on, wash: card,
            child: Material(type: MaterialType.transparency, child: _cells(on.withValues(alpha: 0.2)))),
      ),
    );
  }

  Widget _cells(Color? divider) => Column(children: [
        for (final (i, cell) in children.indexed) ...[
          if (i > 0) Divider(height: 1, indent: 52, color: divider),
          cell,
        ],
      ]);
}

class _Cell extends StatelessWidget {
  const _Cell({this.icon, required this.title, this.subtitle, this.trailing, this.onTap, this.chevron = false,
      this.iconColour = ink, this.titleColour = ink, this.selected});
  final Glyph? icon;
  final bool? selected;                 // one of a choice (Streaming quality): read out as selected or not
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool chevron;
  final Color iconColour, titleColour;

  @override
  Widget build(BuildContext context) {
    // on a group painted in the album's colour, everything in its ink (the purple accents too)
    final on = _WashInk.of(context);
    final iconColour = on ?? this.iconColour, titleColour = on ?? this.titleColour;
    return Semantics(
      selected: selected, inMutuallyExclusiveGroup: selected != null ? true : null,
      child: InkWell(
        onTap: onTap,
        highlightColor: on?.withValues(alpha: 0.12),
        child: Semantics(button: onTap != null ? true : null, child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: subtitle == null ? 48 : 60),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(children: [
              if (icon != null) ...[
                SpcIcon(icon!, size: 22,
                    color: onTap == null && trailing == null && subtitle == null
                        ? (on?.withValues(alpha: 0.3) ?? line) : iconColour),
                const SizedBox(width: 14),
              ],
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Text(title, style: TextStyle(fontSize: 16, color: titleColour)),
                    if (subtitle != null)
                      Text(subtitle!, style: TextStyle(fontSize: 13, color: _soft(context, on) ?? ink3)),
                    // at twice the text size and up, the trailing button goes under the title, as iOS's own
                    // Settings does, so the title keeps the width (owner, 2026-11-09, audit P4)
                    if (trailing != null && _AlbumRow.large(context))
                      Align(alignment: Alignment.centerLeft, child: trailing),
                  ]),
                ),
              ),
              if (!_AlbumRow.large(context)) ?trailing,
              // the detail colour: 3:1 on any group, ink3 on paper (faint read 2.5:1; audit 2026-12-01, P9)
              if (chevron) SpcIcon(Glyph.chevron, color: _soft(context, on) ?? ink3),
            ]),
          ),
        )),
      ));
  }
}

/// The albums received from computers (From flacmn), the space each takes, and Remove from phone: the one place the
/// app deletes music, and only its own received copies (the computer is told, so it doesn't send them again).
class StorageScreen extends StatelessWidget {
  const StorageScreen({super.key, required this.c});
  final Collection c;

  @override
  Widget build(BuildContext context) => ListenableBuilder(        // the wash follows the album playing, as Home's
        listenable: c,
        builder: (context, _) => _Page(
        c: c, title: _apple(context) ? 'On My iPhone' : 'On this phone', wash: _washColour(c), clear: true,
        body: Builder(
          builder: (context) {
            final into = c.receiver.into;
            final got = [for (final a in c.library.albums) if (c.docs.isNotEmpty && p.isWithin(into, a.dir)) a]
              ..sort((a, b) => b.size.compareTo(a.size));
            final total = got.fold(0, (s, a) => s + a.size);
            final files = _apple(context) ? 'Files' : 'your file manager';
            return ListView(children: [
              // the folder itself, in Files, where albums are copied in (was a tap on the row in Settings)
              _Row(
                leading: SpcIcon(Glyph.folder, color: _inkIn(context)),
                title: 'Open in $files', wrap: true,       // whole at large text (re-test N4)
                detail: 'See or copy in albums',
                onTap: c.folders.isEmpty ? null : () => _openOwnFolder(context, c, c.folders.first),
              ),
              const _Heading('Received from a computer'),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Text(
                    got.isEmpty
                        ? 'None. Copied-in albums: manage in $files.'
                        : 'Received: ${_bytes(total)}. Remove deletes this ${_device(context)}\'s copy only.',
                    style: TextStyle(fontSize: 13, color: _inkIn(context))),
              ),
              for (final a in got)
                _Row(
                  leading: CoverArt(c: c, album: a, size: 44, semantics: false),
                  wrap: true,                         // the whole title at any size, Remove under it when large (T5)
                  title: a.title, detail: '${a.artist} · ${withUnits(a.fmt)} · ${_bytes(a.size)}',
                  trailing: TextButton(
                    onPressed: () async {
                      final sure = await _confirm(context, 'Remove ${a.title} from this ${_device(context)}?',
                          'Send it again from flacmn on your computer to restore it.', 'Remove', destructive: true);
                      if (sure) await c.receiver.removeFromPhone(a.dir);
                    },
                    child: Text('Remove', style: TextStyle(color: _inkIn(context))),
                  ),
                ),
            ]);
          },
        ),
      ));
}

/// Pair with [k]: the code typed in an alert titled [title], asked again in place after a wrong one, its title saying
/// so (audit 2026-12-03: a wrong code closed the alert and the row had to be tapped again). The code taken, or null
/// when Cancel was chosen. Other refusals (too many wrong codes, out of reach) are thrown, to be said on the screen.
Future<String?> _pairWithCode(BuildContext context, Receiver r, Computer k, String title) async {
  var ask = title;
  for (;;) {
    if (!context.mounted) return null;
    final code = await _askName(context, ask, digits: true);
    if (code == null || code.trim().isEmpty) return null;
    try {
      await r.connect(k, code: code);
      return code;
    } on SyncException catch (e) {
      if (!e.unpaired) rethrow;
      ask = 'Wrong code. $title';         // the alert's title, which VoiceOver reads as it opens again
    }
  }
}

/// Forget [k] (a computer or a flacmn deck), after asking: a deck's albums leave the library.
Future<void> _forgetComputer(BuildContext context, Collection c, Computer k) async {
  final deck = c.streamer?.playerFor(k) != null;
  final sure = await _confirm(context, 'Forget ${shownName(k.name)}?',
      deck
          ? 'Streamed albums leave the library; downloads stay. Reconnecting needs its code.'
          : 'Reconnecting needs a new code.',
      'Forget', destructive: true);
  if (sure) await c.receiver.forget(k);
}

/// Connect to flacmn deck (owner, 2026-11-09: "Add a setting for the flacmn deck specifically 'Connect to Flacmn
/// deck'"), apart from Receive from computer: the deck paired with, with Forget and the room on its SD card; or, with
/// none paired, those on this Wi-Fi (found over Bonjour, `_flacmn._tcp`, told apart by [isDeck]), paired with the code
/// on the deck's screen, or one typed in by address. Its albums then join the library and stream from it. Once one is
/// paired, no others are looked for (owner, 2026-11-10: "no one is going to have two decks on the same network").
class DeckScreen extends StatefulWidget {
  const DeckScreen({super.key, required this.c});
  final Collection c;

  @override
  State<DeckScreen> createState() => _DeckScreenState();
}

/// Whether a computer found over Bonjour streams like flacmn deck: its TXT record says `kind=deck` (since 2026-11-10,
/// when the deck's name became the owner's own, "Sam's flacmn deck pro"), or `kind=server`, the deck's streaming
/// server alone on an always-on computer (flacmn-pi `piplayer.server`, 2026-11-26); an older deck named itself
/// "flacmn deck on …".
bool isDeck(Computer k) => k.kind == 'deck' || k.kind == 'server' || k.name.toLowerCase().contains('flacmn deck');

class _DeckScreenState extends State<DeckScreen> {
  late final r = widget.c.receiver..look();
  Computer? _connecting;
  String? _problem;
  // the decks listed are tried every 10 s while this is open: one switched off leaves the list (owner, 2026-12-04)
  late final Timer _probe = Timer.periodic(Receiver.probeEvery, (_) => unawaited(r.probe()));

  @override
  void initState() {
    super.initState();
    _probe;
  }

  @override
  void dispose() {
    _probe.cancel();
    super.dispose();
  }

  Future<void> _pair(Computer k) async {
    setState(() {
      _connecting = k;
      _problem = null;
    });
    try {
      if (!await r.isPaired(k)) {
        if (!mounted || await _pairWithCode(context, r, k, 'Code shown on ${shownName(k.name)}') == null) return;
      } else {
        try {
          await r.connect(k);
        } on SyncException catch (e) {
          if (!e.unpaired || !mounted) rethrow;
          if (await _pairWithCode(context, r, k, 'Code shown on ${shownName(k.name)}') == null) return;
        }
      }
      if (mounted && widget.c.streamer?.playerFor(k) == null) {
        setState(() => _problem = '${shownName(k.name)} isn\'t a Deck or server. For a computer: Receive from computer.');
      }
    } on SyncException catch (e) {
      if (mounted) setState(() => _problem = e.message);
    } finally {
      if (mounted) setState(() => _connecting = null);
    }
  }

  /// For a Wi-Fi that hides devices from Bonjour: the deck's address (its phone port is 8780).
  Future<void> _typeAddress() async {
    final typed = await _ask(context, 'The address',
        message: 'Shown under the Deck\'s pairing code.',
        placeholder: '192.168.1.30:8780', keyboard: TextInputType.url, action: 'Connect', words: false);
    if (typed == null || typed.trim().isEmpty || !mounted) return;
    final k = parseAddress(typed.contains(':') ? typed : '${typed.trim()}:8780');
    if (k == null) {
      setState(() => _problem = 'e.g. 192.168.1.30:8780');
      return;
    }
    await _pair(k);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([r, widget.c]),
        builder: (context, _) => _Page(
        c: widget.c, title: 'Stream from', wash: _washColour(widget.c), clear: true,
        body: Builder(
          builder: (context) {
            final s = widget.c.streamer, paired = [...?s?.players];
            // only those that answer now: one switched off or pulled from the network isn't offered (owner,
            // 2026-12-04)
            final found = [
              for (final x in r.onWifi)
                if (isDeck(x) && s?.playerFor(x) == null) x,
            ];
            final on = _WashInk.of(context) ?? ink;
            String albums(int n) => n == 1 ? '1 album' : '$n albums';
            return ListView(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Text(paired.isEmpty
                    ? 'Stream from a Deck or flacmn server. Pair with its code.'
                    : 'Its albums stream here.',
                    style: TextStyle(fontSize: 13, color: _inkIn(context))),
              ),
              // a live region with the alert mark, as Receive's: VoiceOver says a failed pairing (audit 2026-12-03)
              if (_problem != null) _Problem(_problem!),
              if (paired.isNotEmpty) ...[
                const _Heading('Paired'),
                for (final k in paired)
                  _Row(
                    leading: SpcIcon(Glyph.network, color: on),
                    title: shownName(k.name), lines: 2,
                    detail: [
                      k.address,
                      albums(widget.c.library.albums.where((a) => a.player == k.name).length),
                      if (s?.freeOn(k.id) case final free?) '${_bytes(free)} free on its SD card',
                      // whether it answered the last time it was asked, and how (audit 2026-12-03)
                      if (s != null) s.isDown(k.id) ? 'Out of reach'
                          : s.reachedAway(k.id) ? 'Reached away from home'
                          : s.reachedAtHome(k.id) ? 'Reached at home' : null,
                    ].nonNulls.join(' · '),
                    trailing: TextButton(
                      style: TextButton.styleFrom(foregroundColor: on, minimumSize: const Size(44, 44)),
                      onPressed: () => _forgetComputer(context, widget.c, k),
                      child: Text('Forget', semanticsLabel: 'Forget ${shownName(k.name)}',
                          style: const TextStyle(fontSize: 15, fontFamily: font)),
                    ),
                  ),
                // whether away from home can work, with the Deck's own reason when it can't (audit 2026-12-03: the
                // page promised "home and away" and nothing said whether away worked)
                for (final k in paired)
                  if (s != null) _Row(
                    leading: SpcIcon(Glyph.network, color: on),
                    title: 'Away from home', lines: 2,
                    detail: _awayLine(s, k.id),
                  ),
                for (final k in paired)
                  _Row(
                    leading: SpcIcon(Glyph.settings, color: on),
                    title: 'Tune your room',
                    detail: 'Measure and cut bass peaks below 300 Hz',
                    onTap: () => _open(context, RoomScreen(c: widget.c, deck: k)),
                  ),
                for (final k in paired) _PhonesPaired(c: widget.c, player: k, key: ValueKey('phones-${k.id}')),
              ] else ...[
                // only with no deck paired: nobody has two on one Wi-Fi (owner, 2026-11-10)
                const _Heading('On this Wi-Fi'),
                if (found.isEmpty)
                  _Row(
                    leading: MnDots(width: 28, colour: on, label: 'Looking'),
                    title: 'Looking for a Deck or server…', dim: true,
                  ),
                for (final x in found)
                  _Row(
                    leading: SpcIcon(Glyph.network, color: on),
                    title: shownName(x.name),
                    detail: x.address,
                    trailing: _connecting == x ? MnDots(width: 28, colour: on, label: 'Connecting') : null,
                    onTap: _connecting == null ? () => _pair(x) : null,
                  ),
                _Row(
                  leading: SpcIcon(Glyph.keyboard, color: on),
                  title: 'Type an address…',
                  onTap: _connecting == null ? _typeAddress : null,
                ),
              ],
            ]);
          },
        ),
      ));
}

/// Stream from's Away from home line for player [id]: ready (and how), or why not, as the player last said.
String _awayLine(Streamer s, String id) {
  final status = s.awayStatus(id)?.status, why = s.awayProblem(id), tailnet = s.tailnet(id).isNotEmpty;
  if (status == 'ready' || status == 'manual') return tailnet ? 'Ready · Tailscale too' : 'Ready';
  if (tailnet) return 'Through Tailscale only${why == null ? '' : ' · router: $why'}';
  if (why != null) return 'Not working: $why';
  return status == null ? 'Not set up on it' : 'Not set up';
}

/// The phones paired with a player, each with Remove but this one (a lost phone: flacmn-pi `DELETE /phone/phones`).
/// Read when shown; an older player, or one out of reach, shows nothing.
class _PhonesPaired extends StatefulWidget {
  const _PhonesPaired({super.key, required this.c, required this.player});
  final Collection c;
  final Computer player;

  @override
  State<_PhonesPaired> createState() => _PhonesPairedState();
}

class _PhonesPairedState extends State<_PhonesPaired> {
  List<PairedPhone>? _phones;

  @override
  void initState() {
    super.initState();
    _read();
  }

  Future<void> _read() async {
    final got = await widget.c.receiver.phonesOn(widget.player.id);
    if (mounted) setState(() => _phones = got);
  }

  Future<void> _remove(PairedPhone ph) async {
    final ok = await _confirm(context, 'Remove ${ph.device}?',
        'Stops streaming now. Re-pair with a new code.',
        'Remove', destructive: true);
    if (!ok || !mounted) return;
    if (!await widget.c.receiver.unpairPhone(widget.player.id, ph.id)) {
      if (mounted) _note(context, 'Couldn\'t reach ${shownName(widget.player.name)}');
      return;
    }
    await _read();
  }

  @override
  Widget build(BuildContext context) {
    final phones = _phones;
    if (phones == null || phones.isEmpty) return const SizedBox.shrink();
    final on = _WashInk.of(context) ?? ink;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _Heading('Phones paired with ${shownName(widget.player.name)}'),
      for (final ph in phones)
        _Row(
          leading: SpcIcon(Glyph.person, color: on),
          title: ph.you ? '${ph.device} (this ${_device(context)})' : ph.device,
          detail: ph.paired == null ? null : 'Paired ${_day(ph.paired!)}',
          trailing: ph.you
              ? null
              : TextButton(
                  style: TextButton.styleFrom(foregroundColor: on, minimumSize: const Size(44, 44)),
                  onPressed: () => _remove(ph),
                  child: Text('Remove', semanticsLabel: 'Remove ${ph.device}',
                      style: const TextStyle(fontSize: 15, fontFamily: font)),
                ),
        ),
    ]);
  }
}

String _day(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Receive albums sent from flacmn on a computer on the same Wi-Fi.
class ReceiveScreen extends StatefulWidget {
  const ReceiveScreen({super.key, required this.c});
  final Collection c;

  @override
  State<ReceiveScreen> createState() => _ReceiveScreenState();
}

class _ReceiveScreenState extends State<ReceiveScreen> {
  late final r = widget.c.receiver..look();           // the app's own: a copy carries on when this screen closes
  Computer? _connecting;
  String? _problem;                                     // why the last try to connect failed

  // the computers and decks listed are tried every 10 s while this is open (owner, 2026-12-04)
  late final Timer _probe = Timer.periodic(Receiver.probeEvery, (_) => unawaited(r.probe()));

  @override
  void initState() {
    super.initState();
    _probe;
    r.watched++;                                        // its problems said here, not in a note over it
    if (r.connected != null && !r.busy) unawaited(r.refresh());   // what's new there, and keep in step (likes)
  }

  @override
  void dispose() {
    _probe.cancel();
    r.watched--;
    super.dispose();
  }

  Future<void> _connect(Computer k) async {
    setState(() {
      _connecting = k;
      _problem = null;
    });
    try {
      String? code;
      if (!await r.isPaired(k)) {
        if (!mounted) return;
        code = await _pairWithCode(context, r, k, 'Code shown on ${shownName(k.name)}');
        if (code == null) return;
      } else {
        try {
          await r.connect(k);
        } on SyncException catch (e) {
          if (!e.unpaired || !mounted) rethrow;
          // forgotten there: say so, rather than asking for a code out of nowhere (re-test N3)
          code = await _pairWithCode(context, r, k, '${shownName(k.name)} forgot this ${_device(context)}. Code shown there');
          if (code == null) return;
        }
      }
      // a code typed and taken: say so (a tester, T12: nothing on the phone said it had paired)
      if (code != null && mounted && r.connected != null) _note(context, 'Paired with ${shownName(k.name)}');
    } on SyncException catch (e) {
      if (mounted) setState(() => _problem = e.message);     // said on the screen, until the next try
    } finally {
      if (mounted) setState(() => _connecting = null);
    }
  }

  /// For a Wi-Fi that hides devices from Bonjour: the address flacmn on the computer shows under its code.
  Future<void> _typeAddress() async {
    final typed = await _ask(context, 'Computer\'s address',
        message: 'Under the code in Send Music › Phone.',
        placeholder: '192.168.1.20:55324', keyboard: TextInputType.url, action: 'Connect', words: false);
    if (typed == null || typed.trim().isEmpty || !mounted) return;
    final k = parseAddress(typed);
    if (k == null) {
      setState(() => _problem = 'Address:port, e.g. 192.168.1.20:55324');
      return;
    }
    await _connect(k);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(        // the wash follows the album playing, as Home's
        listenable: Listenable.merge([r, widget.c]),
        builder: (context, _) => _Page(
        c: widget.c, title: 'Receive from computer', wash: _washColour(widget.c), clear: true,
        body: Builder(
          builder: (context) {
            final k = r.connected;
            // one row per address: Bonjour can report a computer twice (its IPv4 and IPv6 records, or found and
            // typed in), which showed as two rows of one computer (a tester, T7)
            final seen = <String>{};
            // (only those answering now, owner 2026-12-04)
            final byAddress = [for (final x in r.onWifi) if (seen.add('${x.host.toLowerCase()}:${x.port}')) x];
            // and one typed in that Bonjour also finds (same name and port) shows once, as the found row (re-test N2)
            final found = [for (final x in byAddress)
              if (!x.typed || !byAddress.any((y) => !y.typed && y.port == x.port && shownName(y.name) == shownName(x.name))) x];
            // one row for a computer or deck found on this Wi-Fi (computers, then decks under their own heading)
            Widget computerRow(Computer x) => _Row(
            leading: SpcIcon(isDeck(x) || x.typed ? Glyph.network : Glyph.computer, color: _inkIn(context)),
            title: shownName(x.name),
            // no address under a found computer (UX audit 2026-11-17, R2): its port only when two rows would
            // otherwise look alike (two copies of flacmn on one computer); a typed one says what was typed
            detail: x.typed ? (x.name == x.address ? 'Added by address' : 'Added by address · ${x.address}')
                : found.where((y) => !y.typed && shownName(y.name) == shownName(x.name)).length > 1
                    ? 'Port ${x.port}' : null,
            trailing: _connecting == x
                ? MnDots(width: 28, colour: _WashInk.of(context) ?? ink, label: 'Connecting')
                // only what's paired or typed in has anything to forget (a Forget that left the row as it
                // was read as broken, owner 2026-11-09)
                : r.paired(x)
                    ? IconButton(icon: SpcIcon(Glyph.close, color: _detailIn(context)),
                        tooltip: 'Forget ${shownName(x.name)}',
                        onPressed: _connecting == null ? () => _forgetComputer(context, widget.c, x) : null)
                    : null,
            onTap: _connecting == null ? () => _connect(x) : null,
          );
            return PullToRefresh(                 // pull down to ask the computer again
              colour: _inkIn(context),
              onRefresh: k == null ? () async {} : r.refresh,
              child: ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
              // the hint only until something is connected (a tester, T12)
              if (k == null)
                Padding(
                  padding: EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: Text('Open Send Music › Phone in flacmn on your computer, then tap it below.', style: TextStyle(fontSize: 13, color: _inkIn(context))),
                ),
              // a problem in the wash's ink with the alert mark: the state red read at about 1.3:1 on a dark wash, so a
              // failed tap looked like nothing happening (a tester, T3 and T7)
              if (_problem != null) _Problem(_problem!),
              if (k == null) ...[
                const _Heading('Computers on this Wi-Fi'),
                if (found.isEmpty) ...[
                  _Row(
                    leading: MnDots(width: 28, colour: _WashInk.of(context) ?? ink, label: 'Looking'),
                    title: 'Looking for flacmn…', dim: true,
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Text('Not found? Type the address shown under the code.',
                        style: TextStyle(fontSize: 12, color: _detailIn(context))),
                  ),
                ],
                for (final x in found.where((x) => !isDeck(x))) computerRow(x),
                _Row(
                  leading: SpcIcon(Glyph.keyboard, color: _inkIn(context)),
                  title: 'Type an address…',
                  onTap: _connecting == null ? _typeAddress : null,
                ),
                // a Deck is paired on its own page, reached from here too before one is (owner, 2026-12-03)
                if (!hasDeck(widget.c)) _ConnectDeck(c: widget.c),
                // flacmn decks apart from the computers (they were listed as computers, a deck as "FLACMN")
                if (hasDeck(widget.c) && found.any(isDeck)) ...[
                  const _Heading('Decks on this Wi-Fi'),
                  for (final x in found.where(isDeck)) computerRow(x),
                ],
              ] else if (r.player) ...[
                _Heading(shownName(k.name)),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Text('${r.albums.length} albums stream from it on this Wi-Fi. Download keeps one here.',
                      style: TextStyle(fontSize: 13, color: _inkIn(context))),
                ),
                if (r.error != null) _Problem(r.error!),
                TextButton(onPressed: r.busy ? null : r.refresh,
                    child: Text('Look again', style: TextStyle(color: _inkIn(context)))),
                TextButton(onPressed: () => _forgetComputer(context, widget.c, k),
                    child: Text('Forget ${shownName(k.name)}', style: TextStyle(color: _inkIn(context)))),
              ] else ...[
                _Heading('From ${shownName(k.name)}'),
                // its albums, to choose here (2026-12-04, from the feature audit): not on a computer that's older
                if (r.canChoose && !r.libraryOlder)
                  _Row(
                    leading: SpcIcon(Glyph.add, color: _inkIn(context)),
                    title: 'Choose albums',
                    trailing: SpcIcon(Glyph.chevron, color: _detailIn(context)),
                    onTap: () => _open(context, ChooseAlbumsScreen(c: widget.c)),
                  ),
                if (r.getting != null)
                  _Row(
                    leading: MnDots(width: 28, colour: _WashInk.of(context) ?? ink, label: 'Getting ready'),
                    title: r.getting!, dim: true,
                  ),
                if (r.albums.isEmpty && r.getting == null)
                  Padding(padding: EdgeInsets.all(16),
                      child: Text(r.canChoose && !r.libraryOlder
                          ? 'Nothing to send. Choose albums here or in flacmn on your computer.'
                          : 'Nothing to send. Choose albums in flacmn on your computer, then Look again.', style: TextStyle(fontSize: 13, color: _detailIn(context)))),
                for (final a in r.albums)
                  _Row(
                    title: a.title, strong: true, detail: '${a.artist} · ${_bytes(a.size)}',
                    trailing: (r.have[a.id] ?? 0) >= a.size
                        ? SpcIcon(Glyph.check, color: _inkIn(context))      // the ink: green faded on a dark wash
                        : (r.have[a.id] ?? 0) > 0     // the mn's dots light up as the album arrives
                            ? MnDots(width: 42, progress: r.have[a.id]! / a.size, colour: _WashInk.of(context) ?? ink, label: 'Received')
                            : null,
                  ),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: r.busy
                      ? Row(children: [
                          Expanded(child: Text(r.timeLeft ?? 'Receiving…', style: TextStyle(fontSize: 13, color: _inkIn(context)))),
                          TextButton(onPressed: r.stop, child: Text('Stop', style: TextStyle(color: _inkIn(context)))),
                        ])
                      : FilledButton(
                          style: FilledButton.styleFrom(backgroundColor: _inkIn(context),
                              foregroundColor: _WashInk.washOf(context) ?? scr,
                              // nothing left to receive: the words in the wash's ink on its own wash, outlined, not a
                              // faint grey fill (a tester, T3)
                              disabledBackgroundColor: Colors.transparent, disabledForegroundColor: _inkIn(context),
                              side: BorderSide(color: _inkIn(context).withValues(alpha: 0.4)), shape: cornered),
                          onPressed: r.remaining > 0 ? r.receiveAll : null,
                          child: Text(r.remaining > 0 ? 'Receive ${_bytes(r.remaining)}' : r.albums.isEmpty ? 'Nothing to receive' : 'All received'),
                        ),
                ),
                if (r.error != null) _Problem(r.error!),
                TextButton(onPressed: r.busy ? null : r.refresh,
                    child: Text('Look again', style: TextStyle(color: _inkIn(context)))),
              ],
            ]));
          },
        ),
      ));
}

/// The paired computer's albums, to choose which come to this phone (2026-12-04, from the feature audit: "choosing
/// albums from the phone"; docs/receive-from-desktop.md, "Choosing albums on the phone"). Tap to pick, Get to ask the
/// computer: they join its On my phone, at the size it would choose, and are copied here as any receive. Albums on its
/// On my phone already are ticked and can't be picked. Opened from Receive while a computer is connected.
class ChooseAlbumsScreen extends StatefulWidget {
  const ChooseAlbumsScreen({super.key, required this.c});
  final Collection c;

  @override
  State<ChooseAlbumsScreen> createState() => _ChooseAlbumsScreenState();
}

class _ChooseAlbumsScreenState extends State<ChooseAlbumsScreen> {
  late final r = widget.c.receiver;
  final _picked = <String>{};
  final _text = TextEditingController();

  @override
  void initState() {
    super.initState();
    r.watched++;
    if (r.library == null) unawaited(r.readLibrary());
  }

  @override
  void dispose() {
    r.watched--;
    _text.dispose();
    super.dispose();
  }

  static bool _matches(LibraryAlbum a, String q) {
    final words = q.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    final hay = '${a.artist} ${a.title} ${a.year}'.toLowerCase();
    return words.every(hay.contains);
  }

  Future<void> _get() async {
    final ids = _picked.toList();
    final all = r.library ?? const <LibraryAlbum>[];
    final one = ids.length == 1 ? all.where((a) => a.id == ids.single).firstOrNull : null;
    setState(_picked.clear);
    if (mounted) Navigator.of(context).maybePop();          // back to Receive, which shows it arriving
    await r.want(ids, what: one?.title);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([r, widget.c]),
        builder: (context, _) {
          final k = r.connected, all = r.library;
          final q = _text.text.trim();
          final shown = all == null ? const <LibraryAlbum>[] : [for (final a in all) if (q.isEmpty || _matches(a, q)) a];
          final size = (all ?? const <LibraryAlbum>[])
              .where((a) => _picked.contains(a.id)).fold(0, (n, a) => n + a.size);
          return _Page(
            c: widget.c, title: 'Choose albums', subtitle: k == null ? null : 'On ${shownName(k.name)}',
            wash: _washColour(widget.c), clear: true,
            body: Builder(builder: (context) {
              if (k == null || !r.canChoose) {
                return _Empty(text: r.error ?? 'Not connected. Connect on Receive from computer.');
              }
              if (r.libraryOlder) return _Empty(text: answeredWith(k.name, 404));
              if (all == null) {
                return ListView(children: [
                  if (r.error != null) _Problem(r.error!)
                  else _Row(leading: MnDots(width: 28, colour: _WashInk.of(context) ?? ink, label: 'Reading'),
                      title: 'Reading ${shownName(k.name)}…', dim: true),
                ]);
              }
              return Column(children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                  child: TextField(
                    controller: _text, textInputAction: TextInputAction.search,
                    style: TextStyle(fontSize: 17, color: _inkIn(context)), cursorColor: _inkIn(context),
                    decoration: InputDecoration(
                      hintText: 'Artists, albums', border: InputBorder.none,
                      hintStyle: TextStyle(color: _detailIn(context)),
                      prefixIcon: SpcIcon(Glyph.search, color: _detailIn(context)),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                Expanded(
                  child: PullToRefresh(
                    colour: _inkIn(context),
                    onRefresh: r.readLibrary,
                    child: ListView.builder(
                      physics: const AlwaysScrollableScrollPhysics(),
                      itemCount: shown.length + 1,
                      itemBuilder: (context, i) {
                        if (i == shown.length) {
                          return shown.isEmpty
                              ? Padding(padding: const EdgeInsets.all(16),
                                  child: Text(all.isEmpty ? 'No albums on ${shownName(k.name)}' : 'Nothing found',
                                      style: TextStyle(fontSize: 13, color: _detailIn(context))))
                              : const SizedBox(height: 8);
                        }
                        final a = shown[i], picked = _picked.contains(a.id);
                        final word = a.mixed ? 'Mixed' : shownQuality(a.quality, null).word;
                        return _Row(
                          leading: _LibraryCover(r: r, album: a),
                          title: a.title, strong: true, selected: picked,
                          detail: [a.artist, if (a.year.isNotEmpty) a.year, if (word.isNotEmpty) word,
                              if (a.size > 0) _bytes(a.size)].join(' · '),
                          trailing: a.onPhone
                              ? SpcIcon(Glyph.check, color: _detailIn(context), semanticLabel: 'On this ${_device(context)}')
                              : picked ? SpcIcon(Glyph.check, color: _inkIn(context), semanticLabel: 'Chosen') : null,
                          onTap: a.onPhone || r.getting != null ? null
                              : () => setState(() => picked ? _picked.remove(a.id) : _picked.add(a.id)),
                        );
                      },
                    ),
                  ),
                ),
                if (_picked.isNotEmpty)
                  SafeArea(top: false, child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    child: SizedBox(width: double.infinity, child: FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: _inkIn(context),
                          foregroundColor: _WashInk.washOf(context) ?? scr, shape: cornered),
                      onPressed: r.busy || r.getting != null ? null : _get,
                      child: Text('Get ${_picked.length == 1 ? '1 album' : '${_picked.length} albums'} · about ${_bytes(size)}'),
                    )),
                  )),
              ]);
            }),
          );
        },
      );
}

/// A library album's small cover, read from the computer (kept for the session), or the no-cover tile.
class _LibraryCover extends StatelessWidget {
  const _LibraryCover({required this.r, required this.album});
  final Receiver r;
  final LibraryAlbum album;

  @override
  Widget build(BuildContext context) {
    final blank = Container(width: 36, height: 36, color: _detailIn(context).withValues(alpha: 0.2));
    if (album.cover == null) return blank;
    return FutureBuilder<List<int>?>(
      future: r.coverOf(album),
      builder: (context, snap) {
        final bytes = snap.data;
        if (bytes == null || bytes.isEmpty) return blank;
        return Image.memory(Uint8List.fromList(bytes), width: 36, height: 36, fit: BoxFit.cover, gaplessPlayback: true,
            cacheWidth: 108, errorBuilder: (_, _, _) => blank);
      },
    );
  }
}

/// flacmn's one list row (2026-10-28), in place of Material's ListTile, so every list reads alike: a cover or glyph in
/// a 36 pt column, the title at the row size with the detail under it, something on the right, and the app's one
/// touch (the selected-row colour, or [press]: an album's colour for its songs).
class _Row extends StatelessWidget {
  const _Row({required this.title, this.detail, this.leading, this.trailing, this.onTap, this.selected = false,
      this.strong = false, this.dim = false, this.press, this.inset = 16, this.lines = 1, this.ink, this.wrap = false});
  final String title;
  final bool wrap;              // the whole title on as many lines as it takes, the trailing under it when the text is large
  final Color? ink;             // its words' colour on a wash (the detail at 80 %)
  final String? detail;
  final Widget? leading, trailing;
  final VoidCallback? onTap;
  final bool selected, strong, dim;
  final Color? press;
  final double inset;
  final int lines;              // the detail's

  @override
  Widget build(BuildContext context) {
    final ink = this.ink ?? _WashInk.of(context);
    final under = wrap && trailing != null && _AlbumRow.large(context);
    return Material(
        color: selected ? sel : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          highlightColor: press ?? ink?.withValues(alpha: 0.12),
          child: Semantics(button: onTap != null ? true : null, child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: inset, vertical: 8),
              child: Row(children: [
                if (leading != null) ...[
                  ConstrainedBox(constraints: const BoxConstraints(minWidth: 36),
                      child: Center(widthFactor: 1, child: leading)),
                  const SizedBox(width: 14),
                ],
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Text(title, maxLines: wrap ? null : 1, overflow: wrap ? null : TextOverflow.ellipsis,
                        style: (strong ? TextStyles.rowStrong : TextStyles.row)
                            .copyWith(color: dim ? (_soft(context, ink) ?? ink3) : ink)),   // dim: the detail colour, 4.5:1 (audit 2026-12-01, P2)
                    if (detail != null)
                      Padding(padding: const EdgeInsets.only(top: 2),
                          child: Text(detail!, maxLines: wrap ? null : lines, overflow: wrap ? null : TextOverflow.ellipsis,
                              style: TextStyles.detail.copyWith(color: _soft(context, ink)))),
                    if (under) Align(alignment: Alignment.centerLeft, child: trailing),
                  ]),
                ),
                if (trailing != null && !under) ...[const SizedBox(width: 8), trailing!],
              ]),
            ),
          )),
        ),
      );
  }
}



/// A press in an album's colour (owner, 2026-10-28: albums and artists light up in it, not grey), light enough to
/// read the row through.
Color _pressIn(Album a) => scopeColour(a).withValues(alpha: 0.28);

/// A song lifted to be moved in Up Next or a playlist, lying flat, with no Material shadow under it: on paper tinted
/// with its album's colour; on a wash it stays on the wash, edged in the wash's ink, as its words are in that ink (on
/// the album's tint over paper a light ink read 1.3:1: audit 2026-12-01, P4).
Widget _lifted(Collection c, String path, Widget child, {Color? wash}) {
  if (wash != null) {
    final side = BorderSide(color: inkOn(wash).withValues(alpha: 0.5));
    return Material(color: wash, shape: Border(top: side, bottom: side), child: child);
  }
  final e = c.entry(path);
  return Material(
    color: e == null ? sel : Color.alphaBlend(scopeColour(e.album).withValues(alpha: 0.22), scr),
    child: child,
  );
}



/// The song playing, at the top of Up Next: a small Now playing card, its cover larger than the rows', with the
/// live scope (or the dot while paused) in the album's colour, as in the album.
class _Playing extends StatelessWidget {
  const _Playing({required this.c, required this.path, this.ink});
  final Collection c;
  final String path;
  final Color? ink;             // on its album's wash: the wash's ink in place of the album's colour

  @override
  Widget build(BuildContext context) {
    final e = c.entry(path);
    if (e == null) return _SongRow(c: c, path: path, selected: true, ink: ink);
    // the title in the page's ink, and the album's colour only for the live scope or the dot, where it reads at 3:1 on
    // the paper (audit 2026-12-03, P1-1: since the Queue went to paper the title was the album's colour, 1.37:1 on a
    // yellow album, 1.00:1 on one with no cover), as [sheetTint] does on a sheet
    final words = ink ?? _inkIn(context), colour = ink ?? markOn(scopeColour(e.album), scr);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Row(children: [
        CoverArt(c: c, album: e.album, size: 56),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(e.track.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyles.rowStrong.copyWith(color: words)),
            const SizedBox(height: 2),
            Text('${e.track.by(e.album)} · ${e.album.title}', maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyles.detail.copyWith(color: _soft(context, ink))),
          ]),
        ),
        const SizedBox(width: 12),
        Semantics(label: c.engine.playing ? 'Playing' : 'Paused', child: SizedBox.square(dimension: 20,
            child: c.engine.playing
                ? ScopeView(collection: c, colour: colour, stroke: 1, calm: true)
                : Center(child: DecoratedBox(decoration: BoxDecoration(color: colour, shape: BoxShape.circle),
                    child: const SizedBox.square(dimension: 9))))),
      ]),
    );
  }
}

/// Something that went wrong, in the wash's ink with the alert mark: the state red read at about 1.3:1 on a dark wash
/// (a tester, release 2026-12, T3).
/// A sample rate as the formats write it: "48 kHz", "44.1 kHz" (not "48.0 kHz").
String _kHz(num hz) {
  final k = hz / 1000;
  return '${k == k.roundToDouble() ? k.toInt() : k.toStringAsFixed(1)}${nb}kHz';
}

class _Problem extends StatelessWidget {
  const _Problem(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Semantics(liveRegion: true, child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 1), child: SpcIcon(Glyph.info, size: 16, color: _inkIn(context))),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: TextStyle(fontSize: 13, color: _inkIn(context)))),
        ])),
      );
}

/// Settings' On My iPhone line: what the app's own folder holds, and that albums are removed there (a tester, T6: Storage,
/// folded in here on 2026-11-25, couldn't be found).
String _onPhoneLine(Collection c) {
  final mine = c.docs.isEmpty ? const <Album>[] : [for (final a in c.library.albums) if (p.isWithin(c.docs, a.dir)) a];
  final n = mine.length, size = mine.fold(0, (s, a) => s + a.size);
  return ['$n album${n == 1 ? '' : 's'}', if (size > 0) _bytes(size), if (n > 0) 'Remove albums'].join(' · ');
}

class _Heading extends StatelessWidget {
  const _Heading(this.text, {this.ink});
  final String text;
  final Color? ink;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Align(alignment: Alignment.centerLeft,
            child: Semantics(header: true, label: text, excludeSemantics: true, child: Text(text.toUpperCase(),
                style: TextStyles.caption.copyWith(color: _soft(context, ink ?? _WashInk.of(context)))))),
      );
}

String _bytes(int n) => n >= 1e9 ? '${(n / 1e9).toStringAsFixed(1)} GB' : '${(n / 1e6).ceil()} MB';

class _Empty extends StatelessWidget {
  const _Empty({this.text = 'No music found. Pull down to look again.'});
  final String text;

  @override
  Widget build(BuildContext context) =>
      Center(child: Text(text, style: TextStyle(fontSize: 14, color: _soft(context, _WashInk.of(context)) ?? ink3)));
}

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
          // the colour of the screen it's on (owner, 2026-12-04: "make the now playing card assume whatever color the
          // screen its on has (it should be off-white everywhere except in an album view)"): an album's page gives
          // its wash, every other page is off-white paper with charcoal words, a thin line along its top either way
          final wash = _WashInk.washOf(context);
          final bg = wash ?? scr, on = wash == null ? ink : inkOn(wash), soft = wash == null ? ink2 : detailOn(wash);
          final edge = wash == null ? line : on.withValues(alpha: 0.14);
          // on Android the navigation bar, see-through over it, takes its icons in the bar's ink. Its words grow with
          // the text size only to 1.3x, as Home's rows do: beyond that the two lines outgrow the 56 pt bar
          // (the lists keep clear of its height) and the title is cut to a letter or two; Now playing has them in full
          return MediaQuery.withClampedTextScaling(maxScaleFactor: 1.3, child: AnnotatedRegion<SystemUiOverlayStyle>(
              value: _statusFor(on), child: DecoratedBox(
              decoration: BoxDecoration(color: bg, border: Border(top: BorderSide(color: edge))),
              child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: () => openNowPlaying(Navigator.of(context), c),
              child: Semantics(button: true, onTapHint: 'Open Now playing', child: _SkipSwipe(
                onNext: c.engine.index + 1 < c.queue.length ? c.next : null,
                onBack: () => c.engine.index > 0 ? c.skipTo(c.engine.index - 1) : c.seek(0),
                builder: (slide) => Padding(
                padding: EdgeInsets.fromLTRB(m, 12, m, NowBar.foot(context)),
                child: Row(children: [
                  // the cover and the song follow the finger, and slide out and in on a skip (owner, 2026-10-30)
                  Expanded(child: slide(Row(children: [
                    CoverArt(c: c, album: a, size: side, semantics: false),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min,
                          children: [
                        Text(t?.title ?? a.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 15, color: on, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 2),
                        Text(a.artist, maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13, color: soft)),
                      ]),
                    ),
                  ]))),
                  // the song, condensed (owner, 2026-11-02), where there's room for it beside the title
                  if (MediaQuery.sizeOf(context).width >= 360 && c.nowPath != null) ...[
                    const SizedBox(width: 12),
                    ListenableBuilder(listenable: c.progress,
                        builder: (context, _) => MiniWave(c: c, path: c.nowPath!, colour: on, rest: on.withValues(alpha: 0.25))),
                  ],
                  const SizedBox(width: 12),
                  SizedBox.square(           // as wide as the cover, mirroring it in the other corner; no box drawn
                    dimension: side,
                    child: IconButton(
                      onPressed: c.toggle,
                      style: const ButtonStyle(splashFactory: NoSplash.splashFactory,     // no reaction on a press
                          overlayColor: WidgetStatePropertyAll(Colors.transparent)),
                      color: on,
                      iconSize: 36,
                      icon: c.waiting ? MnDots(width: 28, colour: on, label: 'Fetching the song')
                          : SpcIcon(c.playing ? Glyph.pause : Glyph.play,
                              semanticLabel: c.playing ? 'Pause' : 'Play'),
                    ),
                  ),
                ]),
              ))),
            ),
          ))));
        },
      );

  static const side = 56.0;                 // the cover, and the play button mirroring it
  static double margin(BuildContext context) => MediaQuery.paddingOf(context).bottom > 0 ? 24.0 : 12.0;

  /// The room under the cover and the play button: the margin on the iPhone, where it clears the home indicator; on
  /// Android, whose navigation bar (48 dp of buttons, or the gesture handle) lies see-through over the bar, its height
  /// and 12 more, so the buttons don't sit on the song.
  static double foot(BuildContext context) => _apple(context)
      ? margin(context) : math.max(margin(context), MediaQuery.paddingOf(context).bottom + 12);

  /// How tall the bar stands from the screen's bottom edge (0 with nothing playing).
  static double height(BuildContext context, Collection c) =>
      c.nowAlbum == null ? 0 : 1 + 12 + side + foot(context);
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
          return Stack(children: [
            Positioned.fill(child: MediaQuery(
              data: mq.copyWith(padding: mq.padding.copyWith(bottom: math.max(h, mq.padding.bottom))),
              child: child,
            )),
            Positioned(left: 0, right: 0, bottom: 0, child: NowBar(c: c)),
          ]);
        },
      );
}

/// The playing bar's swipe: left for the next song, right for the one before (owner, 2026-10-29). The cover and the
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
  late final _x = AnimationController.unbounded(vsync: this);   // how far the song has moved, in points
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
    // Reduce Motion: no slide off and in, the song simply changes (audit 2026-12-03, P2-1)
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
    _x.value = next ? w * 0.6 : -w * 0.6;              // the new song comes in from the other side
    await _x.animateTo(0, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
  }

  Widget _slide(Widget child) => LayoutBuilder(builder: (context, box) {
        _width = box.maxWidth;
        return AnimatedBuilder(
          animation: _x,
          builder: (context, child) => Opacity(
            opacity: (1 - _x.value.abs() / _width).clamp(0.0, 1.0),
            child: Transform.translate(offset: Offset(_x.value, 0), child: child),
          ),
          child: child,
        );
      });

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
                  _x.value = x < 0 && widget.onNext == null ? x * 0.98 : x;   // no next song: it gives a little
                })
                ..onEnd = ((d) => _end(d.velocity.pixelsPerSecond.dx))
                ..onCancel = (() => _end(0));
            }),
          },
          child: widget.builder(_slide),
        ),
      );
}

/// Where the music plays, the speaker button left of Previous (owner, 2026-11-25: "I want the flacmn control button
/// on the now playing page to replace the airplay button. I want that to be a speaker button that allows you to see
/// the deck or any bluetooth speakers"). With a flacmn deck on this Wi-Fi it lists this phone, the deck (its own music)
/// and iOS's speakers; without one it opens iOS's list of speakers straight away (AirPlay, Bluetooth, headphones), as
/// the AirPlay button did.
class _Speakers extends StatelessWidget {
  const _Speakers({required this.c, required this.colour});
  final Collection c;
  final Color colour;

  @override
  Widget build(BuildContext context) {
    final apple = defaultTargetPlatform == TargetPlatform.iOS;
    final deck = c.onDeck || c.deckRemote != null;
    return IconButton(
      color: colour, iconSize: 26,
      tooltip: c.onDeck ? 'Speakers: ${_deckName(c)}' : 'Speakers',
      constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      icon: const SpcIcon(Glyph.speaker),
      onPressed: () async {
        unawaited(c.receiver.probe());    // the deck offered only while it answers: tried again for next time
        if (!deck) {
          await c.audio.showOutputs();
          return;
        }
        final name = _deckName(c);
        final r = await _sheet<int>(context, title: 'Play on', acts: [
          (icon: c.onDeck ? Glyph.speaker : Glyph.check, label: 'This ${_device(context)}', value: 0, colour: ink),
          (icon: c.onDeck ? Glyph.check : Glyph.network, label: '$name · its library', value: 1, colour: ink),
          if (apple) (icon: Glyph.speaker, label: 'AirPlay and Bluetooth speakers', value: 2, colour: ink),
        ]);
        if (r == null) return;
        switch (r.value) {
          case 0:
            if (c.onDeck) await c.playHere();
          case 1:
            if (!c.onDeck) await c.playOnDeck();
          case _:
            if (c.onDeck) await c.playHere();      // a speaker of the phone's: the music comes back here first
            await c.audio.showOutputs();
        }
      },
    );
  }
}

String _deckName(Collection c) => shownName(c.deckName ??
    c.streamer?.players.where((k) => k.id == c.deckRemote?.player).firstOrNull?.name ?? 'Deck');

/// How much to scale [style] so the longest word of [text] fits in [width] at the current text size (1 when it fits):
/// a long word is set smaller rather than broken inside (the UX audit, R23).
double _wordFit(BuildContext context, String text, TextStyle style, double width) {
  if (!width.isFinite || width <= 0) return 1;
  final scaler = MediaQuery.textScalerOf(context);
  var widest = 0.0;
  for (final w in text.split(RegExp(r'\s+'))) {
    if (w.isEmpty) continue;
    final tp = TextPainter(text: TextSpan(text: w, style: style), textDirection: TextDirection.ltr, textScaler: scaler)..layout();
    widest = math.max(widest, tp.width);
  }
  return widest <= width ? 1 : (width / widest).clamp(0.5, 1.0);
}

/// Under Now playing's controls while it plays on flacmn deck: the deck's volume, and why the deck didn't do something.
/// Where it plays is picked with the speaker button ([_Speakers]).
class _OnDeck extends StatelessWidget {
  const _OnDeck({required this.c, required this.on, required this.detail});
  final Collection c;
  final Color on, detail;

  @override
  Widget build(BuildContext context) {
    return Column(mainAxisSize: MainAxisSize.min, children: [
      const SizedBox(height: 4),
      if (c.onDeck && c.deckVolume != null)
        Row(children: [
          Text('VOLUME', style: TextStyles.caption.copyWith(color: detail)),
          Expanded(child: SliderTheme(
            data: SliderTheme.of(context).copyWith(activeTrackColor: on, inactiveTrackColor: on.withValues(alpha: 0.25),
                thumbColor: on, overlayColor: on.withValues(alpha: 0.12), trackHeight: 3,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7)),
            child: Slider(value: c.deckVolume!.toDouble(), max: 100, divisions: 100,
                semanticFormatterCallback: (x) => 'Volume ${x.round()}',
                onChanged: (x) => c.setDeckVolume(x.round())),
          )),
          SizedBox(width: 28, child: Text('${c.deckVolume}', textAlign: TextAlign.right,
              style: TextStyles.label.copyWith(color: detail, fontFeatures: TextStyles.figures))),
        ]),
      if (c.onDeck && c.deckError != null)
        Semantics(liveRegion: true, child: Text(c.deckError!, textAlign: TextAlign.center, maxLines: 2,
            style: TextStyle(fontSize: 13, color: detail))),
    ]);
  }
}
