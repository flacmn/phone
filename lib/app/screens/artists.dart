part of '../screens.dart';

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
          (name: name, albums: albums, cover: minBy(albums, (a) => ranked[a.dir] ?? ranked.length + albums.indexOf(a))),
    ];
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) {
      // A to Z, as desktop flacmn's Artists
      final rows = [for (final r in _rows()) (r: r)];
      return _ShelfPage(
        c: c,
        title: 'Artists',
        body: rows.isEmpty
            ? const _Empty(text: 'No music yet', line: 'Pull down to look again.')
            : Column(
                children: [
                  // A to Z, or the most albums first; kept
                  _ViewSwitch(
                    options: const {'name': 'A–Z', 'albums': 'Most albums'},
                    selected: c.artistsBy,
                    onSelect: (v) => c.browse(sort: v),
                  ),
                  Expanded(
                    child: _SwipeViews(
                      views: const ['name', 'albums'],
                      selected: c.artistsBy,
                      onSelect: (v) => c.browse(sort: v),
                      child: _Shelves(
                        onRefresh: c.refresh,
                        label: (i) =>
                            c.artistsBy == 'albums' ? '${rows[i].r.albums.length}' : indexLetter(rows[i].r.name),
                        items: [
                          for (final (:r) in rows)
                            _ShelfItem(
                              cover: (side) => FutureBuilder<Uint8List?>(
                                future: c.artistImage(r.name, r.albums),
                                builder: (context, snap) => snap.data != null
                                    ? ExcludeSemantics(
                                        child: Image.memory(
                                          snap.data!,
                                          width: side,
                                          height: side,
                                          fit: BoxFit.cover,
                                          cacheWidth: 384,
                                          gaplessPlayback: true,
                                          errorBuilder: (_, _, _) => CoverArt(c: c, album: r.cover, size: side),
                                        ),
                                      )
                                    : CoverArt(c: c, album: r.cover, size: side, semantics: false),
                              ),
                              title: r.name,
                              c: c,
                              playing: r.albums.any((a) => a.dir == c.nowAlbum?.dir),
                              sub: r.albums.length == 1 ? '1 album' : '${r.albums.length} albums',
                              label: '${r.name}, ${r.albums.length == 1 ? '1 album' : '${r.albums.length} albums'}',
                              onTap: () => _open(context, ArtistScreen(c: c, name: r.name, albums: r.albums)),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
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
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) {
      // their albums as the library has them now: a rescan may have brought one (received) or taken one off
      final albums = [
        for (final a in this.albums.map((a) => c.artistOf(c.latest(a))?.albums).nonNulls.firstOrNull ?? this.albums)
          if (!c.outOfReach(c.latest(a))) a, // a Deck out of reach: its albums gone, as in Albums
      ];
      return _Page(
        // on paper: no album colour but on the album's own page
        c: c,
        title: name,
        clear: true,
        // their albums as cards, as Albums
        body: _CardGrid(
          count: albums.length,
          label: (i) => c.latest(albums[i]).year.isEmpty ? null : c.latest(albums[i]).year,
          card: (i) {
            final a = c.latest(albums[i]);
            // as Albums' cards: no swipe, a press and hold for the album's sheet
            return _Card(
              cover: (side) => CoverArt(c: c, album: a, size: side, semantics: false),
              title: a.title,
              sub: a.year,
              c: c,
              playing: c.nowAlbum?.dir == a.dir,
              foot: _Where(album: a, colour: _CardGrid.soft(context), streaming: hasDeck(c), away: c.outOfReach(a)),
              actions: _albumSemantics(context, c, a),
              dim: c.outOfReach(a),
              onLongPress: () => _albumActions(context, c, a),
              onTap: () => _open(context, AlbumScreen(c: c, album: a)),
            );
          },
        ),
      );
    },
  );
}
