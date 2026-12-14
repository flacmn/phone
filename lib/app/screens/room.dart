part of '../screens.dart';

/// Tune your room: from the paired flacmn deck's page. The phone records 3 s of
/// the room's quiet, then at each of five spots around the seat the deck's sweep, and the deck proposes cuts for the
/// room's bass peaks (only below 300 Hz, only down, at most 8). The curves before and after, the cuts and the room
/// report are shown; the listener keeps them or not.
///
/// A level check (a short sweep first: turn up, turn down or good), the first spot
/// measured twice to check the phone is held still, the cuts only above where this phone hears the bass (the deck's
/// `low_hz`), the seat measured again with the cuts in the sweep (the "after" curve measured, not worked out), and a
/// blind A/B on music: the cuts stay on only when the corrected side is picked.
///
/// When the deck keeps a correction, this screen opens on it: on or off, when it was measured, its curves, cuts and
/// room report, with Measure again and Remove room correction.
///
/// The deck's `/phone/info` gives the room service's port; the token from pairing with the deck opens it. A deck
/// running a simulated room (no speaker: `python -m piplayer.room.service --simulated`) gives the recordings itself,
/// so the whole exchange can be tried without a speaker or a microphone.
class RoomScreen extends StatefulWidget {
  const RoomScreen({super.key, required this.c, required this.deck});
  final Collection c;
  final Computer deck;

  @override
  State<RoomScreen> createState() => _RoomScreenState();
}

enum _RoomStep {
  loading,
  kept,
  intro,
  quiet,
  level,
  levelling,
  position,
  measuring,
  working,
  result,
  after,
  afterMeasuring,
  ab,
}

/// Where to hold the phone for each position: the seat first, then a hand's width or so around it (within about half
/// a metre, the plan's "Several positions").
const _roomSpots = [
  'Your seat, ear height, bottom edge to the speakers.',
  'Move the phone about 30 cm to your left.',
  'Now about 30 cm to your right of where you sit.',
  'Lean forward about 30 cm, in front of where your head was.',
  'Lean back about 30 cm, behind where your head was.',
  'Hold it about 30 cm higher, above your head.',
  'About 30 cm lower, at chest height.',
  'Back at ear height, a little to the left.',
  'Back at ear height, a little to the right.',
];

class _RoomScreenState extends State<RoomScreen> {
  RoomClient? _client;
  RoomSession? _session;
  RecordingStarted? _mic;
  RoomResult? _result;
  _RoomStep _step = _RoomStep.loading;
  RoomCurrent? _kept; // the correction the deck keeps, shown first when there is one
  int _done = 0; // positions measured
  String? _problem, _message;
  bool _applied = false;
  bool _micRefused = false; // the microphone was refused: a way to its switch in Settings beside the words
  String? _level; // the level check's verdict: up, down or good
  bool _repeated = false; // the first spot was measured twice and agreed
  String? _abSide; // the side of the blind A/B playing now
  ({bool kept, String corrected})? _abPicked;

  /// The deck wants the first spot again, to check the phone is held still.
  bool get _repeatNext => (_session?.repeat ?? false) && _done == 1 && !_repeated;

  @override
  void initState() {
    super.initState();
    _look();
  }

  /// The correction the deck keeps, if any: shown first, so it can be looked at or removed without measuring again.
  Future<void> _look() async {
    try {
      final cur = await (await _connect()).current();
      if (!mounted) return;
      setState(() {
        _kept = cur.saved ? cur : null;
        _step = cur.saved ? _RoomStep.kept : _RoomStep.intro;
      });
    } on Object catch (e) {
      if (mounted) setState(() => _step = _RoomStep.intro);
      _fail(e);
    }
  }

  /// The kept correction on or off, from here as from the deck's Home.
  Future<void> _switch(bool on) async {
    final client = _client, k = _kept;
    if (client == null || k == null) return;
    setState(() => _problem = _message = null);
    try {
      on ? await client.on() : await client.off(); // the line at the top says it: no message as well
      if (!mounted) return;
      setState(() => _kept = RoomCurrent(saved: true, on: on, cuts: k.cuts, measured: k.measured, result: k.result));
    } on Object catch (e) {
      _fail(e);
    }
  }

  Future<void> _remove() async {
    final sure = await _confirm(
      context,
      'Remove room correction?',
      'Music plays unchanged. Measure again to restore cuts.',
      'Remove',
      destructive: true,
    );
    if (!sure || !mounted) return;
    setState(() => _problem = _message = null);
    try {
      final m = await _client!.remove();
      if (!mounted) return;
      setState(() {
        _kept = null;
        _step = _RoomStep.intro;
        _message = m;
      });
    } on Object catch (e) {
      _fail(e);
    }
  }

  Future<RoomClient> _connect() async {
    if (_client case final c?) return c;
    final token = await widget.c.receiver.tokenFor(widget.deck);
    if (token == null) throw RoomException('Pair with ${shownName(widget.deck.name)} first.');
    final info = await SyncClient(widget.deck, token: token, connect: const Duration(seconds: 5)).info();
    final port = switch (info?['room']) {
      {'port': final num p} => p.toInt(),
      _ => null,
    };
    if (port == null) {
      throw RoomException('${shownName(widget.deck.name)} can\'t tune the room yet: it needs updating.');
    }
    return _client = RoomClient(widget.deck, port: port, token: token);
  }

  /// Record for as long as [during] runs (or [seconds]), with the music paused; the recording as a WAV file.
  Future<Uint8List> _record({Future<void> Function()? during, double seconds = 0}) async {
    final audio = widget.c.audio;
    final mic = _mic = await audio.startRecording();
    try {
      if (during != null) {
        await during();
      } else {
        await Future<void>.delayed(Duration(milliseconds: (seconds * 1000).round()));
      }
    } finally {
      _pcm = await audio.stopRecording();
    }
    return wavFile(_pcm, mic.rate);
  }

  Uint8List _pcm = Uint8List(0);

  void _fail(Object e) {
    if (!mounted) return;
    setState(() {
      // the microphone refused: plain words, and Open Settings beside them
      _micRefused = e is PlatformException && e.code == 'denied';
      _problem = switch (e) {
        PlatformException(code: 'denied') => 'flacmn can\'t use the microphone.',
        RoomException(:final message) => message,
        SyncException(:final message) => message,
        PlatformException(:final message?) => message,
        _ => reasonOf(e),
      };
    });
  }

  Future<void> _begin() async {
    setState(() {
      _problem = _message = null;
      _step = _RoomStep.quiet;
      _done = 0;
      _result = null;
      _level = null;
      _repeated = false;
      _abSide = null;
      _abPicked = null;
      _applied = false;
    });
    await widget.c.audio.keepAwake(true);
    try {
      final client = await _connect();
      await widget.c.audio.pause();
      // the deck says whether its room is simulated only once the session starts, and the session wants to know which
      // phone measures: so the quiet is recorded first, then the session started, then the quiet sent
      Uint8List? quiet;
      RecordingStarted? mic;
      try {
        quiet = await _record(seconds: 3);
        mic = _mic;
      } on PlatformException catch (e) {
        if (e.code == 'denied') rethrow;
        quiet = null; // no microphone (an emulator): fine for a simulated room, refused below if not
      }
      final s = _session = await client.start(model: mic?.model ?? '', source: mic?.source ?? '');
      if (s.simulated) {
        quiet = await client.simulated('quiet');
      } else if (quiet == null) {
        throw RoomException('This phone\'s microphone couldn\'t record.');
      }
      final noise = await client.quiet(quiet);
      if (!mounted) return;
      setState(() {
        _step = _RoomStep.level;
        _message = 'Room noise ${noise.toStringAsFixed(0)} dB, fine.';
      });
    } on Object catch (e) {
      if (mounted) setState(() => _step = _RoomStep.intro);
      _fail(e);
    }
  }

  /// The level check: a short sweep, recorded at the seat; the deck says turn up, turn down or good.
  Future<void> _checkLevel() async {
    final client = _client, s = _session;
    if (client == null || s == null) return;
    setState(() {
      _problem = _message = null;
      _step = _RoomStep.levelling;
    });
    try {
      final Uint8List wav;
      if (s.simulated) {
        await client.playLevel();
        wav = await client.simulated('sweep');
      } else {
        wav = await _record(during: client.playLevel);
      }
      final v = await client.levelRecording(wav);
      if (!mounted) return;
      setState(() {
        _level = v.verdict;
        _message = v.message;
        _step = v.verdict == 'good' ? _RoomStep.position : _RoomStep.level;
      });
    } on Object catch (e) {
      if (mounted) setState(() => _step = _RoomStep.level);
      _fail(e);
    }
  }

  Future<void> _measure() async {
    final client = _client, s = _session;
    if (client == null || s == null) return;
    setState(() {
      _problem = _message = null;
      _step = _RoomStep.measuring;
    });
    final again = _repeatNext;
    try {
      Uint8List wav;
      if (s.simulated) {
        await client.play();
        wav = await client.simulated('sweep');
      } else {
        // recording starts just before the deck plays, and stops once it answers (the sweep and the room's echo done)
        wav = await _record(during: () async => await client.play());
      }
      final got = await client.sweep(wav);
      if (again) _repeated = true;
      _done = got.position;
      if (_done >= s.positions) {
        await _finish();
        return;
      }
      if (mounted) setState(() => _step = _RoomStep.position);
    } on RoomException catch (e) {
      if (again && e.status == 422) _done = 0; // the two didn't agree: the first spot again
      if (mounted) setState(() => _step = _RoomStep.position); // that position can be done again
      _fail(e);
    } on Object catch (e) {
      if (mounted) setState(() => _step = _RoomStep.position);
      _fail(e);
    }
  }

  Future<void> _finish() async {
    setState(() => _step = _RoomStep.working);
    try {
      final r = await _client!.result();
      if (mounted) {
        setState(() {
          _result = r;
          _step = _RoomStep.result;
        });
      }
    } on Object catch (e) {
      if (mounted) setState(() => _step = _RoomStep.position);
      _fail(e);
    } finally {
      await widget.c.audio.keepAwake(false);
    }
  }

  /// The seat again, with the cuts in the sweep: what they do, measured.
  Future<void> _measureAfter() async {
    final client = _client, s = _session;
    if (client == null || s == null) return;
    setState(() {
      _problem = _message = null;
      _step = _RoomStep.afterMeasuring;
    });
    await widget.c.audio.keepAwake(true);
    try {
      final Uint8List wav;
      if (s.simulated) {
        await client.playAfter();
        wav = await client.simulated('sweep');
      } else {
        wav = await _record(during: client.playAfter);
      }
      await client.afterRecording(wav);
      final r = await client.result();
      if (mounted) {
        setState(() {
          _result = r;
          _step = _RoomStep.result;
        });
      }
    } on Object catch (e) {
      if (mounted) setState(() => _step = _RoomStep.after);
      _fail(e);
    } finally {
      await widget.c.audio.keepAwake(false);
    }
  }

  /// The blind A/B: the cuts saved on the deck, then A and B assigned at random there. Music on the deck is started
  /// if it's paused (the sweeps paused it).
  Future<void> _startAb() async {
    final client = _client;
    if (client == null) return;
    setState(() {
      _problem = _message = null;
      _abSide = null;
      _abPicked = null;
    });
    try {
      final a = await client.apply();
      _applied = a.on;
      await client.abStart();
      try {
        final remote = widget.c.deckRemote;
        await remote?.resume();
      } on Object {
        // no remote, or it didn't answer: the words ask for music on the deck
      }
      if (mounted) setState(() => _step = _RoomStep.ab);
    } on Object catch (e) {
      _fail(e);
    }
  }

  Future<void> _abPlay(String side) async {
    setState(() => _problem = null);
    try {
      await _client!.abPlay(side);
      if (mounted) setState(() => _abSide = side);
    } on Object catch (e) {
      _fail(e);
    }
  }

  Future<void> _abPick(String side) async {
    setState(() => _problem = null);
    try {
      final p = await _client!.abPick(side);
      if (!mounted) return;
      setState(() {
        _abPicked = (kept: p.kept, corrected: p.corrected);
        _applied = p.kept;
        _message = p.message;
      });
    } on Object catch (e) {
      _fail(e);
    }
  }

  Future<void> _apply(bool on) async {
    final client = _client;
    if (client == null) return;
    setState(() => _problem = _message = null);
    try {
      if (on) {
        final a = await client.apply();
        if (mounted) {
          setState(() {
            _applied = a.on;
            _message = a.message;
          });
        }
      } else {
        final m = await client.off();
        if (mounted) {
          setState(() {
            _applied = false;
            _message = m;
          });
        }
      }
    } on Object catch (e) {
      _fail(e);
    }
  }

  @override
  void dispose() {
    _client?.close();
    widget.c.audio.keepAwake(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _Page(
    c: widget.c,
    title: 'Tune your room',
    wash: _washColour(widget.c),
    clear: true,
    body: Builder(
      builder: (context) {
        final on = _inkIn(context);
        final wash = _WashInk.washOf(context) ?? scr;
        final s = _session;
        Widget words(String t, {double size = 15, Color? colour}) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: Text(
            t,
            style: TextStyle(fontSize: size, height: 1.35, color: colour ?? on),
          ),
        );
        Widget button(String label, VoidCallback? press) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: on,
              foregroundColor: wash,
              minimumSize: const Size.fromHeight(48),
              shape: cornered,
            ),
            onPressed: press,
            child: Text(label, style: const TextStyle(fontFamily: font, fontSize: 16)),
          ),
        );
        Widget busy(String label) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
          child: Row(
            children: [
              MnDots(width: 42, colour: on, label: label),
              const SizedBox(width: 14),
              Expanded(
                child: Text(label, style: TextStyle(fontSize: 15, color: on)),
              ),
            ],
          ),
        );
        return ListView(
          children: [
            if (_problem != null)
              _Problem(_problem!), // the wash's ink and the alert mark: the state red read 1.3:1 on a dark wash
            if (_problem != null && _micRefused)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: on,
                      side: BorderSide(color: on, width: 1.2),
                      minimumSize: const Size(44, 44),
                      shape: cornered,
                    ),
                    onPressed: () => widget.c.audio.openSettings(),
                    child: const Text('Open Settings'),
                  ),
                ),
              ),
            if (_message != null) words(_message!, size: 13, colour: _detailIn(context)),
            ...switch (_step) {
              _RoomStep.loading => [busy('Asking ${shownName(widget.deck.name)} for its room correction…')],
              _RoomStep.kept => _keptRows(context, _kept!, words, button),
              _RoomStep.intro => [
                words(
                  '${shownName(widget.deck.name)} plays a sweep at 5 spots round your seat; the phone listens. '
                  'Cuts bass peaks below 300 Hz only.',
                ),
                words('5 min. Usual volume, quiet room. Phone music pauses.', size: 13, colour: _detailIn(context)),
                button('Start', _begin),
              ],
              _RoomStep.quiet => [busy('Listening to the room\'s quiet…')],
              _RoomStep.level => [
                const _Heading('Check the volume'),
                words(
                  _level == null
                      ? 'At your seat, ear height. ${shownName(widget.deck.name)} plays a 2 s sweep at its volume now.'
                      : _level == 'up'
                      ? 'Turn ${shownName(widget.deck.name)} up, then check again.'
                      : 'Turn ${shownName(widget.deck.name)} down, then check again.',
                  size: 17,
                ),
                button(_level == null ? 'Check volume' : 'Check again', _checkLevel),
              ],
              _RoomStep.levelling => [busy('Checking the volume…')],
              _RoomStep.position => [
                const _Heading('Where to hold the phone'),
                words(
                  _repeatNext ? 'Position 1 again' : 'Position ${_done + 1} of ${s?.positions ?? 5}',
                  size: 12,
                  colour: _detailIn(context),
                ),
                words(
                  _repeatNext
                      ? 'The same spot, held still: checks the hold.'
                      : _roomSpots[_done.clamp(0, _roomSpots.length - 1)],
                  size: 17,
                ),
                button('Measure', _measure),
              ],
              _RoomStep.measuring => [
                busy(
                  _repeatNext
                      ? 'Measuring position 1 again… Keep still.'
                      : 'Measuring ${_done + 1} of ${s?.positions ?? 5}… Keep still.',
                ),
              ],
              _RoomStep.after => [
                const _Heading('Measure with the cuts'),
                words(_roomSpots.first, size: 17),
                button('Measure', _measureAfter),
              ],
              _RoomStep.afterMeasuring => [busy('Measuring with the cuts… Keep still.')],
              _RoomStep.ab => _abRows(context, words, button),
              _RoomStep.working => [busy('Working out the cuts…')],
              _RoomStep.result => _resultRows(context, _result!, words, button),
            },
          ],
        );
      },
    ),
  );

  List<Widget> _resultRows(
    BuildContext context,
    RoomResult r,
    Widget Function(String, {double size, Color? colour}) words,
    Widget Function(String, VoidCallback?) button,
  ) {
    final on = _inkIn(context);
    final measured = r.seatAfter != null;
    return [
      ..._shown(context, r, words),
      if (r.cuts.isNotEmpty && !measured)
        button(
          'Measure with the cuts',
          () => setState(() {
            _problem = _message = null;
            _step = _RoomStep.after;
          }),
        )
      else if (r.cuts.isNotEmpty && !_applied) ...[
        button('Compare by ear', _startAb),
        TextButton(
          onPressed: () => _apply(true),
          child: Text('Keep the cuts without comparing', style: TextStyle(color: on)),
        ),
      ] else if (r.cuts.isNotEmpty)
        button('Switch the correction off', () => _apply(false)),
      words('On: filtered below 300 Hz. Off: unchanged.', size: 12, colour: _detailIn(context)),
      TextButton(
        onPressed: _begin,
        child: Text('Measure again', style: TextStyle(color: _inkIn(context))),
      ),
    ];
  }

  /// The blind A/B: A and B switch the deck between the music with and without the cuts (which is which is kept on
  /// the deck); picking one reveals it, and the cuts stay on only if it was the corrected one.
  List<Widget> _abRows(
    BuildContext context,
    Widget Function(String, {double size, Color? colour}) words,
    Widget Function(String, VoidCallback?) button,
  ) {
    final on = _inkIn(context), wash = _WashInk.washOf(context) ?? scr;
    final picked = _abPicked;
    if (picked != null) {
      return [
        words(picked.kept ? 'Kept: correction on.' : 'Correction off.', size: 17),
        words('Corrected side: ${picked.corrected}.', size: 13, colour: _detailIn(context)),
        if (_result case final r?) ..._shown(context, r, words),
        TextButton(
          onPressed: _begin,
          child: Text('Measure again', style: TextStyle(color: on)),
        ),
      ];
    }
    Widget side(String s) => Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Semantics(
          selected: _abSide == s,
          child: _abSide == s
              ? FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: on,
                    foregroundColor: wash,
                    minimumSize: const Size.fromHeight(72),
                    shape: cornered,
                  ),
                  onPressed: () {},
                  child: Text(
                    s,
                    style: const TextStyle(fontFamily: font, fontSize: 28, fontWeight: FontWeight.w700),
                  ),
                )
              : OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: on,
                    side: BorderSide(color: on, width: 1.2),
                    minimumSize: const Size.fromHeight(72),
                    shape: cornered,
                  ),
                  onPressed: () => _abPlay(s),
                  child: Text(
                    s,
                    style: const TextStyle(fontFamily: font, fontSize: 28, fontWeight: FontWeight.w700),
                  ),
                ),
        ),
      ),
    );
    return [
      const _Heading('Compare by ear'),
      words(
        'Music with steady bass on ${shownName(widget.deck.name)}. Switch between A and B at your seat; '
        'don\'t look at the Deck\'s screen.',
        size: 15,
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 16),
        child: Row(children: [side('A'), side('B')]),
      ),
      if (_abSide != null) ...[
        button('A sounds better', () => _abPick('A')),
        button('B sounds better', () => _abPick('B')),
      ] else
        words('Tap A or B to start.', size: 13, colour: _detailIn(context)),
    ];
  }

  /// The correction the deck keeps: on or off, when it was measured, and its result as it was then (its cuts alone
  /// for one kept before the deck kept results).
  List<Widget> _keptRows(
    BuildContext context,
    RoomCurrent k,
    Widget Function(String, {double size, Color? colour}) words,
    Widget Function(String, VoidCallback?) button,
  ) {
    final on = _inkIn(context);
    final when = k.measured == null ? '' : ' Measured ${_day(k.measured!)}.';
    return [
      words('Room correction is ${k.on ? 'on' : 'off'}.$when', size: 17),
      if (k.result case final r?)
        ..._shown(context, r, words)
      else ...[
        const _Heading('The cuts'),
        for (final c in k.cuts) _cutRow(c),
      ],
      k.on ? button('Switch it off', () => _switch(false)) : button('Switch it on', () => _switch(true)),
      TextButton(
        onPressed: _begin,
        child: Text('Measure again', style: TextStyle(color: on)),
      ),
      TextButton(
        onPressed: _remove,
        child: Text('Remove room correction', style: TextStyle(color: on)),
      ),
    ];
  }

  static const _months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
  static String _day(DateTime d) {
    final now = DateTime.now();
    return '${d.day} ${_months[d.month - 1]}${d.year == now.year ? '' : ' ${d.year}'}';
  }

  Widget _cutRow(RoomCut c) => _Row(
    title: '${c.freq.toStringAsFixed(0)} Hz',
    detail: 'down ${(-c.gain).toStringAsFixed(1)} dB · width Q ${c.q.toStringAsFixed(1)}',
  );

  /// The curves before and after, the summary, the cuts and the room report.
  List<Widget> _shown(BuildContext context, RoomResult r, Widget Function(String, {double size, Color? colour}) words) {
    final on = _inkIn(context);
    final flat = r.flatness;
    final mean = flat.isEmpty
        ? null
        : (
            before: flat.map((f) => f.before).reduce((a, b) => a + b) / flat.length,
            after: flat.map((f) => f.after).reduce((a, b) => a + b) / flat.length,
          );
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 16, 4),
        child: Semantics(
          label: 'The bass at your seat before and after the cuts',
          child: SizedBox(
            height: 200,
            width: double.infinity,
            child: CustomPaint(
              painter: _RoomCurves(
                r,
                ink: on,
                soft: _detailIn(context),
                text: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.5),
              ),
            ),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Row(
          children: [
            Container(width: 14, height: 2, color: _detailIn(context)),
            const SizedBox(width: 6),
            Text('Now', style: TextStyles.label.copyWith(color: _detailIn(context))),
            const SizedBox(width: 16),
            Container(width: 14, height: 3, color: on),
            const SizedBox(width: 6),
            Text(
              r.seatAfter != null ? 'With the cuts, measured' : 'With the cuts',
              style: TextStyles.label.copyWith(color: on),
            ),
          ],
        ),
      ),
      if (r.lowHz case final low? when low > 20.5)
        words(
          'Corrected from ${low.toStringAsFixed(0)} Hz: below that this phone\'s microphone isn\'t trusted.',
          size: 13,
          colour: _detailIn(context),
        ),
      if (r.seatFlatness case final f?) words('Measured at your seat with the cuts: ${_flatter(f)}.', size: 15),
      if (r.cuts.isEmpty)
        words('Bass is already even. Nothing to cut.')
      else ...[
        words(
          '${r.cuts.length} peak${r.cuts.length == 1 ? '' : 's'} to cut${mean == null ? '' : ': ${_flatter(mean)}'}.',
        ),
        const _Heading('The cuts'),
        for (final c in r.cuts) _cutRow(c),
      ],
      if (r.sentences.isNotEmpty) ...[const _Heading('Your room'), for (final t in r.sentences) words(t, size: 13)],
    ];
  }

  static String _flatter(({double before, double after}) m) =>
      '${m.before.toStringAsFixed(1)} → ${m.after.toStringAsFixed(1)} dB from flat';
}

/// The curves, 20 Hz to 2 kHz on a log scale, ±15 dB around the speakers' own level: before thin and soft, after
/// in ink, the 300 Hz limit marked.
class _RoomCurves extends CustomPainter {
  _RoomCurves(this.r, {required this.ink, required this.soft, this.text = TextScaler.noScaling});
  final RoomResult r;
  final Color ink, soft;
  final TextScaler text; // the labels grow with the text size, to 1.5x

  static const lo = 20.0, hi = 2000.0, range = 15.0;

  @override
  void paint(Canvas canvas, Size size) {
    final left = text.scale(34), bottom = text.scale(11) + 7;
    final w = size.width - left, h = size.height - bottom;
    double x(double f) => left + w * (math.log(f / lo) / math.log(hi / lo));
    double y(double db) => h / 2 - (db.clamp(-range, range) / range) * (h / 2);
    final grid = Paint()
      ..color = soft.withValues(alpha: 0.3)
      ..strokeWidth = 1;
    void label(String t, Offset at, {bool right = false}) {
      // 11 pt, the floor for a label (HIG)
      final tp = TextPainter(
        text: TextSpan(
          text: t,
          style: TextStyles.label.copyWith(color: soft, fontSize: 11),
        ),
        textScaler: text,
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, right ? at - Offset(tp.width, tp.height / 2) : at);
    }

    for (final db in [-10.0, 0.0, 10.0]) {
      canvas.drawLine(Offset(left, y(db)), Offset(size.width, y(db)), grid);
      label(db == 0 ? '0 dB' : '${db > 0 ? '+' : ''}${db.toStringAsFixed(0)}', Offset(left - 4, y(db)), right: true);
    }
    for (final (f, t) in [(30.0, '30'), (100.0, '100'), (300.0, '300 Hz'), (1000.0, '1k')]) {
      canvas.drawLine(Offset(x(f), 0), Offset(x(f), h), grid..strokeWidth = f == 300 ? 1.5 : 1);
      label(t, Offset(x(f) + 2, h + 3));
    }
    Path curve(List<double> v) {
      final p = Path();
      var started = false;
      for (var i = 0; i < r.freqs.length && i < v.length; i++) {
        final f = r.freqs[i];
        if (f < lo || f > hi) continue;
        final o = Offset(x(f), y(v[i]));
        started ? p.lineTo(o.dx, o.dy) : p.moveTo(o.dx, o.dy);
        started = true;
      }
      return p;
    }

    final seat = r.seatBefore != null && r.seatAfter != null;
    canvas.drawPath(
      curve(seat ? r.seatBefore! : r.before),
      Paint()
        ..color = soft
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
    canvas.drawPath(
      curve(seat ? r.seatAfter! : r.after),
      Paint()
        ..color = ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_RoomCurves old) => old.r != r || old.ink != ink || old.soft != soft || old.text != text;
}
