part of '../screens.dart';

/// Albums, Artists and Playlists: off-white paper with charcoal words, a back arrow, the title and Search in a bar,
/// then [body].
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
      body: _UnderBar(
        c: c,
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              // at least 48 high, taller with a large text size: the title's top was cut at 3.1x, 62 pt in a 48 pt bar;
              // the title grows to twice its size, as far as a word as long as "Playlists"
              // fits beside the arrow and Search on a 320 pt phone
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(
                  children: [
                    const SizedBox(width: 2),
                    if (Navigator.canPop(context)) const BackArrow(colour: ink),
                    Expanded(
                      child: Semantics(
                        header: true,
                        namesRoute: true,
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 2),
                          style: barTitle.copyWith(color: ink),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Search',
                      onPressed: () => _open(context, Search(c: c)),
                      icon: const SpcIcon(Glyph.search, size: 22, color: ink),
                    ),
                    const SizedBox(width: 8),
                  ],
                ),
              ),
              Expanded(child: body),
            ],
          ),
        ),
      ),
    ),
  );
}

/// One thing on a shelf: its cover, its title and the line under it, and what a screen reader hears.
class _ShelfItem {
  const _ShelfItem({
    required this.cover,
    required this.title,
    required this.sub,
    required this.label,
    required this.onTap,
    this.playing = false,
    this.c,
  });
  final Widget Function(double side) cover;
  final String title, sub, label;
  final bool playing;
  final Collection? c;
  final VoidCallback onTap;
}

/// Shelves (Artists and Playlists): square covers [across] to a row, all one size; under each its title (the live
/// scope while it plays) and one line (an artist's album count, a playlist's song count). [top] goes above the
/// shelves (Playlists' New playlist and Most played). Pulled down, [onRefresh].
class _Shelves extends StatelessWidget {
  const _Shelves({required this.items, this.top = const [], this.onRefresh, this.across = 3, this.label});
  final List<_ShelfItem> items;

  /// What the A-to-Z slider says at item i ([JumpBar]).
  final String? Function(int i)? label;
  final List<Widget> top;
  final Future<void> Function()? onRefresh;
  // three to a row in Albums and Artists, two in Playlists
  final int across;

  static const pad = 20.0;
  double get gap => across == 3 ? 6.0 : 10.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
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
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (i, x) in row.indexed) ...[
                  if (i > 0) SizedBox(width: gap),
                  _ShelfCover(item: x, side: side),
                ],
              ],
            ),
          );
        },
      );
      return JumpBar(
        count: items.length,
        label: label,
        top: 8,
        bottom: pad + mq.bottom,
        builder: (ctl) =>
            onRefresh == null ? list(ctl) : PullToRefresh(onRefresh: onRefresh!, colour: ink, child: list(ctl)),
      );
    },
  );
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
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              x.cover(side),
              const SizedBox(height: 8),
              Row(
                children: [
                  Flexible(
                    child: Text(
                      x.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textScaler: scale,
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: ink, height: 1.25),
                    ),
                  ),
                  if (x.playing && x.c != null) ...[
                    const SizedBox(width: 4),
                    SizedBox.square(
                      dimension: 12,
                      child: FittedBox(
                        child: _NowMark(c: x.c!, colour: ink),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 2),
              Text(
                x.sub,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textScaler: scale,
                style: const TextStyle(fontSize: 12, color: ink2, height: 1.25),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Cards two to a row (an artist's albums, and Albums).
class _CardGrid extends StatelessWidget {
  const _CardGrid({required this.count, required this.card, this.onRefresh, this.sections, this.label});
  final int count;

  /// What the A-to-Z slider says at card i ([JumpBar]): its letter, its decade …
  final String? Function(int i)? label;
  final Widget Function(int i) card;
  final Future<void> Function()? onRefresh;

  /// Headings over runs of cards, in order: each heading and how many cards follow it (Albums by year: decades).
  final List<(String, int)>? sections;

  static const gap = 12.0, pad = 16.0, under = 81.0; // under the cover: the title, the line under it and the foot
  // (81: room for the foot on two lines on a narrow card)

  /// The cards' words: the wash's ink when on one, else the page's.
  static Color soft(BuildContext context) => _soft(context, _WashInk.of(context)) ?? ink2;

  /// How many cards to a row in [width]: two on a phone held upright, more where the screen is wider (sideways, a
  /// tablet), so a cover is never taller than the list it's in.
  static int across(double width) => math.max(2, ((width - 2 * pad + gap) / (200 + gap)).floor());

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final n = across(box.maxWidth);
      final side = (box.maxWidth - 2 * pad - (n - 1) * gap) / n;
      final mq = MediaQuery.paddingOf(context);
      final delegate = SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: n,
        crossAxisSpacing: gap,
        mainAxisSpacing: 18,
        mainAxisExtent:
            side +
            MediaQuery.textScalerOf(context).scale(under) +
            (_AlbumRow.large(context) ? MediaQuery.textScalerOf(context).scale(18) : 0),
      );
      Widget run(int from, int count, {double top = 4, double bottom = 0}) => SliverPadding(
        padding: EdgeInsets.fromLTRB(pad, top, pad, bottom),
        sliver: SliverGrid.builder(
          gridDelegate: delegate,
          itemCount: count,
          itemBuilder: (context, i) => _CardSide(side: side, child: card(from + i)),
        ),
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
      Widget grid(ScrollController ctl) => CustomScrollView(
        controller: ctl,
        physics: const _Unhurried(parent: AlwaysScrollableScrollPhysics()),
        slivers: [
          SliverToBoxAdapter(child: SizedBox(height: mq.top)),
          ...parts,
        ],
      );
      return JumpBar(
        count: count,
        label: label,
        colour: _inkIn(context),
        top: mq.top + 8,
        bottom: pad + mq.bottom,
        builder: (ctl) => onRefresh == null
            ? grid(ctl)
            : PullToRefresh(onRefresh: onRefresh!, colour: _inkIn(context), child: grid(ctl)),
      );
    },
  );
}

/// Album cards in rows, as Albums lays them out, inside a list of other things (Search's albums).
class _AlbumCardRows extends StatelessWidget {
  const _AlbumCardRows({required this.c, required this.albums});
  final Collection c;
  final List<Album> albums;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const gap = _CardGrid.gap, pad = _CardGrid.pad;
      final n = _CardGrid.across(box.maxWidth), side = (box.maxWidth - 2 * pad - (n - 1) * gap) / n;
      final streaming = hasDeck(c);
      return Padding(
        padding: const EdgeInsets.fromLTRB(pad, 4, pad, 8),
        child: _CardSide(
          side: side,
          child: Column(
            children: [
              for (var i = 0; i < albums.length; i += n)
                Padding(
                  padding: const EdgeInsets.only(bottom: 18),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var j = i; j < i + n; j++) ...[
                        if (j > i) const SizedBox(width: gap),
                        SizedBox(
                          width: side,
                          child: j >= albums.length
                              ? null
                              : Builder(
                                  builder: (context) {
                                    final a = c.latest(albums[j]);
                                    return _Card(
                                      cover: (side) => CoverArt(c: c, album: a, size: side, semantics: false),
                                      title: a.title,
                                      playing: c.nowAlbum?.dir == a.dir,
                                      c: c,
                                      sub: a.year.isEmpty ? a.artist : '${a.artist} · ${a.year}',
                                      foot: _Where(
                                        album: a,
                                        colour: _CardGrid.soft(context),
                                        streaming: streaming,
                                        away: c.outOfReach(a),
                                      ),
                                      actions: _albumSemantics(context, c, a),
                                      dim: c.outOfReach(a),
                                      onLongPress: () => _albumActions(context, c, a),
                                      onTap: () => _open(context, AlbumScreen(c: c, album: a)),
                                    );
                                  },
                                ),
                        ),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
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
/// a line under it and a foot, as desktop flacmn's album cards.
class _Card extends StatelessWidget {
  const _Card({
    required this.cover,
    required this.title,
    required this.sub,
    required this.onTap,
    this.foot,
    this.playing = false,
    this.c,
    this.actions,
    this.onLongPress,
    this.dim = false,
  });
  final Widget Function(double side) cover;
  final String title, sub;
  final Widget? foot;
  final bool playing;
  final Collection? c;
  final VoidCallback onTap;
  final VoidCallback? onLongPress; // an album: its sheet (Play Next, Add to Queue …), as a song's
  final Map<CustomSemanticsAction, VoidCallback>? actions;
  final bool dim; // streamed from a Deck out of reach: its cover faded

  @override
  Widget build(BuildContext context) {
    final side = _CardSide.of(context), on = _WashInk.of(context) ?? ink, soft = _CardGrid.soft(context);
    return InkWell(
      highlightColor: on.withValues(alpha: 0.08),
      onTap: onTap,
      onLongPress: onLongPress == null
          ? null
          : () {
              HapticFeedback.mediumImpact();
              onLongPress!();
            },
      child: Semantics(
        button: true,
        customSemanticsActions: actions,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            dim ? Opacity(opacity: 0.4, child: cover(side)) : cover(side),
            const SizedBox(height: 12), // desktop's card: 12 under the cover, 16 / 13 / 12, lines 3 apart
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // from about twice the text size the title takes two lines, as the rows' do
                // a word wider than the card is set smaller rather than broken in the middle ("Homog / enic" at 2x)
                Flexible(
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final base = TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: on, height: 1.2);
                      return Text(
                        title,
                        maxLines: _AlbumRow.large(context) ? 2 : 1,
                        overflow: TextOverflow.ellipsis,
                        style: base.copyWith(fontSize: 16 * _wordFit(context, title, base, box.maxWidth)),
                      );
                    },
                  ),
                ),
                if (playing && c != null) ...[
                  const SizedBox(width: 6),
                  SizedBox.square(
                    dimension: 16,
                    child: FittedBox(
                      child: _NowMark(c: c!, colour: on),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 3),
            Text(
              sub,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: soft),
            ),
            if (foot != null) ...[const SizedBox(height: 3), foot!],
          ],
        ),
      ),
    );
  }
}

/// Said once, at the top of Albums and an album, until it's closed or a swipe has been used.
class _SwipeHint extends StatelessWidget {
  const _SwipeHint({required this.c});
  final Collection c;

  @override
  // on the page's own wash in its ink, a hairline under it (a stone band across a coloured
  // album page would clash)
  Widget build(BuildContext context) {
    final on = _inkIn(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: on.withValues(alpha: 0.18))),
      ),
      child: Row(
        children: [
          SpcIcon(Glyph.swipe, size: 18, color: on),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Swipe right to add to the queue, left to play next.',
              style: TextStyle(fontSize: 12, color: _soft(context, _WashInk.of(context)) ?? ink2),
            ),
          ),
          IconButton(
            tooltip: 'Got it',
            icon: SpcIcon(Glyph.close, size: 18, color: on),
            onPressed: c.doneSwipeHint,
          ),
        ],
      ),
    );
  }
}
