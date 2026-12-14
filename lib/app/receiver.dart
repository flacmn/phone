/// Receiving from flacmn on a computer: computers running flacmn nearby, the one connected to, the albums it offers,
/// and the copying of them into On My iPhone › flacmn › From flacmn. One Receiver for the app (`Collection.receiver`),
/// so a copy carries on when the Receive screen is closed, and a paired computer seen on the Wi-Fi is picked up by
/// itself: its albums copied, and the phone kept in step with it (`sync`: albums taken off on the computer, what the
/// phone has, plays and playlists; docs/receive-from-desktop.md, "Keeping the phone in step").
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../library/connections.dart';
import '../library/library.dart';
import '../sync/receive.dart';
import '../sync/send.dart';
import '../sync/stream.dart';
import '../sync/sync.dart';
import 'collection.dart';

const receiveFolder = 'From flacmn';

class Receiver extends ChangeNotifier {
  Receiver(this.c, {this.support});
  final Collection c;
  final String? support;                  // where the app keeps its own files; null for Application Support

  List<Computer> _found = [];             // over Bonjour
  List<Computer> _typed = [];             // added by typing their address (kept in computers.json)
  Computer? connected;
  List<OfferedAlbum> albums = [];
  final have = <String, int>{};           // album id -> bytes on the phone
  bool busy = false;                      // copying
  String? error;
  /// How many Receive screens are open: they say [error] themselves, so no note says it over them.
  int watched = 0;
  SyncClient? _client;
  StreamSubscription<Object?>? _sub;
  bool _stop = false, _disposed = false;
  Timer? _away;                           // reading the players Bonjour hasn't found, after a moment
  // Whether each address answered the last time it was tried ('host:port'), every [probeEvery] while looking
  // (owner, 2026-12-04: "make sure when a deck is disconnected it doesn't still show as on this wifi": Bonjour keeps
  // a deck switched off or pulled from the network for up to its records' life, about an hour, and an address typed
  // in shows whether or not anything is there)
  // (tried again every [probeEvery] by the screens that list them, while they're open)
  final _answers = <String, bool>{};
  bool _probeRunning = false;
  static const probeEvery = Duration(seconds: 10), probeWait = Duration(seconds: 2);
  final _picked = <String>{};             // computers picked up by themselves this session
  ({int bytes, DateTime at})? _start;     // where this copy began, for the time left
  String? downloading;                    // the folder of the album on flacmn deck being downloaded
  ({String dir, String message})? downloadFailed;   // why the last download stopped, shown on its album's page
  double downloaded = 0;                  // how much of it, 0 to 1
  String? sending;                        // the folder of the album being sent to flacmn deck
  double sent = 0;                        // how much of it, 0 to 1
  ({String dir, bool ok, String message})? sendResult;   // how the last send ended, shown on its album's page
  bool _stopSend = false;

  String get into => p.join(c.docs, receiveFolder);

  /// The computer connected to is flacmn deck: its albums are in the library to play, not copied all at once.
  bool get player => connected != null && (c.streamer?.isPlayer(connected!.id) ?? false);
  int get remaining => albums.fold(0, (s, a) => s + a.size - (have[a.id] ?? 0));

  /// The computers to offer: those Bonjour finds, then those added by address (unless Bonjour found it too).
  List<Computer> get computers => [
        ..._found,
        ..._typed.where((t) => !_found.any((f) => f.host == t.host && f.port == t.port)),
      ];

  /// What [computers] has that answered at its address the last time it was tried: the computers and decks on this
  /// Wi-Fi now. One not tried yet isn't in it.
  List<Computer> get onWifi => [for (final k in computers) if (answers(k)) k];

  /// Whether [k] answered at its address the last time it was tried (false when it hasn't been tried yet).
  bool answers(Computer k) => _answers['${k.host}:${k.port}'] ?? false;

  /// Try each computer found or typed in, and each paired deck at its home address: a connection that opens within
  /// [probeWait] is one that's there.
  Future<void> probe() async {
    if (_probeRunning || _disposed) return;
    _probeRunning = true;
    try {
      final all = {
        for (final k in [...computers, ...?c.streamer?.players]) if (k.host.isNotEmpty) '${k.host}:${k.port}': k,
      };
      final results = await Future.wait([
        for (final e in all.entries)
          Socket.connect(e.value.host, e.value.port, timeout: probeWait).then((sock) {
            sock.destroy();
            return MapEntry(e.key, true);
          }, onError: (Object _) => MapEntry(e.key, false)),
      ]);
      var changed = false;
      for (final r in results) {
        if (_answers[r.key] != r.value) changed = true;
        _answers[r.key] = r.value;
      }
      if (changed) _notify();
    } finally {
      _probeRunning = false;
    }
  }

  /// "12 min left" while copying, once there's enough to go by.
  String? get timeLeft {
    final s = _start;
    if (!busy || s == null) return null;
    final done = albums.fold(0, (n, a) => n + (have[a.id] ?? 0)) - s.bytes;
    final secs = DateTime.now().difference(s.at).inMilliseconds / 1000;
    if (done <= 0 || secs < 3) return null;
    final left = remaining / (done / secs);
    return left < 60 ? '<1 min left' : '${(left / 60).ceil()} min left';
  }

  Future<String> _supportDir() async => support ?? (await getApplicationSupportDirectory()).path;

  Future<TypedComputers> _typedFile() async => TypedComputers(p.join(await _supportDir(), 'computers.json'));

  void look() {
    // players not seen on this Wi-Fi (away from home, or Bonjour kept quiet): their albums read the other way
    if (c.streamer?.players.isNotEmpty ?? false) {
      _away?.cancel();
      _away = Timer(const Duration(seconds: 5), () {
        for (final k in [...?c.streamer?.players]) {
          if (_picked.add(k.id)) unawaited(readPlayer(k));
        }
      });
    }
    _typedFile().then((t) {
      _typed = t.read();
      _notify();
      unawaited(probe());
    });
    unawaited(_readPaired());
    _sub ??= c.audio.computers().listen((list) {
      _found = [for (final m in list) Computer.fromMap(m)]..sort((a, b) => a.name.compareTo(b.name));
      for (final k in _found) {
        c.streamer?.seen(k);              // a player's address may have changed
      }
      _notify();
      unawaited(probe());                 // shown once it answers, not on Bonjour's word alone
      _pickUp();
    }, onError: (Object e) {
      error = 'Couldn\'t look for computers: ${reasonOf(e)}';
      _notify();
    });
  }

  /// A computer this phone is paired with, seen on the Wi-Fi: connect, keep in step, and copy what it offers. Once a
  /// session per computer; the Receive screen does it again by hand. A flacmn deck only has its albums read again.
  Future<void> _pickUp() async {
    if (c.docs.isEmpty) return;
    for (final k in computers) {
      if (_picked.contains(k.id) || !(c.streamer?.isPlayer(k.id) ?? false) || !await isPaired(k)) continue;
      _picked.add(k.id);
      unawaited(readPlayer(k));
    }
    if (connected != null || busy) return;
    for (final k in computers) {
      if (_picked.contains(k.id) || !await isPaired(k)) continue;
      _picked.add(k.id);
      try {
        await connect(k);
        if (remaining > 0 && !player) await receiveAll();
      } on SyncException {
        // not reachable now, or asks for a code again: the Receive screen shows it when opened
      }
      return;
    }
  }

  /// How often a paired computer is asked whether it has sent anything new, while the app is open (owner,
  /// 2026-12-09: "Don't add a receive from phone button just send it automatically"): what's sent from Send Music ›
  /// Phone on the computer arrives by itself. Timers don't run while iOS has the app suspended.
  static var autoEvery = const Duration(seconds: 15);
  Timer? _auto;
  bool _autoRunning = false;

  /// Start asking every [autoEvery] (from [Collection.start]).
  void startAuto() => _auto ??= Timer.periodic(autoEvery, (_) => unawaited(autoReceive()));

  /// Take what a paired computer offers now: connected, it's asked again and anything new is copied; not connected,
  /// a paired computer that answers on this Wi-Fi is connected to (as [_pickUp] does once a session). Quiet: a
  /// computer that isn't there isn't said.
  Future<void> autoReceive() async {
    if (_autoRunning || _disposed || busy || _receiving || getting != null || c.docs.isEmpty) return;
    _autoRunning = true;
    try {
      if (connected != null) {
        if (player) return;               // a Deck's albums are streamed, not copied
        // a computer that didn't answer isn't copied from: the copy would fail, and say so (owner, 2026-12-09)
        if (!await refresh(quiet: true)) return;
        if (error == null && connected != null && remaining > 0 && !busy) await receiveAll();
        return;
      }
      await probe();
      for (final k in onWifi) {
        if ((c.streamer?.playerFor(k) != null) || !await isPaired(k)) continue;
        _picked.add(k.id);
        try {
          await connect(k);
          if (remaining > 0 && !player) await receiveAll();
        } on SyncException {
          error = null;                   // not now: the Receive screen says why when it's opened
          _notify();
        }
        return;
      }
    } finally {
      _autoRunning = false;
    }
  }

  Future<Pairings> _pairings() async => Pairings(p.join(await _supportDir(), 'pairings.json'));

  Future<bool> isPaired(Computer k) async => (await _pairings()).token(k.id) != null;

  /// The token from pairing with [k], or null: room tuning on flacmn deck uses the deck's own pairing.
  Future<String?> tokenFor(Computer k) async => (await _pairings()).token(k.id);

  /// Connect to [k], pairing first with [code] when given, then keep the phone in step with it. Throws
  /// [SyncException] (with unpaired set when a code is needed).
  Future<void> connect(Computer k, {String? code}) async {
    error = null;
    final pairings = await _pairings();
    _client?.close();
    final client = _client = SyncClient(k, token: pairings.token(k.id));
    try {
      if (code != null) {
        final token = await client.pair(code, await c.audio.deviceName());
        pairings.save(k.id, token);
        // the computer's own id: the same computer found over Bonjour is then paired too
        if (client.pairedId != null && client.pairedId != k.id) pairings.save(client.pairedId!, token);
        if (k.typed && client.pairedName != null) k = Computer.typed(k.host, k.port, name: client.pairedName);
      }
      albums = await client.albums();
      _customTags(client);
      // flacmn deck: its albums join the library, and it's kept even with none (its drive out), to send albums to;
      // told from a computer by what its /phone/info says, not by its albums
      final info = await client.info() ?? client.pairedInfo;    // desktop flacmn has none: null
      if (isDeckInfo(info) || albums.any((a) => a.tracks.isNotEmpty)) {
        c.streamer?.remember(k, albums, deck: true);
        c.streamer?.learn(k.id, info);    // and how to reach it from outside, and whether it takes albums
        unawaited(c.rescan());
      }
    } on SyncException catch (e) {
      if (e.unpaired) pairings.save(k.id, null);
      rethrow;
    } on Exception {
      throw SyncException(unreachable(k));
    }
    if (connected?.id != k.id) {
      library = null;                     // another computer's library
      libraryOlder = false;
      _covers.clear();
    }
    connected = k;
    unawaited(_readPaired());
    if (k.typed) {
      (await _typedFile()).save(k);
      _typed = (await _typedFile()).read();
    }
    _counted();
    await sync();
  }

  /// Forget a computer: its pairing (the next connect asks for a code) and, if it was added by address, the address.
  /// A flacmn deck's albums leave the library and the songs kept for streaming are deleted (albums downloaded from it
  /// stay: they're the phone's own).
  ///
  /// Owner, 2026-11-09: "can't remove flacmn player from connected devices". A deck found over Bonjour stayed in the
  /// list after Forget (it's still on the Wi-Fi), looking as if nothing happened; one kept under another id (found by
  /// its address, then over Bonjour) kept its albums; a read of its albums under way put it back once it answered;
  /// and a deck connected to on Receive, or not on this Wi-Fi, had no Forget at all.
  Future<void> forget(Computer k) async {
    final pairings = await _pairings(), player = c.streamer?.playerFor(k);
    if (player != null) {
      // the player is told first, so this phone's token stops working there too (flacmn-pi `DELETE /phone/pair`);
      // one out of reach is forgotten here all the same
      try {
        await c.streamer!.reach(player.id, (client) => client.unpair()).timeout(const Duration(seconds: 8));
      } on Object {
        // not reachable: its pairing stays on the player until it's unpaired there (Phones paired, or --unpair)
      }
    }
    final tokens = {pairings.token(k.id), if (player != null) pairings.token(player.id)}.nonNulls.toList();
    (await _typedFile()).forget(k);
    pairings.save(k.id, null);
    if (player != null) pairings.save(player.id, null);
    for (final t in tokens) {
      pairings.forgetToken(t);            // also kept under the computer's own id, from its pairing answer
    }
    _typed = (await _typedFile()).read();
    final ids = {k.id, ?player?.id};
    if (connected != null && ids.contains(connected!.id)) {
      _client?.close();
      _client = null;
      connected = null;
      albums = [];
      library = null;
      have.clear();
      error = null;
    }
    if (player != null) {
      await c.deckForgotten(player.id);   // playing on it: back to this phone first
      c.streamer!.forget(player.id);
      await c.rescan();
    }
    await _readPaired();
  }

  final _paired = <String>{};             // the ids paired with, as last read

  /// Whether this phone is paired with [k] (or added it by address): it can be forgotten.
  bool paired(Computer k) => k.typed || _paired.contains(k.id) || c.streamer?.playerFor(k) != null;

  Future<void> _readPaired() async {
    final ids = (await _pairings()).ids;
    _paired
      ..clear()
      ..addAll(ids);
    _notify();
  }

  /// The paired flacmn deck that can be used as a remote now (its info has `remote`): found over Bonjour on this
  /// Wi-Fi, or reached at its home address this session. Null when there's none: Home shows no flacmn deck row.
  Computer? get remoteDeck {
    final s = c.streamer;
    if (s == null) return null;
    for (final k in s.players) {
      if (!s.hasRemote(k.id)) continue;
      // there now: it answers at its address, not only found once this session or still in Bonjour's records
      final there = answers(k) || _found.any((f) => s.playerFor(f)?.id == k.id && answers(f));
      if (there && (s.reachedAtHome(k.id) || _found.any((f) => s.playerFor(f)?.id == k.id))) return k;
    }
    return null;
  }

  /// Read every flacmn deck's albums again (the app coming back to the front, a pull to refresh): albums added to
  /// its drive since show up.
  Future<void> readPlayers() async {
    await Future.wait([for (final k in [...?c.streamer?.players]) readPlayer(k)]);
  }

  /// Read a paired flacmn deck's albums again (it may have new ones), and what it says about reaching it from
  /// outside, at home or away, without connecting this screen to it.
  Future<void> readPlayer(Computer k) async {
    final s = c.streamer;
    if (s == null) return;
    try {
      final (albums, info) = await s.reach(k.id, (client) async => (await client.albums(), await client.info()));
      if (!s.isPlayer(k.id)) return;      // forgotten while it was read
      final known = s.players.firstWhere((x) => x.id == k.id, orElse: () => k);
      s.remember(known, albums, deck: true);
      s.learn(k.id, info);
      await c.rescan();
      await syncPlayer(k.id);
    } on Exception {
      // not reachable now: its albums as last read stay in the library, shown out of reach ([Collection.outOfReach])
      _notify();
    }
  }

  /// Keep a player (flacmn deck, or a flacmn server on an always-on computer) in step with the phone, as a computer
  /// is ([sync]): the plays of songs streamed from it since last time, then the playlists of its songs both ways
  /// (flacmn-pi `phonesync.py`, the same calls as docs/receive-from-desktop.md). An older player without them is left
  /// as it is.
  Future<void> syncPlayer(String id) async {
    final s = c.streamer;
    if (s == null || !s.isPlayer(id)) return;
    final root = s.rootOf(id), key = 'stream:$id';
    try {
      final marks = SyncMarks(p.join(await _supportDir(), 'synced.json'));
      final sent = playsSince(c.history, root, marks.plays(key));
      if (sent.plays.isNotEmpty && await s.reach(id, (client) => client.plays(sent.plays)) != null) {
        marks.setPlays(key, sent.newest);
      }
      final theirs = await s.reach(id, (client) => client.playlists(playlistsToSend(c.playlists, c.deletedPlaylists, root, key)));
      if (theirs != null) {
        applyPlaylists(c.playlists, theirs, root, key);
        c.deletedPlaylists.removeWhere((d) => d.computer == key);
        c.savePlaylistsNow();
      }
    } on Exception {
      // next time it's reached
    }
  }

  /// The phones paired with player [id], this one marked; null when it can't be reached or is older.
  Future<List<PairedPhone>?> phonesOn(String id) async {
    final s = c.streamer;
    if (s == null) return null;
    try {
      return await s.reach(id, (client) => client.phones());
    } on Exception {
      return null;
    }
  }

  /// Unpair a lost phone from player [id]. Whether the player did.
  Future<bool> unpairPhone(String id, String phone) async {
    final s = c.streamer;
    if (s == null) return false;
    try {
      return await s.reach(id, (client) => client.unpair(phone));
    } on Exception {
      return false;
    }
  }

  /// Download an album on flacmn deck into From flacmn (its page's Download), so it plays without the player. Its
  /// songs already streamed are copied from the cache; once it's here the library shows it in place of the player's.
  Future<void> download(Album a) async {
    final s = c.streamer, src = s?.source(a.dir), rel = src == null ? null : safeRelative(src.album.dir);
    if (s == null || src == null || rel == null || downloading != null || c.docs.isEmpty) return;
    downloading = a.dir;
    downloaded = 0;
    downloadFailed = null;
    _notify();
    await c.audio.keepAwake(true);
    try {
      await s.copyCached(a.dir, p.join(into, rel));
      // the way streaming reaches the player (at home, else from outside, the way that worked last first): its
      // home address alone failed whenever the songs were coming the other way
      await s.reach(src.computer.id, (client) => client.download(src.album, into, cancelled: () => _disposed,
          progress: (done, total) {
            downloaded = total == 0 ? 1 : done / total;
            _notify();
          }), stopped: () => _disposed);
    } on SyncException catch (e) {
      if (!_disposed && !e.stopped) downloadFailed = (dir: a.dir, message: e.message);
    } on Exception catch (e) {
      if (!_disposed) downloadFailed = (dir: a.dir, message: 'Download stopped: ${reasonOf(e)}');
    } finally {
      downloading = null;
      await c.audio.keepAwake(false);
      _notify();
      await c.rescan();
    }
  }

  /// The paired flacmn decks that take albums onto their SD card (their info has `receive`), as they last said.
  List<Computer> get decksTakingAlbums => [
        for (final k in [...?c.streamer?.players])
          if (c.streamer!.receives(k.id)) k,
      ];

  /// Send album [a], on the phone, to flacmn deck [deck]'s SD card (flacmn-pi docs/receive-albums.md): its files one
  /// at a time, those the deck has already skipped, then "done", so the deck reads it in. At home only. Progress in
  /// [sent], and how it ended in [sendResult], for its album's page.
  Future<void> sendToDeck(Album a, Computer deck) async {
    if (sending != null || a.player.isNotEmpty) return;
    sending = a.dir;
    sent = 0;
    sendResult = null;
    _stopSend = false;
    _notify();
    await c.audio.keepAwake(true);
    final client = SyncClient(deck, token: (await _pairings()).token(deck.id), http: c.streamer?.http?.call(),
        connect: const Duration(seconds: 5));
    try {
      if (c.streamer?.offers(deck.id, a.artist, a.title) ?? false) {
        throw SyncException('${shownName(deck.name)} has ${a.title} already.');
      }
      final info = await client.info();
      final receive = info?['receive'];
      if (receive is! Map) throw SyncException('${shownName(deck.name)} doesn\'t take albums yet: it needs updating.');
      final files = albumFiles(a.dir, [for (final t in a.tracks) t.path]);
      final size = files.fold(0, (n, f) => n + f.$2.lengthSync());
      final free = (receive['free'] as num?)?.toInt();
      if (free != null && size > free) {
        throw SyncException('Not enough room on ${shownName(deck.name)}: ${(free / 1e9).toStringAsFixed(1)} GB free, '
            '${(size / 1e9).toStringAsFixed(1)} GB to send.');
      }
      await sendAlbum(client, deckAlbum(a.artist, a.title), files, cancelled: () => _stopSend || _disposed,
          progress: (done, total) {
            sent = total == 0 ? 1 : done / total;
            _notify();
          });
      sendResult = (dir: a.dir, ok: true, message: 'Sent to ${shownName(deck.name)}');
      unawaited(readPlayer(deck));        // the deck lists it now
    } on SyncException catch (e) {
      if (!e.stopped && !_disposed) sendResult = (dir: a.dir, ok: false, message: e.message);
    } on Exception {
      if (!_disposed) {
        sendResult = (dir: a.dir, ok: false, message: 'Couldn\'t reach ${shownName(deck.name)}. Sending needs the Deck\'s Wi-Fi.');
      }
    } finally {
      client.close();
      sending = null;
      await c.audio.keepAwake(false);
      _notify();
    }
  }

  void stopSending() => _stopSend = true;

  /// Ask the connected computer again what it offers (albums picked there after the phone connected). A lost pairing
  /// goes back to the list of computers, so tapping it asks for a new code.
  /// [quiet] (the app back at the front, the check for new albums): a computer that doesn't answer isn't said; the
  /// Receive screen says it when it's opened (owner, 2026-12-09: "Couldn't reach deck popping up periodically").
  /// Returns whether the computer answered.
  Future<bool> refresh({bool quiet = false}) async {
    final client = _client;
    if (client == null || busy) return false;
    final was = error;
    error = null;
    try {
      albums = await client.albums();
      _customTags(client);
      if (c.streamer?.isPlayer(client.computer.id) ?? false) {
        c.streamer!.remember(client.computer, albums, deck: true);
        unawaited(c.rescan());
      }
    } on SyncException catch (e) {
      error = quiet && !e.unpaired ? was : e.message;
      if (e.unpaired) {
        (await _pairings()).save(client.computer.id, null);
        connected = null;
      }
      quiet ? _notify() : _counted();
      return false;
    } on Exception {
      error = quiet ? was : unreachable(client.computer);
      quiet ? _notify() : _counted();
      return false;
    }
    _counted();
    // and keep in step: likes, plays and playlists made since the last copy went nowhere until the next receive
    // (a tester, release 2026-12 test, T1)
    if (error == null && connected != null && !busy) await sync();
    return true;
  }

  /// The computer's custom tag categories, and each album here's choices, kept as they are there now: a tag chosen
  /// in Edit tags on the computer reaches the phone without the album being sent again (owner, 2026-12-09).
  void _customTags(SyncClient client) {
    final tags = client.customTags;
    if (tags == null || c.docs.isEmpty) return;
    for (final a in albums) {
      if (SyncClient.present(a, into) >= a.size && a.size > 0) SyncClient.labelled(a, into);
    }
    c.learnCustomTags(tags);
  }

  void _counted() {
    have
      ..clear()
      ..addAll({for (final a in albums) a.id: SyncClient.present(a, into)});
    _notify();
  }

  /// A copy cut off rather than stopped (the app left: iOS gives it about 30 s), picked up again by [resume].
  bool cut = false;

  /// The app is back at the front: a copy that was cut off carries on where it stopped (its `.part` files resume with
  /// Range), as its words said it would (audit 2026-12-03: "resumes next time", and it didn't, that session).
  Future<void> resume() async {
    if (!cut || busy || _receiving || _client == null || connected == null) return;
    cut = false;
    error = null;
    await receiveAll();
  }

  Future<void> receiveAll() async {
    final client = _client;
    if (client == null || busy || _receiving) return;
    if (c.docs.isEmpty) {                 // the folders haven't been read yet
      error = 'Library still loading. Try again.';
      return _notify();
    }
    _receiving = true;                    // from here: a second call while the list is read would copy alongside
    try {
      await _receiveAll(client);
    } finally {
      _receiving = false;
    }
  }

  bool _receiving = false;

  Future<void> _receiveAll(SyncClient client) async {
    await refresh();                      // the latest list: albums may have been picked since connecting
    if (connected == null || error != null) return;
    busy = true;
    _stop = false;
    _start = (bytes: albums.fold(0, (n, a) => n + (have[a.id] ?? 0)), at: DateTime.now());
    cut = false;
    _notify();
    await c.audio.keepAwake(true);
    await c.holdBackground('receive', true);   // leaving the app mid-copy: iOS's ~30 s to finish, or to cut cleanly
    try {
      // on iOS every file still to come goes to the background downloader first, so the whole copy carries on with
      // the app suspended; the albums are then waited for one by one as before
      if (SyncClient.background case final bg?) {
        await bg.queue([for (final a in albums) if ((have[a.id] ?? 0) < a.size) ...client.jobs(a, into)],
            label: client.computer.name);
      }
      for (final a in albums) {
        if ((have[a.id] ?? 0) >= a.size) {
          SyncClient.labelled(a, into);   // here already: the computer may know more about it since
          continue;
        }
        await client.download(a, into, cancelled: () => _stop || _disposed, progress: (done, _) {
          have[a.id] = done;
          _notify();
        });
      }
    } on SyncException catch (e) {
      if (!_disposed) error = e.message;
      cut = !e.stopped && !e.unpaired;
      if (!cut) await SyncClient.background?.cancelAll();   // stopped: nothing goes on behind
    } on Exception catch (e) {
      if (!_disposed) error = 'Cut off: ${reasonOf(e)}. Resumes when flacmn is open.';
      cut = true;
    } finally {
      busy = false;
      _start = null;
      await c.audio.keepAwake(false);
      await c.holdBackground('receive', false);
      _notify();
      await c.rescan();                   // show what arrived, even after a stop
    }
    if (!_disposed) await sync();
  }

  /// Keep the phone in step with the connected computer: take off the albums it says to, tell it what From flacmn
  /// holds, send the plays since last time, and swap playlists. A computer without these parts of the protocol is
  /// left as it is.
  Future<void> sync() async {
    final client = _client, k = connected;
    if (client == null || k == null || c.docs.isEmpty) return;
    final computer = k.typed ? (client.pairedId ?? k.id) : k.id;
    try {
      if (removeAlbums(into, client.removals) > 0) {
        client.removals = [];
        unawaited(c.rescan());
        _counted();
      }
      final marks = SyncMarks(p.join(await _supportDir(), 'synced.json'));
      await client.have(heldAlbums(into), removed: marks.removed());
      if (c.streamer?.playerFor(k) case final pl?) {
        // a player's plays and playlists are of its streamed songs, not From flacmn's: [syncPlayer]
        await syncPlayer(pl.id);
        _notify();
        return;
      }
      final sent = playsSince(c.history, into, marks.plays(computer));
      if (sent.plays.isNotEmpty && await client.plays(sent.plays) != null) marks.setPlays(computer, sent.newest);
      final theirs = await client.playlists(playlistsToSend(c.playlists, c.deletedPlaylists, into, computer));
      if (theirs != null) {
        applyPlaylists(c.playlists, theirs, into, computer);
        c.deletedPlaylists.removeWhere((d) => d.computer == computer);
        c.savePlaylistsNow();
      }
      await _matrix(client);
    } on SyncException catch (e) {
      error = e.message;
    } on Exception catch (e) {
      error = 'Sync with ${shownName(k.name)} failed: ${reasonOf(e)}';
    }
    _notify();
  }

  /// The computer's listening matrix (Connections), when it has a newer one than the phone's.
  Future<void> _matrix(SyncClient client) async {
    final file = p.join(await _supportDir(), matrixFile), tag = File('$file.etag');
    final got = await client.matrix(etag: tag.existsSync() ? tag.readAsStringSync() : null);
    final m = got == null ? null : Matrix.parse(got.body);
    if (got == null || m == null) return;
    File(file).writeAsBytesSync(got.body);
    tag.writeAsStringSync(got.etag);
    c.matrix = m;
  }

  void stop() => _stop = true;

  // ---- choosing albums on the phone (docs/receive-from-desktop.md, "Choosing albums on the phone", 2026-12-04)

  /// The connected computer's library as last read ([readLibrary]); null before, or from a computer without it.
  List<LibraryAlbum>? library;
  bool libraryOlder = false;              // the computer answered 404: it needs updating for this
  bool readingLibrary = false;
  /// "Getting 3 albums ready" while the computer converts what was asked for, before the copy starts.
  String? getting;
  final _covers = <String, Future<List<int>?>>{};
  static var wantPoll = const Duration(seconds: 3), wantWait = const Duration(minutes: 30);   // shorter in tests

  /// Whether the connected computer can be asked for albums: desktop flacmn, not a deck.
  bool get canChoose => _client != null && connected != null && !player;

  /// Read the connected computer's library, a page at a time.
  Future<void> readLibrary() async {
    final client = _client;
    if (!canChoose || client == null || readingLibrary) return;
    readingLibrary = true;
    error = null;
    _notify();
    try {
      final got = await client.wholeLibrary();
      libraryOlder = got == null;
      library = got;
    } on SyncException catch (e) {
      error = e.message;
      if (e.unpaired) {
        (await _pairings()).save(client.computer.id, null);
        connected = null;
      }
    } on Exception {
      error = unreachable(client.computer);
    } finally {
      readingLibrary = false;
      _notify();
    }
  }

  /// A library album's small cover from the computer (kept for the session).
  Future<List<int>?> coverOf(LibraryAlbum a) {
    final client = _client, path = a.cover;
    if (client == null || path == null) return Future.value(null);
    return _covers.putIfAbsent(path, () => client.cover(path));
  }

  /// Ask the computer for [ids] of its library, as if picked there (its On my phone, at the size it would choose),
  /// wait while it gets them ready, then copy them as any receive.
  Future<void> want(List<String> ids, {String? what}) async {
    final client = _client, k = connected;
    if (!canChoose || client == null || k == null || ids.isEmpty || busy || getting != null) return;
    error = null;
    getting = 'Getting ${what ?? '${ids.length} albums'} ready on ${shownName(k.name)}';
    _notify();
    try {
      await client.want(ids);
      final until = DateTime.now().add(wantWait);
      while (true) {
        albums = await client.albums();
        _counted();
        if (!client.preparing || DateTime.now().isAfter(until) || _disposed || connected == null) break;
        await Future<void>.delayed(wantPoll);
      }
      library = [
        for (final a in library ?? const <LibraryAlbum>[])
          ids.contains(a.id) ? LibraryAlbum(id: a.id, title: a.title, artist: a.artist, year: a.year,
              quality: a.quality, size: a.size, cover: a.cover, onPhone: true, mixed: a.mixed) : a,
      ];
    } on SyncException catch (e) {
      error = e.message;
    } on Exception {
      error = unreachable(k);
    } finally {
      getting = null;
      _notify();
    }
    if (error == null && !_disposed && remaining > 0) await receiveAll();
  }

  /// Take a received album off the phone (Settings › Storage): its folder in From flacmn is deleted, and the
  /// computers it came from are told, so they don't send it again.
  Future<void> removeFromPhone(String albumDir) async {
    if (!p.isWithin(into, albumDir)) return;           // only the app's own received albums
    final rel = p.split(p.relative(albumDir, from: into)).join('/');
    removeAlbums(into, [rel]);
    SyncMarks(p.join(await _supportDir(), 'synced.json')).addRemoved(rel);
    await c.rescan();
    _counted();
    if (connected != null && !busy) await sync();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _auto?.cancel();
    _away?.cancel();
    _sub?.cancel();
    _client?.close();
    super.dispose();
  }
}

/// What has been sent to each computer: the newest play reported, seconds since 1970; and the albums taken off on the
/// phone, told to every computer for [keepRemoved] (synced.json).
class SyncMarks {
  SyncMarks(this.file);
  final String file;
  static const keepRemoved = Duration(days: 30);

  List<String> removed() {
    final since = DateTime.now().subtract(keepRemoved).millisecondsSinceEpoch ~/ 1000;
    return [
      for (final e in _read()['_removed'] as List? ?? const [])
        if (((e as Map)['at'] as num) >= since) e['dir'] as String,
    ];
  }

  void addRemoved(String dir) {
    final all = _read();
    final since = DateTime.now().subtract(keepRemoved).millisecondsSinceEpoch ~/ 1000;
    all['_removed'] = [
      for (final e in all['_removed'] as List? ?? const [])
        if (((e as Map)['at'] as num) >= since && e['dir'] != dir) e,
      {'dir': dir, 'at': DateTime.now().millisecondsSinceEpoch ~/ 1000},
    ];
    Directory(p.dirname(file)).createSync(recursive: true);
    File(file).writeAsStringSync(jsonEncode(all));
  }

  Map<String, Object?> _read() {
    try {
      return Map<String, Object?>.from(jsonDecode(File(file).readAsStringSync()) as Map);
    } on Object {
      return {};
    }
  }

  int plays(String computer) => ((_read()[computer] as Map?)?['plays'] as num?)?.toInt() ?? 0;

  void setPlays(String computer, int at) {
    final all = _read()..[computer] = {...?(_read()[computer] as Map?), 'plays': at};
    Directory(p.dirname(file)).createSync(recursive: true);
    File(file).writeAsStringSync(jsonEncode(all));
  }
}

/// What to say when a computer doesn't answer: most often the Wi-Fi keeps devices apart (a university or office
/// network), not that flacmn is off.
String unreachable(Computer k) => 'Couldn\'t reach ${k.typed ? k.address : shownName(k.name)}. Open Send Music › Phone in '
    'flacmn on your computer, or use home Wi-Fi or a hotspot.';
