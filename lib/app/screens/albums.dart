part of '../screens.dart';

class Albums extends StatelessWidget {
  const Albums({super.key, required this.c});
  final Collection c;

  /// A to Z, as desktop flacmn's Albums.
  static List<Album> ordered(Collection c) {
    final lib = c.shown;
    return [for (final i in lib.titleOrder()) lib.albums[i]];
  }

  /// The ways Albums can list them: the switch's words, by [Collection.albumViews].
  static const views = {
    'title': 'A–Z',
    'artist': 'Artist',
    'year': 'Year',
    'genre': 'Genre',
    'added': 'Added',
    'songs': 'Songs',
  };

  @override
  Widget build(BuildContext context) => _ShelfPage(
    c: c,
    title: 'Albums',
    body: ListenableBuilder(
      listenable: c, // a rescan (iCloud, a received album) can add albums or change their order
      builder: (context, _) {
        final lib = c.shown;
        if (lib.albums.isEmpty) {
          // the ways to add music, not a dead end; pull down still reads the folders again
          return PullToRefresh(
            onRefresh: c.refresh,
            colour: ink,
            child: ListView(children: [_FirstRun(c: c)]),
          );
        }
        final options = {
          ...views,
          // the custom tags made on the computer, each a way to list albums
          if (c.customTagsOn)
            for (final t in c.customTags) 'tag:${t.key}': t.name,
        };
        return Column(
          children: [
            _ViewSwitch(
              options: options,
              selected: c.albumsViewNow,
              onSelect: (v) => c.browse(view: v),
            ),
            Expanded(
              child: _SwipeViews(
                views: options.keys.toList(),
                selected: c.albumsViewNow,
                onSelect: (v) => c.browse(view: v),
                child: KeyedSubtree(key: ValueKey(c.albumsBy), child: _view(context, lib)),
              ),
            ),
          ],
        );
      },
    ),
  );

  Widget _view(BuildContext context, Library lib) {
    if (c.albumsViewNow.startsWith('tag:')) return _byTag(context, lib, c.albumsViewNow.substring(4));
    switch (c.albumsViewNow) {
      case 'songs':
        return _AllSongs(c: c);
      case 'genre':
        final genres = lib.genres();
        if (genres.isEmpty) return const _Empty(text: 'No genres in the tags');
        final bottom = 16 + MediaQuery.paddingOf(context).bottom;
        return JumpBar(
          count: genres.length,
          bottom: bottom,
          label: (i) => indexLetter(genres[i].$1),
          builder: (ctl) => PullToRefresh(
            onRefresh: c.refresh,
            colour: ink,
            child: ListView.builder(
              controller: ctl,
              physics: const _Unhurried(parent: AlwaysScrollableScrollPhysics()),
              padding: EdgeInsets.only(bottom: bottom),
              itemCount: genres.length,
              itemBuilder: (context, i) {
                final (name, idx) = genres[i];
                final n = idx.length == 1 ? '1 album' : '${idx.length} albums';
                return Semantics(
                  label: '$name, $n',
                  excludeSemantics: true,
                  button: true,
                  child: _Row(
                    title: name,
                    strong: true,
                    leading: CoverArt(c: c, album: lib.albums[idx.first], size: 36, semantics: false),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(n, style: TextStyles.label.copyWith(fontSize: 13, color: ink2)),
                        const SizedBox(width: 4),
                        const SpcIcon(Glyph.chevron, color: ink3),
                      ],
                    ),
                    onTap: () =>
                        _open(context, AlbumsOf(c: c, title: name, albums: [for (final ai in idx) lib.albums[ai]])),
                  ),
                );
              },
            ),
          ),
        );
      case 'year':
        final decades = lib.decades();
        final order = [
          for (final (_, idx) in decades)
            for (final i in idx) lib.albums[i],
        ];
        final decadeOf = [
          for (final (name, idx) in decades)
            for (final _ in idx) name,
        ];
        return _CardGrid(
          onRefresh: c.refresh,
          count: order.length,
          sections: [for (final (name, idx) in decades) (name, idx.length)],
          label: (i) => decadeOf[i],
          card: (i) => _albumCard(context, c, order[i]),
        );
      default:
        final idx = switch (c.albumsBy) {
          // the library's own order (artist, year, title), Various Artists last as in Artists
          'artist' => [for (final (_, idx) in lib.artists()) ...idx],
          'added' => lib.recentlyAdded(lib.albums.length),
          _ => lib.titleOrder(),
        };
        // the cards, two to a row with the details under each cover
        return _CardGrid(
          onRefresh: c.refresh,
          count: idx.length,
          label: (i) => switch (c.albumsBy) {
            'artist' => indexLetter(lib.albums[idx[i]].artist),
            'added' => _monthOf(lib.albums[idx[i]].added),
            _ => indexLetter(lib.albums[idx[i]].title),
          },
          card: (i) => _albumCard(context, c, lib.albums[idx[i]]),
        );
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
        (groups[v] ??= []).add(a); // a choice since taken out on the computer: still listed
      }
    }
    final rows = [
      for (final e in groups.entries)
        if (e.value.isNotEmpty) (e.key, e.value),
      if (unset.isNotEmpty) ('Not set', unset),
    ];
    if (rows.length <= 1 && unset.isNotEmpty) return _Empty(text: 'No albums with ${tag.name} yet');
    return PullToRefresh(
      onRefresh: c.refresh,
      colour: ink,
      child: ListView.builder(
        physics: const _Unhurried(parent: AlwaysScrollableScrollPhysics()),
        padding: EdgeInsets.only(bottom: 16 + MediaQuery.paddingOf(context).bottom),
        itemCount: rows.length,
        itemBuilder: (context, i) {
          final (name, albums) = rows[i];
          final n = albums.length == 1 ? '1 album' : '${albums.length} albums';
          return Semantics(
            label: '${tag.name} $name, $n',
            excludeSemantics: true,
            button: true,
            child: _Row(
              title: name,
              strong: name != 'Not set',
              leading: CoverArt(c: c, album: albums.first, size: 36, semantics: false),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(n, style: TextStyles.label.copyWith(fontSize: 13, color: ink2)),
                  const SizedBox(width: 4),
                  const SpcIcon(Glyph.chevron, color: ink3),
                ],
              ),
              onTap: () => _open(context, AlbumsOf(c: c, title: '${tag.name}: $name', albums: albums)),
            ),
          );
        },
      ),
    );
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
  title: a.title,
  playing: c.nowAlbum?.dir == a.dir,
  c: c,
  sub: a.year.isEmpty ? a.artist : '${a.artist} · ${a.year}',
  foot: _Where(album: a, colour: _CardGrid.soft(context), streaming: hasDeck(c), away: c.outOfReach(a)),
  actions: _albumSemantics(context, c, a),
  dim: c.outOfReach(a),
  // no swipe on cards: a press and hold gives the album's sheet, as a
  // song's, on every list an album is in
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
      final shown = [
        for (final a in albums)
          if (!c.outOfReach(c.latest(a))) c.latest(a),
      ];
      return _Page(
        c: c,
        title: title,
        clear: true,
        body: _CardGrid(
          count: shown.length,
          label: (i) => indexLetter(shown[i].title),
          card: (i) => _albumCard(context, c, shown[i]),
        ),
      );
    },
  );
}

/// Every song A to Z: built as it scrolls, its order worked out once per library.
/// A song tapped plays on through its album, as Search's do; swiped, it queues.
class _AllSongs extends StatelessWidget {
  const _AllSongs({required this.c});
  final Collection c;

  @override
  Widget build(BuildContext context) {
    final lib = c.shown, songs = lib.songOrder();
    if (songs.isEmpty) return const _Empty(text: 'No music yet', line: 'Pull down to look again.');
    final bottom = 16 + MediaQuery.paddingOf(context).bottom;
    return JumpBar(
      count: songs.length + 1,
      bottom: bottom,
      top: 8, // + Shuffle all, first
      label: (i) {
        final (ai, ti) = songs[i == 0 ? 0 : i - 1];
        return indexLetter(lib.albums[ai].tracks[ti].title);
      },
      builder: (ctl) => PullToRefresh(
        onRefresh: c.refresh,
        colour: ink,
        child: ListView.builder(
          controller: ctl,
          physics: const _Unhurried(parent: AlwaysScrollableScrollPhysics()),
          padding: EdgeInsets.only(bottom: bottom),
          itemCount: songs.length + 1,
          itemBuilder: (context, i) {
            if (i == 0) {
              // every song in a random order
              return _Row(
                title: 'Shuffle all',
                leading: const SpcIcon(Glyph.shuffle),
                strong: true,
                onTap: () {
                  c.playShuffled([for (final (ai, ti) in songs) lib.albums[ai].tracks[ti].path]);
                  openNowPlaying(Navigator.of(context), c);
                },
              );
            }
            final (ai, ti) = songs[i - 1];
            final a = lib.albums[ai];
            return _queueSwipe(
              context,
              c,
              [a.tracks[ti].path],
              background: Colors.transparent,
              _SongRow(
                c: c,
                path: a.tracks[ti].path,
                mark: true,
                onTap: () => c.play([for (final t in a.tracks) t.path], ti),
              ),
            );
          },
        ),
      ),
    );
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
    // a swipe to a word off the edge brings it in (the row follows the swipe)
    if (old.selected != widget.selected) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final at = _words[widget.selected]?.currentContext;
        if (at != null && at.mounted) {
          Scrollable.ensureVisible(
            at,
            alignment: 0.5,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
          );
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final options = widget.options, selected = widget.selected, onSelect = widget.onSelect;
    return SizedBox(
      height: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.6).scale(15) + 30,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        children: [
          for (final MapEntry(:key, :value) in options.entries)
            Semantics(
              key: _words.putIfAbsent(key, GlobalKey.new),
              button: true,
              selected: key == selected,
              child: _Press(
                onTap: () => onSelect(key),
                child: Container(
                  constraints: const BoxConstraints(minWidth: 44),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  alignment: Alignment.center,
                  child: Container(
                    padding: const EdgeInsets.only(bottom: 3),
                    decoration: key == selected
                        ? const BoxDecoration(
                            border: Border(bottom: BorderSide(color: ink, width: 2)),
                          )
                        : null,
                    child: Text(
                      value,
                      textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.6),
                      style: TextStyle(
                        fontSize: 15,
                        color: key == selected ? ink : ink2,
                        fontWeight: key == selected ? FontWeight.w700 : FontWeight.w400,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A list that a swipe left or right anywhere on it changes to the next or the previous of [views]: Albums' A–Z, Artist,
/// Year …, Artists' A–Z and Most albums. Not from the left edge, which goes back. The new view slides in from the side it came
/// from.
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
  int _dir = 1; // where the new view comes from: 1 the right, -1 the left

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
    child: ClipRect(
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        switchInCurve: Curves.easeOut,
        transitionBuilder: (child, a) => FadeTransition(
          opacity: a,
          child: SlideTransition(
            position: Tween(begin: Offset(0.12 * _dir, 0), end: Offset.zero).animate(a),
            child: child,
          ),
        ),
        child: KeyedSubtree(key: ValueKey(widget.selected), child: widget.child),
      ),
    ),
  );
}

/// A sideways drag that doesn't start at the screen's left edge, where iOS's swipe back is.
class _SidewaysAwayFromEdge extends HorizontalDragGestureRecognizer {
  @override
  bool isPointerAllowed(PointerEvent event) => event.position.dx > 28 && super.isPointerAllowed(event);
}
