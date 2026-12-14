part of '../screens.dart';

/// Pair with [k]: the code typed in an alert titled [title], asked again in place after a wrong one, its title saying
/// so (otherwise a wrong code closes the alert and the row has to be tapped again). The code taken, or null
/// when Cancel was chosen. Other refusals (too many wrong codes, out of reach) are thrown, to be said on the screen.
Future<String?> _pairWithCode(BuildContext context, Receiver r, Computer k, String title) async {
  var ask = title;
  for (;;) {
    if (!context.mounted) return null;
    final code = await _askName(context, ask, digits: true);
    if (code == null || code.trim().isEmpty) return null;
    try {
      await r.connect(k, code: code);
      return code;
    } on SyncException catch (e) {
      if (!e.unpaired) rethrow;
      ask = 'Wrong code. $title'; // the alert's title, which VoiceOver reads as it opens again
    }
  }
}

/// Forget [k] (a computer or a flacmn deck), after asking: a deck's albums leave the library.
Future<void> _forgetComputer(BuildContext context, Collection c, Computer k) async {
  final deck = c.streamer?.playerFor(k) != null;
  final sure = await _confirm(
    context,
    'Forget ${shownName(k.name)}?',
    deck
        ? 'Streamed albums leave the library; downloads stay. Reconnecting needs its code.'
        : 'Reconnecting needs a new code.',
    'Forget',
    destructive: true,
  );
  if (sure) await c.receiver.forget(k);
}

/// Connect to flacmn deck, apart from Connect to computer: the deck paired with, with Forget and the room on its SD
/// card; or, with none paired, those on this Wi-Fi (found over Bonjour, `_flacmn._tcp`, told apart by [isDeck]), paired
/// with the code on the deck's screen, or one typed in by address. Its albums then join the library and stream from
/// it. Once one is paired, no others are looked for.
class DeckScreen extends StatefulWidget {
  const DeckScreen({super.key, required this.c});
  final Collection c;

  @override
  State<DeckScreen> createState() => _DeckScreenState();
}

/// Whether a computer found over Bonjour streams like flacmn deck: its TXT record says `kind=deck`, or `kind=server`,
/// the deck's streaming server alone on an always-on computer (flacmn-pi `piplayer.server`); an older deck named itself
/// "flacmn deck on …".
bool isDeck(Computer k) => k.kind == 'deck' || k.kind == 'server' || k.name.toLowerCase().contains('flacmn deck');

class _DeckScreenState extends State<DeckScreen> {
  late final r = widget.c.receiver..look();
  Computer? _connecting;
  String? _problem;
  // the decks listed are tried every 10 s while this is open: one switched off leaves the list
  late final Timer _probe = Timer.periodic(Receiver.probeEvery, (_) => unawaited(r.probe()));

  @override
  void initState() {
    super.initState();
    _probe;
  }

  @override
  void dispose() {
    _probe.cancel();
    super.dispose();
  }

  Future<void> _pair(Computer k) async {
    setState(() {
      _connecting = k;
      _problem = null;
    });
    try {
      if (!await r.isPaired(k)) {
        if (!mounted || await _pairWithCode(context, r, k, 'Code shown on ${shownName(k.name)}') == null) return;
      } else {
        try {
          await r.connect(k);
        } on SyncException catch (e) {
          if (!e.unpaired || !mounted) rethrow;
          if (await _pairWithCode(context, r, k, 'Code shown on ${shownName(k.name)}') == null) return;
        }
      }
      if (mounted && widget.c.streamer?.playerFor(k) == null) {
        setState(() => _problem = '${shownName(k.name)} isn\'t a Deck or server. For a computer: Devices.');
      }
    } on SyncException catch (e) {
      if (mounted) setState(() => _problem = e.message);
    } finally {
      if (mounted) setState(() => _connecting = null);
    }
  }

  /// For a Wi-Fi that hides devices from Bonjour: the deck's address (its phone port is 8780).
  Future<void> _typeAddress() async {
    final typed = await _ask(
      context,
      'The address',
      message: 'Shown under the Deck\'s pairing code.',
      placeholder: '192.168.1.30:8780',
      keyboard: TextInputType.url,
      action: 'Connect',
      words: false,
    );
    if (typed == null || typed.trim().isEmpty || !mounted) return;
    final k = parseAddress(typed.contains(':') ? typed : '${typed.trim()}:8780');
    if (k == null) {
      setState(() => _problem = 'e.g. 192.168.1.30:8780');
      return;
    }
    await _pair(k);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([r, widget.c]),
    builder: (context, _) => _Page(
      c: widget.c,
      title: 'Stream from',
      wash: _washColour(widget.c),
      clear: true,
      body: Builder(
        builder: (context) {
          final s = widget.c.streamer, paired = [...?s?.players];
          // only those that answer now: one switched off or pulled from the network isn't offered
          final found = [
            for (final x in r.onWifi)
              if (isDeck(x) && s?.playerFor(x) == null) x,
          ];
          final on = _WashInk.of(context) ?? ink;
          String albums(int n) => n == 1 ? '1 album' : '$n albums';
          return ListView(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Text(
                  paired.isEmpty
                      ? 'Stream from a Deck or flacmn server. Pair with its code.'
                      : 'Its albums stream here.',
                  style: TextStyle(fontSize: 13, color: _inkIn(context)),
                ),
              ),
              // a live region with the alert mark, as Receive's: VoiceOver says a failed pairing
              if (_problem != null) _Problem(_problem!),
              if (paired.isNotEmpty) ...[
                const _Heading('Paired'),
                for (final k in paired)
                  _Row(
                    leading: SpcIcon(Glyph.network, color: on),
                    title: shownName(k.name),
                    lines: 2,
                    detail: [
                      k.address,
                      albums(widget.c.library.albums.where((a) => a.player == k.name).length),
                      if (s?.freeOn(k.id) case final free?) '${_bytes(free)} free on its SD card',
                      // whether it answered the last time it was asked, and how
                      if (s != null)
                        s.isDown(k.id)
                            ? 'Out of reach'
                            : s.reachedAway(k.id)
                            ? 'Reached away from home'
                            : s.reachedAtHome(k.id)
                            ? 'Reached at home'
                            : null,
                    ].nonNulls.join(' · '),
                    trailing: TextButton(
                      style: TextButton.styleFrom(foregroundColor: on, minimumSize: const Size(44, 44)),
                      onPressed: () => _forgetComputer(context, widget.c, k),
                      child: Text(
                        'Forget',
                        semanticsLabel: 'Forget ${shownName(k.name)}',
                        style: const TextStyle(fontSize: 15, fontFamily: font),
                      ),
                    ),
                  ),
                // whether away from home can work, with the Deck's own reason when it can't (the
                // page would promise "home and away" and nothing would say whether away worked)
                for (final k in paired)
                  if (s != null)
                    _Row(
                      leading: SpcIcon(Glyph.network, color: on),
                      title: 'Away from home',
                      lines: 2,
                      detail: _awayLine(s, k.id),
                    ),
                for (final k in paired)
                  _Row(
                    leading: SpcIcon(Glyph.settings, color: on),
                    title: 'Tune your room',
                    detail: 'Measure and cut bass peaks below 300 Hz',
                    onTap: () => _open(context, RoomScreen(c: widget.c, deck: k)),
                  ),
                for (final k in paired) _PhonesPaired(c: widget.c, player: k, key: ValueKey('phones-${k.id}')),
              ] else ...[
                // only with no deck paired: nobody has two on one Wi-Fi
                const _Heading('On this Wi-Fi'),
                if (found.isEmpty)
                  _Row(
                    leading: MnDots(width: 28, colour: on, label: 'Looking'),
                    title: 'Looking for a Deck or server…',
                    dim: true,
                  ),
                for (final x in found)
                  _Row(
                    leading: SpcIcon(Glyph.network, color: on),
                    title: shownName(x.name),
                    detail: x.address,
                    trailing: _connecting == x ? MnDots(width: 28, colour: on, label: 'Connecting') : null,
                    onTap: _connecting == null ? () => _pair(x) : null,
                  ),
                _Row(
                  leading: SpcIcon(Glyph.keyboard, color: on),
                  title: 'Type an address…',
                  onTap: _connecting == null ? _typeAddress : null,
                ),
              ],
            ],
          );
        },
      ),
    ),
  );
}

/// Stream from's Away from home line for player [id]: ready (and how), or why not, as the player last said.
String _awayLine(Streamer s, String id) {
  final status = s.awayStatus(id)?.status, why = s.awayProblem(id), tailnet = s.tailnet(id).isNotEmpty;
  if (status == 'ready' || status == 'manual') return tailnet ? 'Ready · Tailscale too' : 'Ready';
  if (tailnet) return 'Through Tailscale only${why == null ? '' : ' · router: $why'}';
  if (why != null) return 'Not working. $why';
  return status == null ? 'Not set up on it' : 'Not set up';
}

/// The phones paired with a player, each with Remove but this one (a lost phone: flacmn-pi `DELETE /phone/phones`).
/// Read when shown; an older player, or one out of reach, shows nothing.
class _PhonesPaired extends StatefulWidget {
  const _PhonesPaired({super.key, required this.c, required this.player});
  final Collection c;
  final Computer player;

  @override
  State<_PhonesPaired> createState() => _PhonesPairedState();
}

class _PhonesPairedState extends State<_PhonesPaired> {
  List<PairedPhone>? _phones;

  @override
  void initState() {
    super.initState();
    _read();
  }

  Future<void> _read() async {
    final got = await widget.c.receiver.phonesOn(widget.player.id);
    if (mounted) setState(() => _phones = got);
  }

  Future<void> _remove(PairedPhone ph) async {
    final ok = await _confirm(
      context,
      'Remove ${ph.device}?',
      'Stops streaming now. Re-pair with a new code.',
      'Remove',
      destructive: true,
    );
    if (!ok || !mounted) return;
    if (!await widget.c.receiver.unpairPhone(widget.player.id, ph.id)) {
      if (mounted) _note(context, 'Couldn\'t reach ${shownName(widget.player.name)}');
      return;
    }
    await _read();
  }

  @override
  Widget build(BuildContext context) {
    final phones = _phones;
    if (phones == null || phones.isEmpty) return const SizedBox.shrink();
    final on = _WashInk.of(context) ?? ink;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Heading('Phones paired with ${shownName(widget.player.name)}'),
        for (final ph in phones)
          _Row(
            leading: SpcIcon(Glyph.person, color: on),
            title: ph.you ? '${ph.device} (this ${_device(context)})' : ph.device,
            detail: ph.paired == null ? null : 'Paired ${_day(ph.paired!)}',
            trailing: ph.you
                ? null
                : TextButton(
                    style: TextButton.styleFrom(foregroundColor: on, minimumSize: const Size(44, 44)),
                    onPressed: () => _remove(ph),
                    child: Text(
                      'Remove',
                      semanticsLabel: 'Remove ${ph.device}',
                      style: const TextStyle(fontSize: 15, fontFamily: font),
                    ),
                  ),
          ),
      ],
    );
  }
}

String _day(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
