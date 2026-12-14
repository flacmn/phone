part of '../screens.dart';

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
    excludeSemantics: true, // the initials of a blank cover aren't read out
    child: SizedBox.square(
      dimension: size,
      child: ClipRect(
        // square corners
        child: FutureBuilder<Uint8List?>(
          initialData: c.coverNow(album),
          future: c.coverBytes(album),
          builder: (context, snap) =>
              snap.data != null ? _image(snap.data!, MediaQuery.maybeDevicePixelRatioOf(context) ?? 3) : _blank(),
        ),
      ),
    ),
  );

  /// Two decoded sizes per cover, shared by every screen (the same bytes give the same image key): one for lists and
  /// the playing bar, one for the big covers. A big cover not decoded yet shows the small one meanwhile, so a cover
  /// growing into the album's page or Now playing never flashes blank.
  /// A third, between them, for the bands' 96 pt covers (288 px), which took the 1080 px one: each
  /// row decoded a big cover as it scrolled in, and the decoded covers didn't all fit in memory, so scrolling back
  /// decoded them again and Albums scrolled slowly.
  ///
  /// The big one is decoded at the size it's drawn (its points times the screen's
  /// pixels per point), rounded up to a few shared steps: a 172 pt card at 3x took the 1080 px step, 4.7 MB a cover
  /// against 1.2 MB at 576, so Albums and Home's shelf decoded again on every scroll back.
  Widget _image(Uint8List bytes, double dpr) {
    final small = ResizeImage(MemoryImage(bytes), width: 192, policy: ResizeImagePolicy.fit);
    Widget smallImage() =>
        Image(image: small, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, _, _) => _blank());
    final px = size * dpr;
    if (px <= 192) return smallImage();
    return Image(
      image: ResizeImage(MemoryImage(bytes), width: decodeStep(px), policy: ResizeImagePolicy.fit),
      fit: BoxFit.cover,
      gaplessPlayback: true,
      frameBuilder: (_, child, frame, sync) => frame == null && !sync ? smallImage() : child,
      errorBuilder: (_, _, _) => _blank(),
    );
  }

  /// The width a cover drawn [px] pixels wide is decoded at: the first shared step that covers it.
  static int decodeStep(double px) => const [384, 576, 768, 1080].firstWhere((w) => px <= w, orElse: () => 1080);

  // no cover: the colour an album without one takes (off-white, charcoal in dark mode: `noCoverTrace`) with desktop's
  // picture mark in its ink, as desktop's card
  // on paper the off-white tile had no edge (1.00:1): there it's desktop's sunk tint
  // (`.cover-blank`, --surface-sunk), so a grid keeps its squares
  Widget _blank() {
    final fill = contrastRatio(noCoverTrace, scr) < 1.1 ? sunk : noCoverTrace;
    return ColoredBox(
      color: fill,
      child: Center(
        child: SpcIcon(Glyph.image, size: size * 0.3, color: detailOn(fill)),
      ),
    );
  }
}

/// A row on a watercolour wash ([Watercolor]); its press shows above the wash.
class _Wash extends StatelessWidget {
  const _Wash({required this.colour, required this.seed, required this.child});
  final Color colour;
  final int seed;
  final Widget child;

  // a hairline along its top in its ink, as between an album's songs
  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      painter: Watercolor(colour, seed),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: inkOn(colour).withValues(alpha: 0.14))),
        ),
        child: Material(type: MaterialType.transparency, child: child),
      ),
    ),
  );
}

/// The album playing, in its row: the small live scope (or, paused, a dot), in the row's ink.
class _NowMark extends StatelessWidget {
  const _NowMark({required this.c, required this.colour});
  final Collection c;
  final Color colour;

  @override
  Widget build(BuildContext context) => Semantics(
    label: c.engine.playing ? 'Playing' : 'Paused',
    child: SizedBox.square(
      dimension: 20,
      child: c.engine.playing
          ? ScopeView(collection: c, colour: colour, stroke: 1.2, calm: true)
          : Center(
              child: DecoratedBox(
                decoration: BoxDecoration(color: colour, shape: BoxShape.circle),
                child: const SizedBox.square(dimension: 9),
              ),
            ),
    ),
  );
}
