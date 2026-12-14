part of '../screens.dart';

/// What's playing: the cover, the song's details and what it's playing at, the waveform, then the controls: the output
/// picker (AirPlay), previous, play/pause, next and the queue.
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
    // the whole page is a watercolour wash of the album's colour, as an album's page is, its words
    // and buttons in the wash's ink
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final w = c.nowAlbum == null ? null : scopeColour(c.nowAlbum!);
        final on = w == null ? ink : inkOn(w), detail = w == null ? ink2 : detailOn(w);
        final page = Scaffold(
          backgroundColor: w == null ? null : Colors.transparent,
          extendBodyBehindAppBar: w != null,
          appBar: AppBar(
            automaticallyImplyLeading: false,
            backgroundColor: w == null ? null : Colors.transparent,
            systemOverlayStyle: w == null ? null : _statusFor(on),
            leading: BackArrow(colour: on), // back, as every other page; one arrow
            actions: [
              if (c.nowPath != null) // Play Next, Add to Queue, Add to Playlist, the artist, for this song
                _MoreButton(c: c, paths: [c.nowPath!], what: c.nowTrack?.title ?? '', colour: on),
              const SizedBox(width: 4),
            ],
          ),
          body: ListenableBuilder(
            listenable: c,
            builder: (context, _) {
              final a = c.nowAlbum, t = c.nowTrack, e = c.engine;
              if (a == null) {
                return Center(
                  child: Text(
                    'Nothing playing',
                    style: TextStyle(fontSize: 14, color: _soft(context, _WashInk.of(context)) ?? ink3),
                  ),
                );
              }
              final rate = e.outputRate > 0 && e.fileRate > 0 && e.outputRate != e.fileRate
                  ? ' · out at ${_kHz(e.outputRate)}'
                  : '';
              final left = c.queue.length - e.index - 1;
              final sent = c.nowPath == null ? null : c.streamer?.sentAs(c.nowPath!);
              // what's playing: what flacmn deck sent (a smaller copy, at the Streaming quality), else the file's own
              // format, every number with its unit ("Playing at <file quality>"; no Lossy or
              // Lossless word, no source label)
              final fmt = withUnits(sent ?? (t == null || t.fmt.isEmpty ? a.fmt : t.fmt));
              // on flacmn deck: where it plays, the file as it is on the deck's drive
              final where = c.onDeck ? 'Playing on ${shownName(c.deckName ?? 'Deck')} at ' : 'Playing at ';
              final lossy = sent == null
                  ? (t == null || t.quality.isEmpty ? a.quality : t.quality) == 'lossy'
                  : sent.startsWith('AAC');
              // sideways (two columns, below) the title keeps to one line, so the controls fit under it unscrolled
              final screen = MediaQuery.sizeOf(context);
              final sideways = screen.width > screen.height && screen.width >= 560;
              final liked = c.nowPath != null && c.isLiked(c.nowPath!);
              final large = _AlbumRow.large(context);
              final details = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // the title, and the heart at its right (Liked songs): an outline, filled in the ink
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // whole from about twice the text size, upright ("A song with …" at 3.1x); the page
                      // scrolls there already
                      Expanded(
                        child: Text(
                          t?.title ?? '',
                          maxLines: sideways
                              ? 1
                              : large
                              ? null
                              : 2,
                          overflow: large && !sideways ? null : TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: on, letterSpacing: -0.3),
                        ),
                      ),
                      if (c.nowPath != null)
                        Transform.translate(
                          offset: const Offset(10, -6),
                          child: IconButton(
                            key: const ValueKey('like'),
                            iconSize: 26,
                            color: on,
                            tooltip: liked ? 'Unlike' : 'Like',
                            isSelected: liked,
                            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                            onPressed: () {
                              HapticFeedback.selectionClick();
                              c.toggleLiked(c.nowPath!);
                            },
                            icon: SpcIcon(liked ? Glyph.heartFilled : Glyph.heart),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  // the artist and the album on one line when both fit, "Artist · Album"; otherwise a line each so both run
                  // the full width before the "…". Each opens its screen. (The TapArea passes a touch
                  // just above or below the line on to it.)
                  TapArea(
                    semantics: false,
                    child: LayoutBuilder(
                      builder: (context, box) {
                        final style = TextStyle(fontSize: 17, color: detail);
                        final by = t?.by(a) ?? a.artist;
                        // each a link (a button to a screen reader) as large as a touch target, though drawn as one line
                        final artist = TapArea(
                          button: true,
                          child: InkWell(
                            onTap: () {
                              final found = c.artistOf(a);
                              if (found != null) {
                                _open(context, ArtistScreen(c: c, name: found.name, albums: found.albums));
                              }
                            },
                            child: Text(
                              by,
                              maxLines: large ? null : 1,
                              overflow: large ? null : TextOverflow.ellipsis,
                              style: style,
                            ),
                          ),
                        );
                        final album = TapArea(
                          button: true,
                          child: InkWell(
                            onTap: () => _open(context, AlbumScreen(c: c, album: a)),
                            child: Text(
                              a.title,
                              maxLines: large ? null : 1,
                              overflow: large ? null : TextOverflow.ellipsis,
                              style: style,
                            ),
                          ),
                        );
                        // measured in the font the Text widgets use (the theme's), not the platform's default
                        final one = TextPainter(
                          text: TextSpan(
                            text: '$by · ${a.title}',
                            style: DefaultTextStyle.of(context).style.merge(style),
                          ),
                          maxLines: 1,
                          textScaler: MediaQuery.textScalerOf(context),
                          textDirection: TextDirection.ltr,
                        )..layout(maxWidth: box.maxWidth);
                        final fits = !one.didExceedMaxLines;
                        one.dispose();
                        return fits
                            ? Row(
                                children: [
                                  artist,
                                  Text(' · ', style: style),
                                  Flexible(child: album),
                                ],
                              )
                            // 8 pt between the two lines, so each takes its own touch
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [artist, const SizedBox(height: 8), album],
                              );
                      },
                    ),
                  ),
                  const SizedBox(height: 8),
                  // this song's own format (a playlist can mix them), with the quality's dot (green, grey for lossy)
                  if (fmt.isNotEmpty)
                    Semantics(
                      label: '$where$fmt${c.onDeck ? '' : rate.replaceAll(' · ', ', ')}',
                      excludeSemantics: true,
                      child: Row(
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(color: lossy ? faint : green, shape: BoxShape.circle),
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              '$where$fmt${c.onDeck ? '' : rate}',
                              key: const ValueKey('playing-at'),
                              maxLines: large ? 3 : 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyles.label.copyWith(color: detail),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              );
              // the cover is the page's full width, or smaller where the screen is short; the details follow it, then the
              // waveform, centred between the quality row and the controls, then the controls. Spare
              // height goes under the controls, so everything sits fairly high
              final scale = MediaQuery.textScalerOf(context);
              // the gap above the waveform matches what shows between its tallest bar and the play button (the bars' 4 px
              // margin, the times and 8)
              final wave = 2 + scale.scale(12) * 1.4 + 8;
              // on a short screen (a large text size) the cover keeps [minFill] and the page scrolls
              final controls = Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  details,
                  SizedBox(height: wave.clamp(8.0, 60.0)),
                  // on the wash, played in its ink and the rest a faint ink
                  ListenableBuilder(
                    // the place moves four times a second: only the scrubber follows it
                    listenable: c.progress,
                    builder: (context, _) => Scrubber(
                      c: c,
                      path: c.nowPath!,
                      colour: w == null ? scopeColour(a) : on,
                      position: c.engine.position,
                      duration: c.engine.duration,
                      playing: c.engine.playing,
                      rest: w == null ? line : on.withValues(alpha: 0.25),
                      times: detail,
                      picked: on,
                    ),
                  ),
                  const SizedBox(height: 8),
                  // the output picker and the queue either side of the skip buttons; smaller only where they
                  // don't fit (a 320 pt phone)
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // where it plays: the speaker button (iOS always; elsewhere only with a deck to pick, else an empty
                        // place, so play stays in the middle)
                        defaultTargetPlatform == TargetPlatform.iOS || c.onDeck || c.deckRemote != null
                            ? _Speakers(c: c, colour: on)
                            : const SizedBox.square(dimension: 44),
                        const SizedBox(width: 12),
                        IconButton(
                          iconSize: 34,
                          color: on,
                          tooltip: 'Previous',
                          onPressed: c.previous,
                          constraints: const BoxConstraints(minWidth: 56, minHeight: 56),
                          icon: const SpcIcon(Glyph.previous),
                        ),
                        const SizedBox(width: 20),
                        Semantics(
                          button: true,
                          label: c.playing ? 'Pause' : 'Play',
                          // a charcoal circle, painted as a watercolour
                          // wash; no ripple or highlight on a press
                          // (on the album's wash, the wash's ink with the album's colour for its mark)
                          child: ClipOval(
                            child: CustomPaint(
                              painter: Watercolor(on, 5),
                              child: Material(
                                type: MaterialType.transparency,
                                child: InkWell(
                                  customBorder: const CircleBorder(),
                                  splashFactory: NoSplash.splashFactory,
                                  highlightColor: Colors.transparent,
                                  onTap: c.toggle,
                                  child: SizedBox.square(
                                    dimension: 72,
                                    child:
                                        c
                                            .waiting // fetching from flacmn deck
                                        ? Center(
                                            child: MnDots(width: 36, colour: w ?? scr, label: 'Fetching the song'),
                                          )
                                        : SpcIcon(c.playing ? Glyph.pause : Glyph.play, size: 38, color: w ?? scr),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 20),
                        IconButton(
                          iconSize: 34,
                          color: on,
                          disabledColor: w == null ? line : on.withValues(alpha: 0.3),
                          tooltip: 'Next',
                          constraints: const BoxConstraints(minWidth: 56, minHeight: 56),
                          onPressed: c.hasNext ? c.next : null,
                          icon: const SpcIcon(Glyph.next),
                        ),
                        const SizedBox(width: 12),
                        IconButton(
                          color: on,
                          iconSize: 26,
                          tooltip: left > 0 ? 'Queue, $left after this' : 'Queue',
                          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                          onPressed: () => _open(context, UpNext(c: c)),
                          icon: const SpcIcon(Glyph.upNext),
                        ),
                      ],
                    ),
                  ),
                  // on flacmn deck: its volume, and why it didn't do something (where it plays is the speaker button's)
                  if (c.onDeck) _OnDeck(c: c, on: on, detail: detail),
                ],
              );
              return SafeArea(
                child: LayoutBuilder(
                  builder: (context, page) {
                    // sideways: two columns, the cover on the left, the details, waveform and controls on the right, all on
                    // screen
                    if (page.maxWidth > page.maxHeight && page.maxWidth >= 560) {
                      final side = math.min(page.maxHeight - 24, page.maxWidth * 0.42);
                      return Row(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(24, 12, 0, 12),
                            child: Center(
                              child: CoverArt(c: c, album: a, size: side),
                            ),
                          ),
                          Expanded(
                            child: Center(
                              child: SingleChildScrollView(
                                padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
                                child: controls,
                              ),
                            ),
                          ),
                        ],
                      );
                    }
                    return FillOrScroll(
                      fillFirst: true,
                      minFill: 120,
                      fill: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: LayoutBuilder(
                          builder: (context, box) {
                            final side = math.min(box.maxWidth - 24, box.maxHeight);
                            // 12 pt in from each side; the spare height above and below it, two fifths
                            // above, so the cover comes down from the top bar and the gap to the title isn't all below it
                            // no shadow round it (it read as a bleed on the wash)
                            return Align(
                              alignment: const Alignment(0, -0.2),
                              child: CoverArt(c: c, album: a, size: side),
                            );
                          },
                        ),
                      ),
                      // 24 kept free under the controls, so they never sit at the bottom: on a short screen the cover gives
                      // way
                      fixed: Padding(padding: const EdgeInsets.fromLTRB(24, 16, 24, 24), child: controls),
                    );
                  },
                ),
              );
            },
          ),
        );
        return w == null
            ? AnnotatedRegion<SystemUiOverlayStyle>(value: _statusFor(ink), child: page)
            : CustomPaint(painter: Watercolor(w, c.nowAlbum!.title.hashCode ^ w.toARGB32()), child: page);
      },
    );
  }
}

/// Shuffle, repeat and the sleep timer, in a row under the song playing in the Queue.
/// Off they're the ink faint; on, the full ink with a dot under, so it shows by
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
      toggled: lit,
      button: true,
      label: label,
      excludeSemantics: true,
      child: InkResponse(
        key: key,
        onTap: () {
          HapticFeedback.selectionClick();
          tap();
        },
        radius: 22,
        highlightColor: Colors.transparent,
        splashFactory: NoSplash.splashFactory,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const SizedBox(height: 7),
                  SpcIcon(g, size: 22, color: lit ? on : on.withValues(alpha: 0.45)),
                  const SizedBox(height: 3),
                  Container(
                    width: 4,
                    height: 4,
                    decoration: BoxDecoration(color: lit ? on : Colors.transparent, shape: BoxShape.circle),
                  ),
                ],
              ),
              if (words != null) ...[
                const SizedBox(width: 6),
                Text(
                  words,
                  key: const ValueKey('sleep-left'),
                  style: TextStyles.label.copyWith(color: on),
                ),
                const SizedBox(width: 4),
              ],
            ],
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
      child: Wrap(
        spacing: 20,
        children: [
          mode(
            Glyph.shuffle,
            c.shuffle,
            c.shuffle ? 'Shuffle, on' : 'Shuffle, off',
            c.toggleShuffle,
            const ValueKey('shuffle'),
          ),
          if (!c.onDeck) // flacmn deck has no repeat: its queue ends where it ends
            mode(
              r == Repeat.one ? Glyph.repeatOne : Glyph.repeat,
              r != Repeat.off,
              switch (r) {
                Repeat.off => 'Repeat, off',
                Repeat.all => 'Repeat, all',
                Repeat.one => 'Repeat, song',
              },
              c.cycleRepeat,
              const ValueKey('repeat'),
            ),
          mode(
            Glyph.sleep,
            sleep != null,
            sleep == null ? 'Sleep timer, off' : 'Sleep timer, $sleep',
            () => unawaited(_sleepSheet(context, c)),
            const ValueKey('sleep'),
            words: sleep,
          ),
        ],
      ),
    );
  }
}

/// The sleep timer's choices, from the Queue's moon: a time, then a fade
/// of 5 s and a pause; or the end of the song or the album playing; or off.
Future<void> _sleepSheet(BuildContext context, Collection c) async {
  final a = c.nowAlbum, wash = a == null ? null : scopeColour(c.latest(a)), on = wash == null ? ink : inkOn(wash);
  final r = await _sheet<({SleepAt? at, int minutes})>(
    context,
    title: 'Sleep timer',
    detail: c.sleepWords ?? 'Fades out, then pauses',
    art: SpcIcon(Glyph.sleep, size: 28, color: on),
    wash: wash,
    acts: [
      for (final m in const [15, 30, 45, 60])
        (icon: Glyph.clock, label: '$m min', value: (at: SleepAt.time, minutes: m), colour: on),
      if (!c.onDeck) ...[
        // the Deck doesn't say when a song ends in time: only a time there
        (icon: Glyph.sleep, label: 'End of song', value: (at: SleepAt.song, minutes: 0), colour: on),
        (icon: Glyph.sleep, label: 'End of album', value: (at: SleepAt.album, minutes: 0), colour: on),
      ],
      if (c.sleepTimer != null) (icon: Glyph.close, label: 'Off', value: (at: null, minutes: 0), colour: on),
    ],
  );
  if (r != null) await c.setSleep(r.value.at, minutes: r.value.minutes);
}

/// Where the music plays, the speaker button left of Previous. With a flacmn deck on this Wi-Fi it lists this phone,
/// the deck (its own music) and iOS's speakers; without one it opens iOS's list of speakers straight away (AirPlay,
/// Bluetooth, headphones).
class _Speakers extends StatelessWidget {
  const _Speakers({required this.c, required this.colour});
  final Collection c;
  final Color colour;

  @override
  Widget build(BuildContext context) {
    final apple = defaultTargetPlatform == TargetPlatform.iOS;
    final deck = c.onDeck || c.deckRemote != null;
    return IconButton(
      color: colour,
      iconSize: 26,
      tooltip: c.onDeck ? 'Speakers, ${_deckName(c)}' : 'Speakers',
      constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      icon: const SpcIcon(Glyph.speaker),
      onPressed: () async {
        unawaited(c.receiver.probe()); // the deck offered only while it answers: tried again for next time
        if (!deck) {
          await c.audio.showOutputs();
          return;
        }
        final name = _deckName(c);
        final r = await _sheet<int>(
          context,
          title: 'Play on',
          acts: [
            (icon: c.onDeck ? Glyph.speaker : Glyph.check, label: 'This ${_device(context)}', value: 0, colour: ink),
            (icon: c.onDeck ? Glyph.check : Glyph.network, label: '$name · its library', value: 1, colour: ink),
            if (apple) (icon: Glyph.speaker, label: 'AirPlay and Bluetooth speakers', value: 2, colour: ink),
          ],
        );
        if (r == null) return;
        switch (r.value) {
          case 0:
            if (c.onDeck) await c.playHere();
          case 1:
            if (!c.onDeck) await c.playOnDeck();
          case _:
            if (c.onDeck) await c.playHere(); // a speaker of the phone's: the music comes back here first
            await c.audio.showOutputs();
        }
      },
    );
  }
}

String _deckName(Collection c) =>
    shownName(c.deckName ?? c.streamer?.players.where((k) => k.id == c.deckRemote?.player).firstOrNull?.name ?? 'Deck');

/// How much to scale [style] so the longest word of [text] fits in [width] at the current text size (1 when it fits):
/// a long word is set smaller rather than broken inside.
double _wordFit(BuildContext context, String text, TextStyle style, double width) {
  if (!width.isFinite || width <= 0) return 1;
  final scaler = MediaQuery.textScalerOf(context);
  var widest = 0.0;
  for (final w in text.split(RegExp(r'\s+'))) {
    if (w.isEmpty) continue;
    final tp = TextPainter(
      text: TextSpan(text: w, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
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
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 4),
        if (c.onDeck && c.deckVolume != null)
          Row(
            children: [
              Text(
                'VOLUME',
                style: const TextStyle(
                  fontFamily: mono,
                  fontWeight: FontWeight.w500,
                  fontSize: 11.5,
                  letterSpacing: 0.92,
                  fontFeatures: TextStyles.figures,
                ).copyWith(color: detail),
              ),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    activeTrackColor: on,
                    inactiveTrackColor: on.withValues(alpha: 0.25),
                    thumbColor: on,
                    overlayColor: on.withValues(alpha: 0.12),
                    trackHeight: 3,
                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                  ),
                  child: Slider(
                    value: c.deckVolume!.toDouble(),
                    max: 100,
                    divisions: 100,
                    semanticFormatterCallback: (x) => 'Volume ${x.round()}',
                    onChanged: (x) => c.setDeckVolume(x.round()),
                  ),
                ),
              ),
              SizedBox(
                width: 28,
                child: Text(
                  '${c.deckVolume}',
                  textAlign: TextAlign.right,
                  style: TextStyles.label.copyWith(color: detail, fontFeatures: TextStyles.figures),
                ),
              ),
            ],
          ),
        if (c.onDeck && c.deckError != null)
          Semantics(
            liveRegion: true,
            child: Text(
              c.deckError!,
              textAlign: TextAlign.center,
              maxLines: 2,
              style: TextStyle(fontSize: 13, color: detail),
            ),
          ),
      ],
    );
  }
}
