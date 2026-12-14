part of '../screens.dart';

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
        // the whole album on a watercolour wash of its own colour, words in its ink
        final wash = scopeColour(a), on = inkOn(wash), detail = detailOn(wash);
        return _Page(
          // the back arrow off-white, not the wash's ink; darkened only where
          // off-white can't be seen, an album with no cover (paper on paper, 1.00:1) or a light one, to 3:1 (`backOn`)
          c: c,
          title: '',
          wash: wash,
          back: backOn(wash),
          // clear of the see-through bar over the wash (the status bar and the bar are in the page's top padding)
          body: Builder(
            builder: (context) => ListView(
              padding: EdgeInsets.only(
                top: MediaQuery.paddingOf(context).top,
                bottom: 16 + MediaQuery.paddingOf(context).bottom,
              ),
              children: [
                if (c.swipeHint) _SwipeHint(c: c),
                // the desktop's album page on the phone: the cover larger, the title and artist on the
                // left, the details under them, then Play
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
                  child: LayoutBuilder(
                    builder: (context, box) {
                      // the words centred under the cover
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // at about twice the text size and up the cover gives way, so the title and a song still show on the
                          // first screen
                          Center(
                            child: CoverArt(
                              c: c,
                              album: a,
                              size: math.min(
                                math.min(box.maxWidth, 520),
                                _AlbumRow.large(context)
                                    ? MediaQuery.sizeOf(context).height * 0.32
                                    : MediaQuery.sizeOf(context).height < 600
                                    ? MediaQuery.sizeOf(context).height * 0.3
                                    : double.infinity,
                              ),
                            ),
                          ),
                          const SizedBox(height: 18),
                          // the title and the artist, then the year, songs, length, size and format with the
                          // quality as a labelled row of facts
                          Column(
                            children: [
                              // whole at about twice the text size and up, where two lines cut it
                              Text(
                                a.title,
                                textAlign: TextAlign.center,
                                maxLines: _AlbumRow.large(context) ? null : 2,
                                overflow: _AlbumRow.large(context) ? null : TextOverflow.ellipsis,
                                style: TextStyles.title.copyWith(color: on),
                              ),
                              const SizedBox(height: 2),
                              TapArea(
                                button: true,
                                child: InkWell(
                                  // as large as a touch target, drawn as one line
                                  onTap: () {
                                    final found = c.artistOf(a);
                                    if (found != null) {
                                      _open(context, ArtistScreen(c: c, name: found.name, albums: found.albums));
                                    }
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 2),
                                    child: Text(
                                      a.artist,
                                      textAlign: TextAlign.center, // a link: underlined, on the wash
                                      style: TextStyle(
                                        fontSize: 17,
                                        color: on,
                                        decoration: TextDecoration.underline,
                                        decorationColor: detail,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              // a labelled row of facts, wrapping on a narrow width; touches pass through to the
                              // artist link above it
                              IgnorePointer(
                                child: () {
                                  final shown = shownQuality(a.quality, albumLabels.of(a.dir));
                                  final facts = [
                                    if (a.year.isNotEmpty) ('Year', a.year),
                                    ('Songs', '${a.tracks.length}'),
                                    ('Length', minutes > 0 ? '$minutes${nb}min' : fmtTime(a.total)),
                                    if (a.size > 0) ('Size', _bytes(a.size)),
                                    ('Format', withUnits(a.fmt)),
                                  ];
                                  // how it was made and where it is: one grey line, as before
                                  final rest = [
                                    shown.word,
                                    if (shown.source.isNotEmpty) shown.source,
                                    if (sentSmaller(a.dir)) 'sent smaller',
                                    if (shown.note.isNotEmpty) shown.note,
                                    // where it is, here and not on its card: on the phone, once a deck streams
                                    // (a streamed album says so in the row under this, with Download)
                                    if (a.player.isEmpty && hasDeck(c)) 'Downloaded',
                                  ];
                                  return Column(
                                    children: [
                                      Wrap(
                                        alignment: WrapAlignment.center,
                                        spacing: 16,
                                        runSpacing: 6,
                                        children: [for (final (label, value) in facts) _Fact(label, value, detail, on)],
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.only(top: 8),
                                        child: Text(
                                          rest.join(' ·$nb'),
                                          textAlign: TextAlign.center,
                                          style: TextStyle(fontSize: 12, color: detail),
                                        ),
                                      ),
                                    ],
                                  );
                                }(),
                              ),
                            ],
                          ),
                          if (a.player.isNotEmpty) _OnPlayer(c: c, album: a),
                          const SizedBox(height: 16),
                          // Play, and beside it a … for Play Next and Add to Queue (in the album, not on its card)
                          Row(
                            children: [
                              Expanded(
                                child: SizedBox(
                                  height: 50,
                                  // outlined in the wash's ink, as More beside it and desktop's album page; 2 px corners, desktop's
                                  // and the brand's
                                  child: OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      backgroundColor: Colors.transparent,
                                      foregroundColor: on,
                                      overlayColor: on,
                                      side: BorderSide(color: on, width: 1.2),
                                      shape: cornered,
                                      textStyle: const TextStyle(
                                        fontSize: 17,
                                        fontWeight: FontWeight.w700,
                                        fontFamily: font,
                                      ),
                                    ),
                                    onPressed: () {
                                      c.play(paths);
                                      openNowPlaying(Navigator.of(context), c);
                                    },
                                    icon: const SpcIcon(Glyph.play),
                                    label: const Text('Play'),
                                  ),
                                ),
                              ),
                              // Shuffle beside Play,
                              // outlined as Play and More
                              if (paths.length > 1) ...[
                                const SizedBox(width: 8),
                                SizedBox.square(
                                  dimension: 50,
                                  child: OutlinedButton(
                                    style: OutlinedButton.styleFrom(
                                      backgroundColor: Colors.transparent,
                                      foregroundColor: on,
                                      overlayColor: on,
                                      side: BorderSide(color: on, width: 1.2),
                                      shape: cornered,
                                      padding: EdgeInsets.zero,
                                    ),
                                    onPressed: () {
                                      c.playShuffled(paths);
                                      openNowPlaying(Navigator.of(context), c);
                                    },
                                    child: SpcIcon(Glyph.shuffle, color: on, semanticLabel: 'Shuffle ${a.title}'),
                                  ),
                                ),
                              ],
                              const SizedBox(width: 8),
                              SizedBox.square(
                                dimension: 50,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    border: Border.all(color: on, width: 1.2), // desktop's outlined More
                                    borderRadius: const BorderRadius.all(Radius.circular(corner)),
                                  ),
                                  child: _MoreButton(c: c, paths: paths, what: a.title, album: a, colour: on),
                                ),
                              ),
                            ],
                          ),
                        ],
                      );
                    },
                  ),
                ),
                // the songs straight on the wash, a hairline between them (no lighter steps)
                for (var t = 0; t < a.tracks.length; t++) ...[
                  // a heading over each disc of an album on more than one, as desktop's
                  if (a.tracks.map((x) => x.disc).toSet().length > 1 &&
                      (t == 0 || a.tracks[t].disc != a.tracks[t - 1].disc))
                    _Heading('Disc ${a.tracks[t].disc}', ink: on),
                  _queueSwipe(
                    context,
                    c,
                    [a.tracks[t].path],
                    _TrackRow(c: c, album: a, index: t, onTap: () => c.play(paths, t)),
                    background: Colors.transparent,
                  ),
                ],
                // Connections on the album's wash too, in its ink
                if (showConnections) _Connections(c: c, album: a),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Connections is hidden for now (work in progress, hidden on desktop too). Set this to true to
/// bring the section back at the foot of an album; everything behind it still runs.
const showConnections = false;

/// flacmn deck stays out of sight until one is paired ("Add a device" in Settings › Devices is where people find it).
/// Home's deck row and Play on already need a paired deck on this Wi-Fi.
bool hasDeck(Collection c) => c.streamer?.paired.isNotEmpty ?? false; // paired now, not only remembered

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
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: on.withValues(alpha: 0.14))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 6),
            child: Semantics(
              header: true,
              label: 'Connections',
              excludeSemantics: true,
              child: Text('Connections', style: TextStyles.caption.copyWith(color: _detailIn(context))),
            ),
          ),
          for (final n in near) _ConnectionRow(c: c, n: n),
        ],
      ),
    );
  }
}

class _ConnectionRow extends StatelessWidget {
  const _ConnectionRow({required this.c, required this.n});
  final Collection c;
  final Connection n;

  @override
  Widget build(BuildContext context) {
    final mine = n.own
        ? c.library.albums
              .where((a) => plainName(a.artist) == plainName(n.artist) && plainName(a.title) == plainName(n.title))
              .firstOrNull
        : null;
    final via = n.via
        .take(2)
        .map((v) => v.role == 'artist' ? v.name : '${v.name} (${roleNames[v.role]?.toLowerCase()})');
    final on = _inkIn(context);
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 9),
      child: Opacity(
        opacity: mine != null ? 1 : 0.6,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              n.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyles.row.copyWith(color: on),
            ),
            const SizedBox(height: 2),
            Text(
              [n.artist, if (via.isNotEmpty) 'via ${via.join(', ')}'].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyles.detail.copyWith(color: _detailIn(context)),
            ),
          ],
        ),
      ),
    );
    return mine == null
        ? row
        : InkWell(
            onTap: () => _open(context, AlbumScreen(c: c, album: mine)),
            highlightColor: on.withValues(alpha: 0.12),
            child: row,
          );
  }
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
      final on = _WashInk.of(context) ?? ink; // in the album wash's ink, as everything on it
      // Download is drawn 34 high; the TapAreas make its touch 44 or 48 (a box only takes touches inside itself, hence
      // one round the whole and one round the row it's in)
      return TapArea(
        semantics: false,
        min: 60,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 6),
            TapArea(
              semantics: false,
              child: Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  // "flacmn stream", the wordmark then the word, beside Download; the word's foot on the
                  // wordmark's and the pair centred on Download
                  Semantics(
                    label: 'Streams from ${shownName(album.player)}',
                    child: ExcludeSemantics(child: StreamMark(colour: on, height: 13)),
                  ),
                  if (here)
                    MnDots(width: 28, progress: r.downloaded, colour: on, label: 'Downloading')
                  else
                    TapArea(
                      child: OutlinedButton(
                        // an outline pill, in the ink
                        onPressed: r.downloading == null ? () => r.download(album) : null,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: on,
                          shape: cornered,
                          side: BorderSide(color: on, width: 1.2),
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          minimumSize: const Size(44, 34),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, fontFamily: font),
                        ),
                        child: Text('Download · ${_bytes(album.size)}'),
                      ),
                    ),
                  // the last try found no way to it: said before Play is tapped
                  if (!here && c.outOfReach(album) && r.downloadFailed?.dir != album.dir)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        '${shownName(album.player)}: out of reach',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 13, color: on),
                      ),
                    ),
                  if (!here && r.downloadFailed?.dir == album.dir) // said here: Receive's line isn't on this page
                    Container(
                      width: double.infinity, // a line of its own under Download
                      padding: const EdgeInsets.only(top: 6),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          r.downloadFailed!.message,
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 13, color: on),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// One of an album's songs, on the album's wash: the title (bold while it plays, with a small live scope beside its
/// length) and the length, in the wash's ink; no number. A long press gives its actions (Play Next, Add to Queue, Add to Playlist, the artist); a swipe right queues
/// it, left plays it next.
class _TrackRow extends StatelessWidget {
  const _TrackRow({required this.c, required this.album, required this.index, required this.onTap});
  final Collection c;
  final Album album;
  final int index;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // c.isNow: also the song playing from flacmn deck once its album is downloaded
    final t = album.tracks[index], playing = c.isNow(t.path);
    final wash = scopeColour(album), on = inkOn(wash), detail = detailOn(wash);
    return Semantics(
      customSemanticsActions: {
        CustomSemanticsAction(label: 'More for ${t.title}'): () =>
            _songActions(context, c, [t.path], t.title, album: album, track: t),
      },
      child: InkWell(
        onTap: onTap,
        // a press darkens the album's wash a little, as an album's row does, never the stone grey
        highlightColor: on.withValues(alpha: 0.14),
        onLongPress: () {
          HapticFeedback.mediumImpact();
          _songActions(context, c, [t.path], t.title, album: album, track: t);
        },
        child: Semantics(
          button: true,
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(horizontal: 24),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: on.withValues(alpha: 0.14))),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          t.title,
                          style: TextStyle(
                            fontSize: 17,
                            letterSpacing: -0.3,
                            color: on,
                            fontWeight: playing ? FontWeight.w700 : FontWeight.w400,
                          ),
                        ), // the song playing in bold
                        if (t.artist.isNotEmpty) // a compilation's or a guest's song: who it's by
                          Text(t.artist, style: TextStyle(fontSize: 13, color: detail)),
                      ],
                    ),
                  ),
                ),
                if (playing) ...[
                  // the song playing: a small live XY scope in the album's colour; paused, a solid dot
                  // in the same colour, beside the time
                  _NowMark(c: c, colour: on),
                  const SizedBox(width: 10),
                ],
                if (c.isLiked(t.path)) ...[
                  // liked: a small filled heart in the ink
                  SpcIcon(Glyph.heartFilled, size: 14, color: detail, semanticLabel: 'Liked'),
                  const SizedBox(width: 10),
                ],
                Text(fmtTime(t.dur), style: TextStyles.label.copyWith(fontSize: 13, color: detail)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One album fact: a small grey label over its value, in tabular figures.
class _Fact extends StatelessWidget {
  const _Fact(this.label, this.value, this.detail, this.on);
  final String label, value;
  final Color detail, on;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '$label, $value',
    excludeSemantics: true,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: TextStyle(fontSize: 12, color: detail)),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(fontSize: 14, color: on, fontFeatures: TextStyles.figures),
        ),
      ],
    ),
  );
}
