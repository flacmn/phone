part of '../screens.dart';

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
    // on the wash Home is on: the album playing, or else the most played
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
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
              controller: _text,
              textInputAction: TextInputAction.search,
              style: TextStyle(fontSize: 17, color: on),
              cursorColor: on,
              cursorWidth: 2,
              decoration: InputDecoration(
                hintText: 'Artists, albums, songs',
                border: InputBorder.none,
                hintStyle: w == null ? null : TextStyle(color: detail),
                prefixIcon: SpcIcon(Glyph.search, color: detail),
                suffixIcon: _text.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        icon: SpcIcon(Glyph.close, color: detail),
                        onPressed: () {
                          _text.clear();
                          setState(() {});
                        },
                      ),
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
        return w == null
            ? AnnotatedRegion<SystemUiOverlayStyle>(value: _statusFor(ink), child: page)
            : CustomPaint(
                painter: Watercolor(w, w.toARGB32()),
                child: _WashInk(ink: on, wash: w, child: page),
              );
      },
    );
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
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        if (r.artists.isNotEmpty) const _Heading('Artists'),
        for (final (name, idx) in r.artists.take(20))
          _Row(
            title: name,
            strong: true,
            leading: CoverArt(c: c, album: lib.albums[idx.first], size: 36, semantics: false),
            press: _pressIn(lib.albums[idx.first]),
            trailing: SpcIcon(Glyph.chevron, color: ink3),
            onTap: () => _open(context, ArtistScreen(c: c, name: name, albums: [for (final ai in idx) lib.albums[ai]])),
          ),
        if (r.albums.isNotEmpty) const _Heading('Albums'),
        // Albums' cards on paper (the album-colour bands are retired everywhere else)
        if (r.albums.isNotEmpty) _AlbumCardRows(c: c, albums: [for (final ai in r.albums.take(50)) lib.albums[ai]]),
        if (r.songs.isNotEmpty) const _Heading('Songs'),
        for (final (ai, ti) in r.songs.take(50)) // type more to narrow
          // on Search's wash, in its ink, as everything else on the page (on paper a dark
          // wash's light ink couldn't be read)
          _queueSwipe(
            context,
            c,
            [lib.albums[ai].tracks[ti].path],
            background: Colors.transparent,
            _SongRow(
              c: c,
              path: lib.albums[ai].tracks[ti].path,
              mark: true, // a song found plays on through its album
              onTap: () => c.play([for (final t in lib.albums[ai].tracks) t.path], ti),
            ),
          ),
      ],
    );
  }
}

/// Your albums ranked by listening: the most played first, as covers two to a row. Tap one to open it.
class RankedAlbums extends StatelessWidget {
  const RankedAlbums({super.key, required this.c});
  final Collection c;

  // on Home's wash, as Playlists, following the album playing as Home does: an album played from here
  // changes it when you come back
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) => _Page(
      c: c,
      title: 'Most played',
      wash: _washColour(c),
      clear: true,
      body: _AlbumCards(c: c, ranked: c.shownByListening()),
    ),
  );
}

/// Recently played: the albums played, newest first, as cards, then the songs, newest first,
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
        c: c,
        title: 'Recently played',
        wash: _washColour(c),
        clear: true,
        body: albums.isEmpty
            ? const _Empty(text: 'Nothing played yet')
            : ListView(
                children: [
                  const _Heading('Albums'),
                  _AlbumCardRows(c: c, albums: [for (final x in albums.take(12)) x.album]),
                  const _Heading('Songs'),
                  for (final (i, x) in songs.indexed)
                    _queueSwipe(
                      context,
                      c,
                      [x.path],
                      background: Colors.transparent,
                      _SongRow(c: c, path: x.path, mark: true, onTap: () => c.play(paths, i)),
                    ),
                  SizedBox(height: 16 + MediaQuery.paddingOf(context).bottom),
                ],
              ),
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
    return LayoutBuilder(
      builder: (context, box) {
        const gap = 12.0, pad = 16.0;
        final n = _CardGrid.across(box.maxWidth); // as Albums: more across where it's wider
        final side = (box.maxWidth - 2 * pad - (n - 1) * gap) / n;
        return CustomScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            if (heading != null) SliverToBoxAdapter(child: _Heading(heading!)),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(pad, 8, pad, pad + MediaQuery.paddingOf(context).bottom),
              sliver: SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: n,
                  crossAxisSpacing: gap,
                  mainAxisSpacing: 16,
                  mainAxisExtent: side + MediaQuery.textScalerOf(context).scale(62),
                ),
                itemCount: ranked.length,
                itemBuilder: (context, i) {
                  final (:album, :plays) = ranked[i];
                  final a = c.latest(album), on = _WashInk.of(context);
                  return _Press(
                    // a press shows, as on every list
                    onTap: () => _open(context, AlbumScreen(c: c, album: a)),
                    onLongPress: () => _albumActions(context, c, a),
                    child: Semantics(
                      button: true,
                      customSemanticsActions: _albumSemantics(context, c, a),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CoverArt(c: c, album: a, size: side, semantics: false),
                          const SizedBox(height: 6),
                          Text(
                            '${i + 1}  ${a.title}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13, color: on ?? ink, fontWeight: FontWeight.w700),
                          ),
                          Text(
                            a.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: _soft(context, on) ?? ink2),
                          ),
                          Text(
                            plays == 1 ? '1 play' : '$plays plays',
                            style: TextStyles.label.copyWith(color: _soft(context, on)),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}
