part of '../screens.dart';

/// Receive albums sent from flacmn on a computer on the same Wi-Fi.
class ReceiveScreen extends StatefulWidget {
  const ReceiveScreen({super.key, required this.c, this.typeAddress = false});
  final Collection c;
  final bool typeAddress; // Devices' "Enter address…": asks for it at once

  @override
  State<ReceiveScreen> createState() => _ReceiveScreenState();
}

class _ReceiveScreenState extends State<ReceiveScreen> {
  late final r = widget.c.receiver..look(); // the app's own: a copy carries on when this screen closes
  Computer? _connecting;
  String? _problem; // why the last try to connect failed

  // the computers and decks listed are tried every 10 s while this is open
  late final Timer _probe = Timer.periodic(Receiver.probeEvery, (_) => unawaited(r.probe()));

  @override
  void initState() {
    super.initState();
    _probe;
    r.watched++; // its problems said here, not in a note over it
    if (widget.typeAddress) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _typeAddress() : null);
    if (r.connected != null && !r.busy) unawaited(r.refresh()); // what's new there, and keep in step (likes)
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
          // forgotten there: say so, rather than asking for a code out of nowhere
          code = await _pairWithCode(
            context,
            r,
            k,
            '${shownName(k.name)} forgot this ${_device(context)}. Code shown there',
          );
          if (code == null) return;
        }
      }
      // a code typed and taken: say so (nothing else on the phone says it has paired)
      if (code != null && mounted && r.connected != null) _note(context, 'Paired with ${shownName(k.name)}');
      _takeAll();
    } on SyncException catch (e) {
      if (mounted) setState(() => _problem = e.message); // said on the screen, until the next try
    } finally {
      if (mounted) setState(() => _connecting = null);
    }
  }

  /// What the computer sends comes in by itself, with nothing to press.
  void _takeAll() {
    if (r.connected != null && !r.player && r.remaining > 0 && !r.busy) unawaited(r.receiveAll());
  }

  Future<void> _lookAgain() async {
    if (await r.refresh()) _takeAll();
  }

  /// For a Wi-Fi that hides devices from Bonjour: the address flacmn on the computer shows under its code.
  Future<void> _typeAddress() async {
    final typed = await _ask(
      context,
      'Computer\'s address',
      message: 'Under the code in Send Music › Phone.',
      placeholder: '192.168.1.20:55324',
      keyboard: TextInputType.url,
      action: 'Connect',
      words: false,
    );
    if (typed == null || typed.trim().isEmpty || !mounted) return;
    final k = parseAddress(typed);
    if (k == null) {
      setState(() => _problem = 'Address:port, e.g. 192.168.1.20:55324');
      return;
    }
    await _connect(k);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    // the wash follows the album playing, as Home's
    listenable: Listenable.merge([r, widget.c]),
    builder: (context, _) => _Page(
      c: widget.c,
      title: 'Connect to computer',
      wash: _washColour(widget.c),
      clear: true,
      body: Builder(
        builder: (context) {
          final k = r.connected;
          // one row per address: Bonjour can report a computer twice (its IPv4 and IPv6 records, or found and
          // typed in), which showed as two rows of one computer
          final seen = <String>{};
          // (only those answering now)
          final byAddress = [
            for (final x in r.onWifi)
              if (seen.add('${x.host.toLowerCase()}:${x.port}')) x,
          ];
          // and one typed in that Bonjour also finds (same name and port) shows once, as the found row
          final found = [
            for (final x in byAddress)
              if (!x.typed ||
                  !byAddress.any((y) => !y.typed && y.port == x.port && shownName(y.name) == shownName(x.name)))
                x,
          ];
          // one row for a computer or deck found on this Wi-Fi (computers, then decks under their own heading)
          Widget computerRow(Computer x) => _Row(
            leading: SpcIcon(isDeck(x) || x.typed ? Glyph.network : Glyph.computer, color: _inkIn(context)),
            title: shownName(x.name),
            // no address under a found computer: its port only when two rows would
            // otherwise look alike (two copies of flacmn on one computer); a typed one says what was typed
            detail: x.typed
                ? (x.name == x.address ? 'Added by address' : 'Added by address · ${x.address}')
                : found.where((y) => !y.typed && shownName(y.name) == shownName(x.name)).length > 1
                ? 'Port ${x.port}'
                : null,
            trailing: _connecting == x
                ? MnDots(width: 28, colour: _WashInk.of(context) ?? ink, label: 'Connecting')
                // only what's paired or typed in has anything to forget (a Forget that left the row as it
                // was read as broken)
                : r.paired(x)
                ? IconButton(
                    icon: SpcIcon(Glyph.close, color: _detailIn(context)),
                    tooltip: 'Forget ${shownName(x.name)}',
                    onPressed: _connecting == null ? () => _forgetComputer(context, widget.c, x) : null,
                  )
                : null,
            onTap: _connecting == null ? () => _connect(x) : null,
          );
          return PullToRefresh(
            // pull down to ask the computer again
            colour: _inkIn(context),
            onRefresh: k == null ? () async {} : _lookAgain,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: [
                // the hint only until something is connected
                if (k == null)
                  Padding(
                    padding: EdgeInsets.fromLTRB(16, 4, 16, 12),
                    child: Text(
                      'Open Send Music › Phone in flacmn on your computer, then tap it below.',
                      style: TextStyle(fontSize: 15, color: _inkIn(context)),
                    ),
                  ),
                // a problem in the wash's ink with the alert mark: the state red read at about 1.3:1 on a dark wash, so a
                // failed tap looked like nothing happening
                if (_problem != null) _Problem(_problem!),
                if (k == null) ...[
                  const _Heading('Computers on this Wi-Fi'),
                  // the status, in words
                  if (found.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Text(
                        'Looking for flacmn… Not found? Type the address shown under the code.',
                        style: TextStyle(fontSize: 13, color: _detailIn(context)),
                      ),
                    ),
                  for (final x in found.where((x) => !isDeck(x))) computerRow(x),
                  _Row(
                    leading: SpcIcon(Glyph.keyboard, color: _inkIn(context)),
                    title: 'Type an address…',
                    onTap: _connecting == null ? _typeAddress : null,
                  ),
                  // a Deck is paired on its own page, reached from here too before one is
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
                    child: Text(
                      '${r.albums.length} albums stream from it on this Wi-Fi. Download keeps one here.',
                      style: TextStyle(fontSize: 13, color: _inkIn(context)),
                    ),
                  ),
                  if (r.error != null) _Problem(r.error!),
                  TextButton(
                    onPressed: r.busy ? null : r.refresh,
                    child: Text('Look again', style: TextStyle(color: _inkIn(context))),
                  ),
                  TextButton(
                    onPressed: () => _forgetComputer(context, widget.c, k),
                    child: Text('Forget ${shownName(k.name)}', style: TextStyle(color: _inkIn(context))),
                  ),
                ] else ...[
                  _Heading('From ${shownName(k.name)}'),
                  // just the albums as they're sent: no button, no choosing here
                  if (r.albums.isEmpty)
                    Padding(
                      padding: EdgeInsets.all(16),
                      child: Text(
                        'Nothing sent yet.',
                        key: const Key('receive-state'),
                        style: TextStyle(fontSize: 13, color: _detailIn(context)),
                      ),
                    ),
                  for (final a in r.albums)
                    _Row(
                      title: a.title,
                      strong: true,
                      detail: '${a.artist} · ${_bytes(a.size)}',
                      trailing: (r.have[a.id] ?? 0) >= a.size
                          ? SpcIcon(Glyph.check, color: _inkIn(context)) // the ink: green faded on a dark wash
                          // every album still to come has the mn, its dots lighting up as it arrives, then a tick
                          : MnDots(
                              width: 42,
                              progress: a.size > 0 ? (r.have[a.id] ?? 0) / a.size : 0,
                              colour: _WashInk.of(context) ?? ink,
                              label: 'Received',
                            ),
                    ),
                  if (r.error != null) _Problem(r.error!),
                ],
              ],
            ),
          );
        },
      ),
    ),
  );
}

/// The paired computer's albums, to choose which come to this phone (docs/receive-from-desktop.md, "Choosing albums
/// on the phone"). Tap to pick, Get to ask the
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
    if (mounted) Navigator.of(context).maybePop(); // back to Receive, which shows it arriving
    await r.want(ids, what: one?.title);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([r, widget.c]),
    builder: (context, _) {
      final k = r.connected, all = r.library;
      final q = _text.text.trim();
      final shown = all == null
          ? const <LibraryAlbum>[]
          : [
              for (final a in all)
                if (q.isEmpty || _matches(a, q)) a,
            ];
      final size = (all ?? const <LibraryAlbum>[]).where((a) => _picked.contains(a.id)).fold(0, (n, a) => n + a.size);
      return _Page(
        c: widget.c,
        title: 'Choose albums',
        subtitle: k == null ? null : 'On ${shownName(k.name)}',
        wash: _washColour(widget.c),
        clear: true,
        body: Builder(
          builder: (context) {
            if (k == null || !r.canChoose) {
              return r.error != null
                  ? _Empty(text: r.error!)
                  : const _Empty(text: 'Not connected', line: 'Connect in Devices.');
            }
            if (r.libraryOlder) return _Empty(text: answeredWith(k.name, 404));
            if (all == null) {
              return ListView(
                children: [
                  if (r.error != null)
                    _Problem(r.error!)
                  else
                    _Row(
                      leading: MnDots(width: 28, colour: _WashInk.of(context) ?? ink, label: 'Reading'),
                      title: 'Reading ${shownName(k.name)}…',
                      dim: true,
                    ),
                ],
              );
            }
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                  child: TextField(
                    controller: _text,
                    textInputAction: TextInputAction.search,
                    style: TextStyle(fontSize: 17, color: _inkIn(context)),
                    cursorColor: _inkIn(context),
                    decoration: InputDecoration(
                      hintText: 'Artists, albums',
                      border: InputBorder.none,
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
                              ? Padding(
                                  padding: const EdgeInsets.all(16),
                                  child: Text(
                                    all.isEmpty ? 'No albums on ${shownName(k.name)}' : 'Nothing found',
                                    style: TextStyle(fontSize: 13, color: _detailIn(context)),
                                  ),
                                )
                              : const SizedBox(height: 8);
                        }
                        final a = shown[i], picked = _picked.contains(a.id);
                        final word = a.mixed ? 'Mixed' : shownQuality(a.quality, null).word;
                        return _Row(
                          leading: _LibraryCover(r: r, album: a),
                          title: a.title,
                          strong: true,
                          selected: picked,
                          detail: [
                            a.artist,
                            if (a.year.isNotEmpty) a.year,
                            if (word.isNotEmpty) word,
                            if (a.size > 0) _bytes(a.size),
                          ].join(' · '),
                          trailing: a.onPhone
                              ? SpcIcon(
                                  Glyph.check,
                                  color: _detailIn(context),
                                  semanticLabel: 'On this ${_device(context)}',
                                )
                              : picked
                              ? SpcIcon(Glyph.check, color: _inkIn(context), semanticLabel: 'Chosen')
                              : null,
                          onTap: a.onPhone || r.getting != null
                              ? null
                              : () => setState(() => picked ? _picked.remove(a.id) : _picked.add(a.id)),
                        );
                      },
                    ),
                  ),
                ),
                if (_picked.isNotEmpty)
                  SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                      child: SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: _inkIn(context),
                            foregroundColor: _WashInk.washOf(context) ?? scr,
                            shape: cornered,
                          ),
                          onPressed: r.busy || r.getting != null ? null : _get,
                          child: Text(
                            'Get ${_picked.length == 1 ? '1 album' : '${_picked.length} albums'} · about ${_bytes(size)}',
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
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
        return Image.memory(
          Uint8List.fromList(bytes),
          width: 36,
          height: 36,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          cacheWidth: 108,
          errorBuilder: (_, _, _) => blank,
        );
      },
    );
  }
}
