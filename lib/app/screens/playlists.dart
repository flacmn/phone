part of '../screens.dart';

class Playlists extends StatelessWidget {
  const Playlists({super.key, required this.c});
  final Collection c;

  // on paper as Albums and Artists, its playlists on shelves
  @override
  Widget build(BuildContext context) => _ShelfPage(
    c: c,
    title: 'Playlists',
    body: ListenableBuilder(
      listenable: c,
      // New playlist and Most played as rows, then the playlists on shelves
      builder: (context, _) => _Shelves(
        across: 2,
        top: [
          _Row(
            leading: const SpcIcon(Glyph.add, color: ink),
            title: 'New playlist',
            onTap: () async {
              final name = await _askName(context, 'New playlist');
              if (name != null && context.mounted) _open(context, PlaylistScreen(c: c, pl: c.newPlaylist(name)));
            },
          ),
          // an M3U or M3U8 from Files: its songs found here, by path or by name
          _Row(
            leading: const SpcIcon(Glyph.download, color: ink),
            title: 'Import playlist',
            detail: 'M3U from Files',
            onTap: () async {
              final r = await c.importPlaylist();
              if (r == null || !context.mounted) return;
              if (r.pl case final pl?) _open(context, PlaylistScreen(c: c, pl: pl));
              _note(context, r.total == 0 ? 'No songs in that file' : '${r.found} of ${r.total} songs found');
            },
          ),
          _Row(
            leading: const SpcIcon(Glyph.ranked, color: ink2),
            title: 'Most played',
            detail: 'Ranked by plays',
            onTap: () => _open(context, RankedAlbums(c: c)),
          ),
          _Row(
            // from the plays history.json keeps
            leading: const SpcIcon(Glyph.clock, color: ink2),
            title: 'Recently played',
            detail: 'Newest first',
            onTap: () => _open(context, RecentlyPlayed(c: c)),
          ),
          const Divider(),
          if (c.playlists.isEmpty)
            const SizedBox(
              height: 120,
              child: _Empty(text: 'No playlists yet', line: 'Add from an album\'s …, or hold a song.'),
            ),
        ],
        items: [
          for (final pl in c.playlists)
            if (pl.tracks.length == 1 ? '1 song' : '${pl.tracks.length} songs' case final songs)
              _ShelfItem(
                cover: (side) => _PlaylistCover(c: c, pl: pl, side: side),
                title: pl.name,
                sub: songs,
                label: '${pl.name}, $songs',
                onTap: () => _open(context, PlaylistScreen(c: c, pl: pl)),
              ),
        ],
      ),
    ),
  );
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
      return SizedBox.square(
        dimension: side,
        child: ColoredBox(
          color: on.withValues(alpha: 0.1),
          child: Center(
            child: SpcIcon(isLikedList(pl) ? Glyph.heart : Glyph.upNext, size: 28, color: on.withValues(alpha: 0.6)),
          ),
        ),
      );
    }
    if (albums.length < 4) return CoverArt(c: c, album: albums.first, size: side, semantics: false);
    final half = side / 2;
    return SizedBox.square(
      dimension: side,
      child: Wrap(
        children: [for (final a in albums) CoverArt(c: c, album: a, size: half, semantics: false)],
      ),
    );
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
      // on Home's wash, as Playlists around it
      final w = _washColour(c), on = w == null ? null : inkOn(w);
      if (!c.playlists.contains(pl)) {
        return _Page(
          c: c,
          title: pl.name,
          wash: w,
          clear: true,
          body: const _Empty(text: 'Deleted on the computer'),
        );
      }
      final total = pl.tracks.fold(0.0, (s, x) => s + (c.entry(x)?.track.dur ?? 0));
      return _Page(
        c: c,
        title: pl.name,
        wash: w,
        clear: true,
        subtitle: '${pl.tracks.length == 1 ? '1 song' : '${pl.tracks.length} songs'} · ${fmtTime(total)}',
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 8, 8),
              child: Row(
                children: [
                  // outlined in the ink, as the album page's Play
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      backgroundColor: Colors.transparent,
                      foregroundColor: on ?? ink,
                      overlayColor: on ?? ink,
                      side: BorderSide(color: on ?? ink, width: 1.2),
                      shape: cornered,
                    ),
                    onPressed: pl.tracks.isEmpty
                        ? null
                        : () {
                            c.play(pl.tracks);
                            openNowPlaying(Navigator.of(context), c);
                          },
                    icon: const SpcIcon(Glyph.play),
                    label: const Text('Play'),
                  ),
                  if (pl.tracks.length > 1) ...[
                    // Shuffle beside Play
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        backgroundColor: Colors.transparent,
                        foregroundColor: on ?? ink,
                        overlayColor: on ?? ink,
                        side: BorderSide(color: on ?? ink, width: 1.2),
                        shape: cornered,
                      ),
                      onPressed: () {
                        c.playShuffled(pl.tracks);
                        openNowPlaying(Navigator.of(context), c);
                      },
                      icon: const SpcIcon(Glyph.shuffle),
                      label: const Text('Shuffle'),
                    ),
                  ],
                  const Spacer(),
                  IconButton(
                    // the playlist's actions, as an iOS action sheet
                    icon: SpcIcon(Glyph.more, color: on ?? ink),
                    tooltip: 'More for ${pl.name}',
                    onPressed: () async {
                      final v = (await _sheet<String>(
                        context,
                        title: pl.name,
                        detail: pl.tracks.length == 1 ? '1 song' : '${pl.tracks.length} songs',
                        art: SpcIcon(Glyph.upNext, color: ink2, size: 28),
                        acts: [
                          (icon: Glyph.addToQueue, label: 'Add to Queue', value: 'queue', colour: ink),
                          if (pl.tracks.isNotEmpty) // as M3U8, through the share sheet
                            (icon: Glyph.share, label: 'Export', value: 'export', colour: ink),
                          if (!isLikedList(pl)) ...[
                            // Liked songs is never renamed or deleted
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
                        final sure = await _confirm(
                          context,
                          'Delete ${pl.name}?',
                          'The songs stay in your library.',
                          'Delete',
                          destructive: true,
                        );
                        if (!sure || !context.mounted) return;
                        final at = c.deletePlaylist(pl);
                        _undo(context, 'Deleted ${pl.name}', () => c.restorePlaylist(pl, at));
                        Navigator.of(context).pop();
                      }
                    },
                  ),
                ],
              ),
            ),
            Divider(color: on?.withValues(alpha: 0.2)),
            Expanded(
              child: pl.tracks.isEmpty
                  ? _Empty(
                      text: 'No songs yet',
                      line: isLikedList(pl)
                          ? 'Tap ♡ in Now playing, or hold a song › Like'
                          : 'Add from an album\'s …, or hold a song',
                    )
                  : ReorderableListView.builder(
                      buildDefaultDragHandles: !isLikedList(pl), // Liked songs: newest liked first
                      itemCount: pl.tracks.length,
                      proxyDecorator: (child, i, _) => _lifted(c, pl.tracks[i], child, wash: w),
                      onReorderItem: (from, to) => c.movePlaylistTrack(pl, from, to),
                      itemBuilder: (context, i) => _queueSwipe(
                        context,
                        c,
                        [pl.tracks[i]],
                        key: ValueKey(('pl', i, pl.tracks[i])),
                        background: w == null ? scr : Colors.transparent,
                        onRemove: () {
                          final gone = c.removeFromPlaylist(pl, i);
                          _undo(
                            context,
                            isLikedList(pl) ? 'Unliked' : 'Removed from ${pl.name}',
                            () => c.insertIntoPlaylist(pl, i, gone),
                          );
                        },
                        _SongRow(c: c, path: pl.tracks[i], ink: on, mark: true, onTap: () => c.play(pl.tracks, i)),
                      ),
                    ),
            ),
          ],
        ),
      );
    },
  );
}
