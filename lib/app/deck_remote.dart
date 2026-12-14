/// The phone as a remote for flacmn deck at home (owner, 2026-10-22: a minimal remote; 2026-11-19: a row on Home
/// opens it): what the deck is playing, play/pause, previous and next, volume, seek, and Play on flacmn deck from an
/// album or a song. The deck's side is flacmn-pi's `/phone/remote` (its docs/phone-remote.md), which drives the
/// deck's player directly; its screen follows by itself.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../library/library.dart';
import '../sync/receive.dart';
import '../sync/stream.dart';

/// What the deck's player is doing, as `/phone/remote` says.
class DeckState {
  const DeckState({this.state = 'stop', this.album, this.path, this.title = '', this.artist = '',
      this.albumTitle = '', this.elapsed = 0, this.duration = 0, this.volume, this.index = 0, this.queue = const []});
  final String state;               // play, pause or stop
  final String? album;              // the album's id among the deck's (its /phone/albums), null when not one of them
  final String? path;               // the song's path inside the album
  final String title, artist, albumTitle;
  final double elapsed, duration;   // seconds, when it was read
  final int? volume;                // 0 to 100; null: the deck's volume isn't set from its player
  final int index;                  // the song playing's place in [queue]
  final List<({String? album, String? path})> queue;   // the deck's queue, as it names songs (null: not one of its albums)

  bool get playing => state == 'play';
  bool get stopped => state == 'stop';

  factory DeckState.fromJson(Map<String, Object?> j) => DeckState(
        state: '${j['state'] ?? 'stop'}', album: j['album'] as String?, path: j['path'] as String?,
        title: '${j['title'] ?? ''}', artist: '${j['artist'] ?? ''}', albumTitle: '${j['album_title'] ?? ''}',
        elapsed: (j['elapsed'] as num?)?.toDouble() ?? 0, duration: (j['duration'] as num?)?.toDouble() ?? 0,
        volume: (j['volume'] as num?)?.toInt(), index: (j['index'] as num?)?.toInt() ?? 0,
        queue: [
          for (final q in j['queue'] as List? ?? const [])
            (album: (q as Map)['album'] as String?, path: q['path'] as String?),
        ]);
}

class DeckRemote extends ChangeNotifier {
  DeckRemote(this.streamer, this.player);
  final Streamer streamer;
  final String player;                 // the deck's id among the streamer's players

  /// How often the deck is asked what it's doing while it's in use; in between, the place in the song moves on here.
  static const every = Duration(seconds: 1);
  static const _tick = Duration(milliseconds: 250);

  DeckState? state;                    // null until the deck has answered
  DateTime _at = DateTime.now();       // when [state] was read: the place in the song moves on from it
  String? error;                       // why the last call failed, in words
  bool busy = false;                   // a command is on its way
  Timer? _timer;
  int? _volumeTo;                      // the slider's place while it's dragged and sent
  bool _disposed = false;

  /// Where the deck is in its song now, moved on from the last read while it plays.
  double get elapsed {
    final s = state;
    if (s == null) return 0;
    if (!s.playing) return s.elapsed;
    final e = s.elapsed + DateTime.now().difference(_at).inMilliseconds / 1000;
    return s.duration > 0 ? e.clamp(0, s.duration).toDouble() : e;
  }

  int? get volume => _volumeTo ?? state?.volume;

  /// Start asking the deck what it's doing, every second, until [stop]; between its answers the place in the song
  /// moves on four times a second.
  void start() {
    var n = 0;
    _timer ??= Timer.periodic(_tick, (_) {
      if (++n % (every.inMilliseconds ~/ _tick.inMilliseconds) == 0) {
        unawaited(_read());
      } else if (state?.playing ?? false) {
        _notify();
      }
    });
    unawaited(_read());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  bool _reading = false;

  /// One read now, as the timer does (tests).
  @visibleForTesting
  Future<void> readNow() => _read();

  Future<void> _read() async {
    if (_reading || busy) return;
    _reading = true;
    try {
      await _call(null);
    } finally {
      _reading = false;
    }
  }

  /// Reads in a row the deck didn't answer: one is said only from [_failsToSay] (owner, 2026-12-09: "Couldn't reach
  /// deck popping up periodically" while it played on; a new connection a second, one now and then is slow to open).
  int _fails = 0;
  static const _failsToSay = 3;

  Future<void> _call(Map<String, Object?>? command) async {
    final client = streamer.homeClient(player);
    if (client == null) {
      error = 'Deck forgotten.';
      _notify();
      return;
    }
    String? failed;                       // what to say if the deck still doesn't answer
    var unanswered = false;               // no answer at all, or "not answering" (503): may be a moment's hold-up
    try {
      final j = await client.remote(command);
      state = DeckState.fromJson(j);
      _at = DateTime.now();
      error = null;
      _fails = 0;
    } on SyncException catch (e) {
      unanswered = e.status == 503;
      failed = switch (e.status) {
        503 => 'Deck not answering. Try again.',
        404 when command?['do'] == 'album' => 'Not on the Deck any more.',
        404 => 'Update the Deck to use it as a remote.',
        409 => command?['do'] == 'volume' ? 'Volume is fixed on this Deck.' : 'The Deck couldn\'t do that.',
        _ => e.message,
      };
    } on Exception {
      unanswered = true;
      failed = 'Can\'t reach ${shownName(client.computer.name)}: off, or not on this Wi-Fi.';
    } finally {
      client.close();
    }
    if (failed != null) {
      if (!unanswered) {
        error = failed;                   // the deck answered: what it said counts at once
      } else if (command != null) {
        // a command with no answer may still have been done (owner, 2026-12-09: "Couldn't find deck comes up every
        // time I click a new song even though the song starts playing"): the deck is asked what it's doing, and
        // only if that goes unanswered too is it said
        await Future<void>.delayed(const Duration(milliseconds: 500));
        final again = streamer.homeClient(player, connect: const Duration(seconds: 6));
        try {
          if (again != null) {
            state = DeckState.fromJson(await again.remote());
            _at = DateTime.now();
            error = null;
            _fails = 0;
          }
        } on Exception {
          error = failed;
        } finally {
          again?.close();
        }
      } else if (++_fails >= _failsToSay) {
        error = failed;
      }
    }
    _notify();
  }

  Future<void> _do(Map<String, Object?> command) async {
    busy = true;
    _notify();
    try {
      await _call(command);
    } finally {
      busy = false;
      _notify();
    }
  }

  Future<void> toggle() {
    // shown at once; the deck's answer sets it right
    if (state case final s?) {
      state = DeckState(state: s.playing ? 'pause' : 'play', album: s.album, path: s.path, title: s.title,
          artist: s.artist, albumTitle: s.albumTitle, elapsed: elapsed, duration: s.duration, volume: s.volume,
          index: s.index, queue: s.queue);   // the queue kept: without it the app took the deck's queue as emptied
      _at = DateTime.now();
    }
    return _do({'do': 'toggle'});
  }

  /// Play if paused (the deck's own "play": nothing changes if it's already playing). Tune your room's A/B uses it.
  Future<void> resume() => _do({'do': 'play'});

  Future<void> next() => _do({'do': 'next'});
  Future<void> previous() => _do({'do': 'previous'});
  Future<void> seek(double to) => _do({'do': 'seek', 'to': to});
  Future<void> index(int i) => _do({'do': 'index', 'index': i});

  /// Play [songs] on the deck from song [at] (from [position] seconds): the song playing goes on as it is when it's
  /// still song [at] (Play Next, Add to Queue, a reorder).
  Future<void> queue(List<({String album, String path})> songs, int at, {double position = 0}) => _do({
        'do': 'queue', 'at': at, if (position > 1) 'position': position,
        'songs': [for (final x in songs) {'album': x.album, 'path': x.path}],
      });

  /// Set the deck's volume: while the slider moves, at most one call at a time, the latest place sent last.
  Future<void> setVolume(int v) async {
    final sending = _volumeTo != null;
    _volumeTo = v;
    _notify();
    if (sending) return;
    while (true) {
      final want = _volumeTo!;
      await _call({'do': 'volume', 'volume': want});
      if (_volumeTo == want) break;
    }
    _volumeTo = null;
    _notify();
  }

  /// Play [album] on the deck, from [track] if given. False (with [error]) when the deck doesn't have it or can't.
  Future<bool> play(Album album, {Track? track}) async {
    final on = streamer.onPlayer(player, album, track: track);
    if (on == null) {
      error = 'Not on the Deck.';
      _notify();
      return false;
    }
    await _do({'do': 'album', 'album': on.album.id, if (on.path != null) 'path': on.path});
    return error == null;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    stop();
    super.dispose();
  }
}
