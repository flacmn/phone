part of '../screens.dart';

/// The computers, decks and servers paired with: those on this Wi-Fi or typed in, and any deck paired but not found
/// now. One per address.
List<String> deviceKeys(Computer k) => [k.id, '${k.host.toLowerCase()}:${k.port}'];

List<Computer> pairedDevices(Collection c) {
  final r = c.receiver, s = c.streamer;
  final all = [
    for (final k in [...r.computers, ...?s?.players])
      if (r.paired(k) || s?.playerFor(k) != null) k,
  ];
  // one row per device: one found and typed in, or known to the receiver and the streamer, shares an id or an address
  // (not a name: two decks may both be called Deck)
  List<String> keys(Computer k) => deviceKeys(k);
  final group = List<int>.generate(all.length, (i) => i);
  int root(int i) => group[i] == i ? i : group[i] = root(group[i]);
  final owner = <String, int>{};
  for (var i = 0; i < all.length; i++) {
    for (final key in keys(all[i])) {
      final j = owner[key];
      if (j == null) {
        owner[key] = i;
      } else {
        group[root(i)] = root(j);
      }
    }
  }
  // the row shown: one answering now, then one with a name of its own rather than its typed address
  int rank(Computer k) => (r.answers(k) ? 2 : 0) + (k.id.startsWith('addr:') ? 0 : 1);
  final best = <int, Computer>{};
  for (var i = 0; i < all.length; i++) {
    final g = root(i), had = best[g];
    if (had == null || rank(all[i]) > rank(had)) best[g] = all[i];
  }
  return best.values.toList();
}

/// Devices, one place for them: those paired, then those nearby. A computer opens Connect to
/// computer, a Deck or server its own page; one paired and out of reach offers Retry and Forget.
class DevicesScreen extends StatefulWidget {
  const DevicesScreen({super.key, required this.c});
  final Collection c;

  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  late final r = widget.c.receiver..look();
  // those listed are tried every 10 s while this is open, as Connect to computer's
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

  bool _deck(Computer k) => isDeck(k) || widget.c.streamer?.playerFor(k) != null;

  void _openDevice(Computer k) => _open(context, _deck(k) ? DeckScreen(c: widget.c) : ReceiveScreen(c: widget.c));

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([r, widget.c]),
    builder: (context, _) => _Page(
      c: widget.c,
      title: 'Devices',
      wash: _washColour(widget.c),
      clear: true,
      body: Builder(
        builder: (context) {
          final paired = pairedDevices(widget.c);
          // every address and id a paired device is known by, so it isn't listed again as nearby
          final seen = {
            for (final k in [...r.computers, ...?widget.c.streamer?.players])
              if (r.paired(k) || widget.c.streamer?.playerFor(k) != null) ...deviceKeys(k),
          };
          // nearby: answering now, not paired, one row per address
          final nearby = [
            for (final x in r.onWifi)
              if (!deviceKeys(x).any(seen.contains) && seen.add('${x.host.toLowerCase()}:${x.port}')) x,
          ];
          final on = _WashInk.of(context) ?? ink;
          Widget head(String t) => Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Semantics(
              header: true,
              child: Text(
                t,
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: on),
              ),
            ),
          );
          Widget row(Computer k, {required bool pairedNow}) {
            final up = r.answers(k) || r.connected?.id == k.id;
            final kind = !_deck(k)
                ? 'Computer'
                : k.kind == 'server'
                ? 'Server'
                : 'Deck';
            return _Row(
              leading: SpcIcon(_deck(k) || k.typed ? Glyph.network : Glyph.computer, color: on),
              title: shownName(k.name),
              lines: 2,
              detail: '$kind · ${up ? 'Available' : 'Offline'}',
              trailing: pairedNow && !up
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton(
                          style: TextButton.styleFrom(foregroundColor: on, minimumSize: const Size(44, 44)),
                          onPressed: () => unawaited(r.probe()),
                          child: Text(
                            'Retry',
                            semanticsLabel: 'Retry ${shownName(k.name)}',
                            style: const TextStyle(fontSize: 15, fontFamily: font),
                          ),
                        ),
                        TextButton(
                          style: TextButton.styleFrom(foregroundColor: on, minimumSize: const Size(44, 44)),
                          onPressed: () => _forgetComputer(context, widget.c, k),
                          child: Text(
                            'Forget',
                            semanticsLabel: 'Forget ${shownName(k.name)}',
                            style: const TextStyle(fontSize: 15, fontFamily: font),
                          ),
                        ),
                      ],
                    )
                  : null,
              onTap: () => _openDevice(k),
            );
          }

          return ListView(
            children: [
              head('Paired'),
              if (paired.isEmpty)
                const _Row(title: 'None paired', dim: true)
              else
                for (final k in paired) row(k, pairedNow: true),
              head('Nearby'),
              if (nearby.isEmpty)
                _Row(
                  leading: MnDots(width: 28, colour: on, label: 'Looking'),
                  title: 'Looking…',
                  dim: true,
                )
              else
                for (final k in nearby) row(k, pairedNow: false),
              _Row(
                leading: SpcIcon(Glyph.keyboard, color: on),
                title: 'Enter address…',
                onTap: () => _open(context, ReceiveScreen(c: widget.c, typeAddress: true)),
              ),
            ],
          );
        },
      ),
    ),
  );
}
