part of '../screens.dart';

/// Home: off-white paper with charcoal words, whatever is playing. The
/// full flacmn logo small at the top left and Settings at the top right; Albums, Artists, Playlists and Search in big
/// bold words with hairlines between them, centred between the top and the shelf; under them a shelf of the most
/// played albums (Recently added before anything has played), square covers of varying sizes standing on a charcoal
/// line, running off the right edge. Now playing is its own screen, reached from the playing bar.
class Home extends StatelessWidget {
  const Home({super.key, required this.c});
  final Collection c;

  @override
  Widget build(BuildContext context) => _DeckAlert(
    c: c,
    child: ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final size = MediaQuery.sizeOf(context), w = size.width;
        final k = math.min(w / 390, size.height / 844).clamp(0.7, 1.3); // 390 x 844 pt: an iPhone 15
        final most = c.shownByListening();
        final noMusic = c.library.albums.isEmpty && c.scanning == null;
        final page = Scaffold(
          backgroundColor: scr,
          body: SafeArea(
            bottom: false, // the playing bar runs down to the screen's edge
            child: Column(
              children: [
                // with music, flacmn is Home's first big word; with none, the
                // words aren't shown, so the small logo and Settings stay up here
                if (noMusic)
                  SizedBox(
                    height: 48,
                    child: Row(
                      children: [
                        const SizedBox(width: 20),
                        createCompatVectorGraphic(
                          loader: const AssetBytesLoader('assets/flacmn-charcoal.svg'),
                          width: 64,
                          semanticsLabel: 'flacmn',
                        ),
                        const Spacer(),
                        IconButton(
                          tooltip: 'Settings',
                          onPressed: () => _open(context, SettingsScreen(c: c)),
                          icon: const SpcIcon(Glyph.settings, size: 22, color: ink),
                        ),
                        const SizedBox(width: 8),
                      ],
                    ),
                  ),
                if (c.status != null)
                  // one line; the folders the phone can't play say why when tapped
                  GestureDetector(
                    onTap: c.status == c.unplayableNote
                        ? () => _tell(context, 'Can\'t play here', c.unplayableWhy)
                        : null,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
                      child: Text(
                        c.status!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: ink3),
                      ),
                    ),
                  ),
                if (noMusic)
                  // with no music yet, only Settings (top right) and the ways in
                  Expanded(child: _FirstRun(c: c))
                else ...[
                  Expanded(
                    child: _HomeWords(c: c, scale: k),
                  ),
                  // sideways (under 500 pt tall) the shelf gives its room to the four words: with it only two showed;
                  // the same covers are in Albums and Playlists › Most played
                  if (size.height >= 500) ...[
                    _HomeShelf(c: c, most: [for (final m in most) m.album], scale: k),
                  ],
                ],
                if ((c.error ?? c.receiver.error) != null)
                  // a row in the playing bar's own style, with Skip when there's a next song; a tap or a song that
                  // plays clears it. A copy from a computer that stopped says so here too
                  InkWell(
                    onTap: c.dismissError,
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(24, 6, 12, 6),
                      decoration: const BoxDecoration(
                        border: Border(top: BorderSide(color: line)),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              (c.error ?? c.receiver.error)!,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 14, color: ink),
                            ),
                          ),
                          if (c.nowAlbum != null && c.hasNext)
                            TextButton(
                              onPressed: () {
                                c.dismissError();
                                c.next();
                              },
                              child: const Text(
                                'Skip',
                                style: TextStyle(fontSize: 15, color: ink, fontWeight: FontWeight.w700),
                              ),
                            ),
                          IconButton(
                            onPressed: c.dismissError,
                            tooltip: 'Dismiss',
                            icon: const SpcIcon(Glyph.close, size: 18, color: ink3),
                          ),
                        ],
                      ),
                    ),
                  ),
                NowBar(c: c),
                if (c.nowAlbum == null) // no bar: keep clear of the screen's edge
                  SizedBox(height: MediaQuery.paddingOf(context).bottom),
              ],
            ),
          ),
        );
        return AnnotatedRegion<SystemUiOverlayStyle>(value: _statusFor(ink), child: page);
      },
    ),
  );
}

/// One of Home's words.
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
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final words = <(String, Widget Function())>[
        ('Albums', () => Albums(c: c)),
        ('Artists', () => Artists(c: c)),
        ('Playlists', () => Playlists(c: c)),
        ('Search', () => Search(c: c)),
        ('Devices', () => DevicesScreen(c: c)),
        ('Settings', () => SettingsScreen(c: c)), // a word like the others, not an icon
      ];
      // a row: the word (1.1) and 0.2 over and under it; a column of the mn kept clear under the last
      final fit = (box.maxHeight - _mnPitch(context, scale) - 20) / (words.length * 1.53);
      // as big as the room allows, up to 54 pt on an iPhone 15
      final size = math.max(26.0, math.min(54 * scale, fit));
      final pad = size * 0.2; // room round each word
      final column = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (label, screen) in words)
              InkWell(
                onTap: () => _open(context, screen()),
                child: Semantics(
                  button: true,
                  child: Container(
                    padding: EdgeInsets.symmetric(vertical: pad),
                    // a line under each, Search's too
                    decoration: const BoxDecoration(
                      border: Border(bottom: BorderSide(color: line)),
                    ),
                    // no arrows
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: _HomeWord(
                        label,
                        TextStyle(
                          fontSize: size,
                          height: 1.1,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.02 * size,
                          color: ink,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
      return SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight),
          // low in their room, a column (the mn's) above the shelf's caption
          child: Align(
            alignment: Alignment.bottomCenter,
            // under the words: a column clear over the Most played caption, and the caption's 20
            child: Padding(
              padding: EdgeInsets.only(bottom: _mnPitch(context, scale) + 20),
              child: column,
            ),
          ),
        ),
      );
    },
  );
}

/// Home's shelf: the most played albums (up to 10), or the most recently added before anything has played, square
/// covers all one size, sliding sideways; tap one to open it.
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
  final List<Album> most; // the albums played, the most first
  final double scale;

  /// How fast the covers drift sideways on their own, in points a second.
  static const drift = 14.0;

  @override
  State<_HomeShelf> createState() => _HomeShelfState();
}

/// The covers drift slowly sideways on their own, round and round: from the start, stopping while a finger is on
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
    if (p.isScrollingNotifier.value || p.maxScrollExtent <= 0) return; // a flick still running
    _ctl.jumpTo(p.pixels + _HomeShelf.drift * dt);
  }

  @override
  Widget build(BuildContext context) {
    final most = widget.most, scale = widget.scale;
    final recent = c.shown.recentlyAdded(10);
    final played = most.isNotEmpty;
    final albums = played ? most.take(10).toList() : [for (final i in recent) c.shown.albums[i]];
    if (albums.isEmpty) return const SizedBox.shrink();
    // each cover the width of the mn's m over it: 8 of the logo's 14 columns, the mn as wide as the screen less 20 pt
    // either side (`_MnWindow`), so the first cover sits under the m
    // (a short, wide window keeps the old height share instead: the words need the room)
    // 8½ columns: the seam between the first two covers falls in the middle of the mn's gap
    // the mn's column: its 14 and half of one clear at each edge, as `_MnWindow` draws it
    final pitch = _mnPitch(context, scale);
    final side = pitch * 8.5;
    // the mn's foot a column above the playing bar, the covers centred on it: their last quarter column runs under the
    // bar, unseen behind the paper
    return SizedBox(
      height: (side + 6 * pitch) / 2 + pitch,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: pitch / 2,
            right: 0,
            top: 0,
            height: side, // the first cover under the m's first column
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
                // edge to edge under the mn
                itemBuilder: (context, i) {
                  final a = albums[i % albums.length];
                  return _Press(
                    onTap: () => _open(context, AlbumScreen(c: c, album: a)),
                    onLongPress: () => _albumActions(context, c, a),
                    child: Semantics(
                      button: true,
                      label: '${a.title}, ${a.artist}',
                      excludeSemantics: true,
                      customSemanticsActions: _albumSemantics(context, c, a),
                      child: c.outOfReach(a)
                          ? Opacity(
                              opacity: 0.4,
                              child: CoverArt(c: c, album: a, size: side, semantics: false),
                            )
                          : CoverArt(c: c, album: a, size: side, semantics: false),
                    ),
                  );
                },
              ),
            ),
          ),
          // the logo's mn over the covers, paper all round its dots: the covers show only through the dots, sliding
          // under it; taps go through to the covers
          // a point past the covers each way, so no hairline of a cover's edge shows round the paper
          Positioned(
            left: -1,
            right: -1,
            top: -1,
            height: side + 2,
            child: IgnorePointer(
              child: ExcludeSemantics(child: CustomPaint(painter: _MnWindow(pitch))),
            ),
          ),
          // the caption along the covers' top, in the column the words leave clear above them, its foot a column above
          // the mn's top, over the covers' paper
          Positioned(
            left: 20,
            right: 20,
            top: (side - 6 * pitch) / 2 - pitch - 16,
            child: Semantics(
              header: true,
              label: played ? 'Most played' : 'Recently added',
              child: ExcludeSemantics(
                child: Text(
                  played ? 'Most played' : 'Recently added',
                  maxLines: 1,
                  style: TextStyles.caption.copyWith(color: ink),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Home's mn window: paper over the whole shelf but the logo's dots (`mnDots`, its 14 x 6 grid), the grid as large as
/// [pitch] allows (half a column clear either side), centred on the covers.
class _MnWindow extends CustomPainter {
  const _MnWindow(this.pitch);
  final double pitch; // a column: the screen's width / 15, half a column clear at each edge

  @override
  void paint(Canvas canvas, Size size) {
    const cols = 14, rows = 6;
    // in the middle of the covers both ways
    final o = Offset((size.width - pitch * cols) / 2, (size.height - pitch * rows) / 2);
    final holes = Path();
    for (final (c, row) in mnDots) {
      holes.addOval(Rect.fromCircle(center: o + Offset((c + 0.5) * pitch, (row + 0.5) * pitch), radius: pitch * 0.45));
    }
    canvas.drawPath(
      Path.combine(PathOperation.difference, Path()..addRect(Offset.zero & size), holes),
      Paint()..color = scr,
    ); // fully opaque: any less showed the covers through the paper
  }

  @override
  bool shouldRepaint(_MnWindow old) => old.pitch != pitch;
}

/// A song from flacmn deck that couldn't play because the deck couldn't be reached says so in flacmn's alert, over
/// whichever screen it was played from. Home is under every screen, so it listens here.
///
/// The same for every other failure and note ([Collection.say]): a failed play, the Deck's answer,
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
  String? _copyError; // the copy's failure last said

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
    if (!mounted || (n.failure && _homeUp)) return; // on Home, its row says a failure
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
    widget.c.deckUnreachable = null; // said once; cleared without notifying, as this runs inside a notify
    _tell(context, 'Can\'t play this song', why).whenComplete(() => _up = false);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Home before there's any music: the two ways to bring some in.
class _FirstRun extends StatelessWidget {
  const _FirstRun({required this.c});
  final Collection c;

  @override
  Widget build(BuildContext context) {
    final apple = _apple(context), on = _WashInk.of(context); // on a wash kept from before: its ink
    Widget way(String title, VoidCallback? onTap) => Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: OutlinedButton(
          style: OutlinedButton.styleFrom(
            foregroundColor: on ?? ink,
            side: BorderSide(color: (on ?? ink).withValues(alpha: 0.4)),
            shape: cornered,
            minimumSize: const Size(0, 48),
          ),
          onPressed: onTap,
          child: Text(title),
        ),
      ),
    );
    return _Empty(
      text: 'No music yet',
      line: apple
          ? 'Choose a folder in Files, or connect to your computer over Wi-Fi.'
          : 'Choose a folder, or connect to your computer over Wi-Fi.',
      actions: [
        way('Choose a folder', c.scanning == null ? c.addFolder : null),
        way('Connect to computer', () => _open(context, ReceiveScreen(c: c))),
      ],
    );
  }
}

/// "Connect a Deck", quietly (the detail colour), opening the Deck's pairing page: on the first screen and on Receive
/// while no Deck is paired.
class _ConnectDeck extends StatelessWidget {
  const _ConnectDeck({required this.c});
  final Collection c;
  static const inset = 16.0;

  @override
  Widget build(BuildContext context) => _Row(
    inset: inset,
    dim: true,
    leading: SpcIcon(Glyph.network, color: _detailIn(context)),
    title: 'Connect a Deck',
    onTap: () => _open(context, DeckScreen(c: c)),
  );
}
