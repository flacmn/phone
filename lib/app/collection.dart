/// The app's state: the music folders and the library read from them, the play queue (Up Next), the playlists, what
/// has been played (for the albums ranked by listening), and the scope's samples.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flacmn_audio/flacmn_audio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../audio/scope.dart';
import '../audio/waveform.dart';
import '../library/connections.dart';
import '../library/custom_tags.dart';
import '../library/flac.dart';
import '../library/gain.dart';
import '../library/labels.dart';
import '../library/library.dart';
import '../library/playlists.dart';
import '../library/rules.dart';
import '../sync/background.dart';
import '../sync/receive.dart';
import '../sync/stream.dart';
import 'deck_remote.dart';
import 'receiver.dart';

/// The app's version, as in pubspec.yaml (test/widget_test.dart checks they agree).
const appVersion = '1.0.0+1';

/// Why a folder couldn't be added, in a few plain words (the folder picker's own codes, never the raw exception).
String folderReason(Object e) => switch (e) {
      PlatformException(code: 'denied') => 'not allowed to read it',
      PlatformException(code: 'busy') => 'the picker is already open',
      PlatformException(code: 'bookmark') => 'iOS wouldn\'t keep it',
      PlatformException() => 'the picker failed',
      _ => reasonOf(e),
    };

/// The listening matrix's file in Application Support, as desktop flacmn served it (gzipped JSON; ".etag" beside it).
const matrixFile = 'matrix.json.gz';

/// The sleep timer (2026-12-04): a time ([until]), or the end of the song or the album playing.
enum SleepAt { time, song, album }

class Collection extends ChangeNotifier {
  Collection({FlacmnAudio? audio, this.support, math.Random? random, DateTime Function()? now})
      : audio = audio ?? FlacmnAudio.instance, _random = random ?? math.Random(), now = now ?? DateTime.now;

  final FlacmnAudio audio;
  final String? support;                  // where the app keeps its own files; null for Application Support
  final scope = ScopeBuffer();
  final clock = Stopwatch()..start();     // the scope's time base: samples arrive and frames draw against it

  List<String> folders = [];
  Library library = Library('', []);
  (int, int)? scanning;                   // (albums read, total) while a scan runs
  EngineState engine = const EngineState();
  List<String> queue = [];                // what the engine plays, in order (absolute paths); engine.index is in it
  List<Playlist> playlists = withLiked([]);     // Liked songs always first
  Matrix? matrix;                         // Connections: the listening matrix from desktop flacmn (connections.dart)
  List<DeletedPlaylist> deletedPlaylists = [];   // synced ones deleted here, until the computer has heard
  List<Play> history = [];                // songs played, oldest first

  // ---- play modes (owner, 2026-12-04, reversing 2026-10-21's "intentional listening": shuffle, repeat, a sleep
  // timer and Recently played)

  /// Shuffle is on: the songs after the one playing are in a random order (those put there with Play Next first, in
  /// theirs), and [_order] keeps the order they had, to go back to when it goes off. Kept in queue.json.
  bool shuffle = false;
  List<String>? _order;
  final math.Random _random;

  /// What happens at a song's end: on to the next ([Repeat.off]), round to the first after the last ([Repeat.all]),
  /// the same song again ([Repeat.one]). Kept in queue.json; the engine does it, so a loop is gapless.
  Repeat repeat = Repeat.off;

  /// The queue's index up to which (not including) the songs after the one playing were put there with Play Next:
  /// shuffling leaves them next.
  int _pinnedEnd = 0;

  /// The sleep timer, or null: what it waits for, and for a time, when it ends ([now]'s clock).
  ({SleepAt at, DateTime? until})? sleepTimer;

  /// The clock the sleep timer's time left is read on (a fake one in tests).
  final DateTime Function() now;
  Timer? _deckSleep;                      // on the Deck the engine here isn't playing: a timer here pauses it
  String? error;
  /// Why a song from flacmn deck couldn't play: the deck couldn't be reached. Said in an alert, then cleared
  /// ([dismissDeckUnreachable]).
  String? deckUnreachable;
  String? _engineError;                   // [error] when it came from playback, cleared by the next song that plays

  /// Notes to say over whatever screen is up, where the thing was done (audit 2026-12-03: failures were said only in
  /// Home's row, so a failed play on an album's page looked like nothing happening). Home shows them ([say]).
  Stream<({String text, bool failure})> get notes => _notes.stream;
  final _notes = StreamController<({String text, bool failure})>.broadcast();

  /// Say [text] in a note over the screen that's up; a [failure] is also kept in Home's row ([error]), so on Home
  /// itself it isn't said twice.
  void say(String text, {bool failure = false}) {
    if (!_notes.isClosed) _notes.add((text: text, failure: failure));
  }

  /// Something failed: kept in Home's row and said where it happened.
  void _fail(String why) {
    error = why;
    say(why, failure: true);
  }
  bool swipeHint = false;                 // "Swipe right to queue" is still to be shown (once, until dismissed or used)
  /// How Albums lists them (one of [albumViews]) and how Artists are sorted ([artistSorts]), kept across launches in
  /// browse.txt (owner, 2026-12-04, the feature audit).
  String albumsBy = 'title', artistsBy = 'name';
  static const albumViews = ['title', 'artist', 'year', 'genre', 'added', 'songs'];
  static const artistSorts = ['name', 'albums'];
  String? _browseFile;
  final _subs = <StreamSubscription<Object?>>[];
  String? _playlistFile, _historyFile, _queueFile, _artworkFor, _hintFile;
  String? _counted;                       // the song playing now, once it has counted as played
  bool _restored = false;                 // the queue left last time is back (or something else was played first)
  Duration _queueSaved = Duration.zero;   // when, on [clock]
  AppLifecycleListener? _lifecycle;
  String _docs = '';
  Future<void>? _scan;
  bool _again = false;
  Timer? _cloudTimer;
  int _cloudLast = 0, _cloudWaits = 0;

  /// The app's Documents folder (On My iPhone › flacmn), once the folders are known.
  String get docs => _docs;

  /// Albums streamed from flacmn deck, once the app's folders are known (in the first scan).
  Streamer? get streamer => _streamer;

  /// Settings › Streaming quality: songs fetched from now on come at most this good (those cached stay).
  void setStreamCache(int gb) {
    if (_streamer == null) return;
    _streamer!.capGB = gb;
    notifyListeners();
  }

  void setStreamQuality(StreamQuality q) {
    if (_streamer == null) return;
    _streamer!.quality = q;
    notifyListeners();
    _prefetch();
  }

  /// Settings › Loudness: ReplayGain by album (the default), by song, or off. Kept in `loudness.txt` in Application
  /// Support.
  GainMode get gainMode => _gainMode;
  GainMode _gainMode = GainMode.album;

  /// A new loudness: the song playing takes it at once, from where it is (a short gap), and the queue after it too.
  Future<void> setGainMode(GainMode m) async {
    if (m == _gainMode) return;
    _gainMode = m;
    notifyListeners();
    try {
      final dir = support ?? (await getApplicationSupportDirectory()).path;
      await File(p.join(dir, 'loudness.txt')).writeAsString(m.name);
    } on Exception {
      // not kept this time
    }
    if (_deck != null || _unloaded || queue.isEmpty || _switching > 0) return;
    await audio.setQueue(_engineQueue(), index: engine.index, position: engine.position, play: engine.playing);
  }

  void _loadGainMode(String dir) {
    try {
      final f = File(p.join(dir, 'loudness.txt'));
      if (f.existsSync()) _gainMode = GainMode.parse(f.readAsStringSync());
    } on Exception {
      // the default
    }
  }
  Streamer? _streamer;
  bool _waiting = false;                  // fetching the song to play from flacmn deck
  int _playGen = 0;                       // the newest [play] or [skipTo]; an older one still fetching gives way
  int _fetchGen = 0;                      // the newest [_prefetch]; an older one stops
  String? _readying;                      // the song being fetched to play now: never stopped by fetching ahead
  int? _pendingAt;                        // the queue's song [_readying] is fetched to start
  bool _unloaded = false;                 // the queue is back from last time, but its song wasn't fetched to the engine
  int _playable = 0;                      // the engine has the queue up to here: up to a streamed song not here yet
  bool _stalled = false;                  // the engine ran out at [_playable]; it carries on when the next song arrives
  Timer? _retry;                          // fetching again after a dropped connection
  int _switching = 0;                     // plays on their way to the engine: its reports are about the old queue
  bool _starting = false;                 // a song given to the engine to play, before it has said so itself
  bool _startDry = false;                 // ...one still arriving, which may wait for more before it sounds
  Timer? _tracesChanged;

  /// Told whenever the place in the song moves, as well as on every other change: listened to only by what shows the
  /// place (the scrubber, the playing bar's waveform), so lists don't rebuild four times a second while a song plays.
  Listenable get progress => _progressOrAll ??= Listenable.merge([this, _progress]);
  final _progress = _Ticks();
  Listenable? _progressOrAll;

  /// A song is being fetched from flacmn deck before it can start (also when the next one hasn't arrived in time, or
  /// one playing while it arrives has run ahead of its download).
  bool get waiting => _waiting || _stalled || engine.buffering || (_starting && _startDry);

  /// The play button shows pause: playing, or a song just given to the engine to play (it says so on its next
  /// report), so the button goes from the dots straight to pause, never by play.
  bool get playing => engine.playing || _starting;

  /// A track's album and the track itself, or null when it's no longer in the library. A song streamed from flacmn
  /// player is found in its album received since, too.
  ({Album album, Track track})? entry(String path) {
    final at = library.byUri[path] ?? library.byUri[_twins[path] ?? ''];
    if (at == null) {
      // a streamed song whose album is now on the phone but without this song yet (a download under way or cut
      // off): still the phone's album, so what's playing doesn't drop out of the bar, the wash and the scope marks
      // (owner, 2026-11-10: "downloading an album mid play gets rid of the current playing scope")
      final o = _orphans[path], i = o == null ? null : library.byDir[o.dir];
      return i == null ? null : (album: library.albums[i], track: o!.track);
    }
    final a = library.albums[at.$1];
    return (album: a, track: a.tracks[at.$2]);
  }

  /// Whether [path] is the song playing, also when one of them is a streamed song and the other the phone's own copy
  /// of it (the album downloaded while it played: the queue keeps the streamed path, the album's page the phone's).
  bool isNow(String path) {
    final n = nowPath;
    return n != null && (n == path || _own(n) == _own(path));
  }

  /// The artist [a] is listed under in Artists, with their albums, or null when it's no longer in the library.
  ({String name, List<Album> albums})? artistOf(Album a) {
    if (!identical(_artistsOf, library)) {      // one look-up table per library, not a walk through it per build
      _artistsOf = library;
      _artistAt.clear();
      for (final (k, (_, idx)) in library.artists().indexed) {
        for (final i in idx) {
          _artistAt[library.albums[i].dir] ??= k;
        }
      }
    }
    final k = _artistAt[a.dir];
    if (k == null) return null;
    final (name, idx) = library.artists()[k];
    return (name: name, albums: [for (final i in idx) library.albums[i]]);
  }

  Library? _artistsOf;
  final _artistAt = <String, int>{};      // album folder -> its artist's place in [Library.artists]

  /// [a] as the library has it now (a rescan re-reads albums that changed), or [a] itself once it's gone.
  Album latest(Album a) {
    final i = library.byDir[a.dir] ?? library.byDir[_twinDirs[a.dir] ?? ''];
    return i == null ? a : library.albums[i];
  }

  String? get nowPath => engine.index < queue.length ? queue[engine.index] : null;
  Album? get nowAlbum => nowPath == null ? null : entry(nowPath!)?.album;

  /// The colour Home and the lists are washed in ("#rrggbb", or "" for an album with no cover; null for paper, or
  /// charcoal in dark mode): the album in Now playing, and nothing else. Once the queue has played to its end its last
  /// song stays there, so its album stays the wash until Now playing is emptied (owner, 2026-11-30, as desktop;
  /// the most played album stood in when nothing was queued, from 2026-11-02 until then). It's kept (`wash.txt` in
  /// Application Support), so at a launch the screens open in it at once, before the library has been read again.
  String? get washTrace {
    final a = nowAlbum;
    // the last launch's colour stays until the queue left then is back, and while the album's colour is still to be
    // read from its cover (a streamed album seen for the first time): kept as "", it opened the next launch in purple
    if (_wash != null && (!_restored || (a != null && !_traceKnown(a)))) return _wash;
    if (a == null) {
      // nothing queued: paper, and wash.txt forgotten, so the next launch doesn't open in an old colour
      if (_wash != null && _restored) {
        _wash = null;
        _saveWash();
      }
      return null;
    }
    final t = albumTrace(a.dir, a.trace);             // one chosen on the computer, else its cover's
    if (t != _wash) {
      _wash = t;
      _saveWash();
    }
    return t;
  }

  String? _wash;

  /// Whether [a]'s colour is known: read from its cover in the scan, or for an album on flacmn deck, once its cover
  /// has been fetched ("" then means it has no colourful shade).
  bool _traceKnown(Album a) => a.trace.isNotEmpty || a.player.isEmpty || _streamer?.traceOf(a.dir) != null;

  Future<File> _washFile() async =>
      File(p.join(support ?? (await getApplicationSupportDirectory()).path, 'wash.txt'));

  /// Reads the last wash's colour, before the first frame.
  Future<void> loadWash() async {
    try {
      final f = await _washFile();
      if (await f.exists()) _wash = (await f.readAsString()).trim();
    } on Exception {
      // none kept: paper until the library is read
    }
  }

  Future<void> _saveWash() async {
    try {
      final f = await _washFile();
      if (_wash == null) {
        if (await f.exists()) await f.delete();
        return;
      }
      await f.writeAsString(_wash!);
    } on Exception {
      // not kept this time
    }
  }
  Track? get nowTrack => nowPath == null ? null : entry(nowPath!)?.track;

  /// Receiving from flacmn on a computer: one for the app, so a copy carries on off the Receive screen, and a paired
  /// computer seen on the Wi-Fi is picked up by itself (started after the first scan, in [start]).
  late final Receiver receiver = Receiver(this, support: support);

  /// The remote for the flacmn deck on this Wi-Fi ([Receiver.remoteDeck]), or null when there's none.
  DeckRemote? get deckRemote {
    if (_deck != null) return _deck;      // the deck playing stays, even while Bonjour loses sight of it
    final id = receiver.remoteDeck?.id, s = _streamer;
    if (id == null || s == null) return null;
    if (_deckRemote?.player != id) {
      _deckRemote?.dispose();
      _deckRemote = DeckRemote(s, id);
    }
    return _deckRemote;
  }

  DeckRemote? _deckRemote;

  /// The line under the logo while something is happening to the library, or null.
  String? get status {
    if (scanning case (final n, final total)) return 'Reading $n of $total albums…';
    if (receiver.downloading != null) {
      final a = library.byDir[receiver.downloading!];
      return 'Downloading ${a == null ? 'an album' : library.albums[a].title} · ${(receiver.downloaded * 100).round()}%';
    }
    if (receiver.busy) {
      return ['Receiving from ${receiver.connected == null ? 'your computer' : shownName(receiver.connected!.name)}', ?receiver.timeLeft].join(' · ');
    }
    final n = library.cloud.length;
    if (n == 0) return unplayableNote;
    final songs = n == 1 ? '1 song is' : '$n songs are';
    return _cloudTimer?.isActive ?? false ? '$songs downloading from iCloud…' : '$songs still in iCloud';
  }

  /// Albums left out because this phone can't play any of their songs, said under the logo (one line), or null.
  String? get unplayableNote {
    final n = library.unplayable.length;
    if (n == 0) return null;
    return '${n == 1 ? '1 folder' : '$n folders'} can\'t play here · Why?';
  }

  /// Why, and which: said when the note is tapped.
  String get unplayableWhy {
    final names = [for (final d in library.unplayable.take(6)) p.basename(d)];
    final more = library.unplayable.length > 6 ? ' and ${library.unplayable.length - 6} more' : '';
    return '${names.join('\n')}$more\n\n${Platform.isIOS
        ? 'OGG (an iPhone can\'t play it), damaged or empty. Send OGG from flacmn on your computer: it arrives as AAC.'
        : 'Damaged, empty, or a format this phone can\'t play.'}';
  }

  /// Clear the line under Home's library (tapped away).
  void dismissError() {
    error = _engineError = null;
    receiver.error = null;                // a copy's failure, said in the same row
    notifyListeners();
  }

  void dismissDeckUnreachable() {
    deckUnreachable = null;
    notifyListeners();
  }

  // ---- custom tags (owner, 2026-12-09; custom_tags.dart): the computer's categories, listed in Albums when on

  /// The custom tag categories as the computer last sent them.
  List<CustomTag> customTags = const [];

  /// Whether Albums lists the custom tags (Settings › Custom tags; off until it's switched on).
  bool customTagsOn = false;
  CustomTagsFile? _customFile;

  void _takeCustom(({bool on, List<CustomTag> tags}) r) {
    customTagsOn = r.on;
    customTags = r.tags;
  }

  /// Switch Albums' custom tags on or off; kept.
  void setCustomTagsOn(bool on) {
    customTagsOn = on;
    _customFile?.write(on, customTags);
    if (!on && albumsBy.startsWith('tag:')) albumsBy = 'title';
    notifyListeners();
  }

  /// The categories a computer sent ([SyncClient.customTags]): kept, and Albums' list follows.
  void learnCustomTags(List<CustomTag> tags) {
    final same = tags.length == customTags.length && Iterable.generate(tags.length).every((i) =>
        tags[i].key == customTags[i].key && tags[i].name == customTags[i].name &&
        tags[i].options.join('\n') == customTags[i].options.join('\n'));
    albumLabels.reread();                 // an album's own choices may have changed with them
    if (same) return notifyListeners();
    customTags = List.unmodifiable(tags);
    _customFile?.write(customTagsOn, customTags);
    notifyListeners();
  }

  /// The way Albums lists them now: [albumsBy], unless it's a custom tag that isn't shown (any more).
  String get albumsViewNow => albumsViewOk(albumsBy) ? albumsBy : 'title';

  bool albumsViewOk(String v) =>
      albumViews.contains(v) || (customTagsOn && v.startsWith('tag:') && customTags.any((t) => 'tag:${t.key}' == v));

  /// Albums' views now: the usual ones, then a custom tag's ("tag:BPM") while they're shown.
  List<String> get albumViewsNow => [...albumViews, if (customTagsOn) for (final t in customTags) 'tag:${t.key}'];

  /// Albums listed by [view] (one of [albumViews]), Artists sorted by [sort] (one of [artistSorts]); kept.
  void browse({String? view, String? sort}) {
    if (view != null && (albumViews.contains(view) || view.startsWith('tag:'))) albumsBy = view;
    if (sort != null && artistSorts.contains(sort)) artistsBy = sort;
    if (_browseFile != null) {
      try {
        File(_browseFile!).writeAsStringSync('albums=$albumsBy\nartists=$artistsBy\n');
      } on FileSystemException {
        // back to A to Z next launch
      }
    }
    notifyListeners();
  }

  void _readBrowse(String path) {
    _browseFile = path;
    try {
      for (final line in File(path).readAsLinesSync()) {
        final (k, v) = (line.split('=').first, line.split('=').last.trim());
        if (k == 'albums' && (albumViews.contains(v) || v.startsWith('tag:'))) albumsBy = v;
        if (k == 'artists' && artistSorts.contains(v)) artistsBy = v;
      }
    } on FileSystemException {
      // none yet: A to Z, by name
    }
  }

  /// The swipe hint has been read, or a swipe used: it isn't shown again.
  void doneSwipeHint() {
    if (!swipeHint) return;
    swipeHint = false;
    if (_hintFile != null) {
      try {
        File(_hintFile!).writeAsStringSync('');
      } on FileSystemException {
        // shown again next launch
      }
    }
    notifyListeners();
  }

  /// Whether [a] streams from a Deck or server the last try couldn't reach (audit 2026-12-03: streamed albums looked
  /// playable offline, then each tap waited and failed): its card is faded and says so, and its songs fail at once.
  bool outOfReach(Album a) {
    if (a.player.isEmpty) return false;
    final src = _streamer?.source(a.dir);
    return src != null && _streamer!.isDown(src.computer.id);
  }

  /// The library as the lists show it: without the albums of a Deck or server the last try couldn't reach (owner,
  /// 2026-12-04: "I want the albums on the deck to disappear when I'm not connected"), at home or away. Albums on the
  /// phone always stay, and so does [library] itself: a song from that Deck in the queue, a playlist or the history
  /// is still found ([entry]). One copy per library and set of Decks out of reach, so the lists' orders are worked out
  /// once.
  Library get shown {
    final s = _streamer, lib = library;
    if (s == null) return lib;
    final down = [for (final k in s.players) if (s.isDown(k.id)) k.id]..sort();
    final key = down.join('\u0000');
    if (identical(_shownOf, lib) && _shownKey == key) return _shown!;
    _shownOf = lib;
    _shownKey = key;
    if (down.isEmpty || !lib.albums.any(outOfReach)) return _shown = lib;
    return _shown = Library(lib.root, [for (final a in lib.albums) if (!outOfReach(a)) a],
        changed: lib.changed, cloud: lib.cloud, unplayable: lib.unplayable);
  }

  Library? _shownOf, _shown;
  bool _disposed = false;

  /// While a Deck is out of reach, ask it again every minute, so its albums come back without a pull to refresh.
  void _watchReach() {
    final s = _streamer;
    if (s == null || !s.players.any((k) => s.isDown(k.id))) {
      _reachTimer?.cancel();
      _reachTimer = null;
    } else {
      _reachTimer ??= Timer.periodic(reachEvery, (_) => unawaited(receiver.readPlayers()));
    }
  }

  Timer? _reachTimer;

  /// How often a Deck out of reach is asked again ([shown]).
  static const reachEvery = Duration(minutes: 1);
  String _shownKey = '';

  /// Whether there's a song after this one (Next is greyed out at the end).
  bool get hasNext => engine.index + 1 < queue.length || (repeat == Repeat.all && queue.isNotEmpty && _deck == null);

  /// What plays after the current track.
  List<String> get upNext => queue.sublist(math.min(engine.index + 1, queue.length));

  Future<void> start() async {
    // copies go through iOS's background downloader there, so they carry on with the app suspended (background.dart)
    if (Platform.isIOS && identical(audio, FlacmnAudio.instance)) {
      SyncClient.background ??= BackgroundCopy(PluginCopyPort());
    }
    _subs.add(audio.states.listen((s) {
      if (_deck != null) return;          // playing on flacmn deck: the deck's word counts ([_fromDeck])
      if (_switching > 0) return;         // the engine's word on the old queue, while the new one is on its way
      if (_unloaded) return;              // the engine holds no queue of ours: one left over, or a start called off
      final starting = _starting, error0 = error, plays = history.length, stalled = _stalled;
      _starting = false;                  // its own word on the new song from here
      final was = engine;
      engine = s;
      if (s.error != null) {
        if (s.error != was.error) say(s.error!, failure: true);
        error = _engineError = s.error;
      } else if (s.playing && _engineError != null && error == _engineError) {
        error = _engineError = null;      // a song plays again: the earlier failure is past
      }
      _notePlay(s, was);
      if (s.slept) {                      // the sleep timer ran out: the engine has paused
        sleepTimer = null;
        _deckSleep?.cancel();
      }
      if (s.index < was.index) _pinnedEnd = 0;     // round to the start (repeat), or back: Play Next's songs are past
      if (s.askShuffle case final on?) unawaited(setShuffle(on));       // the lock screen's buttons
      if (s.askRepeat case final r?) unawaited(setRepeat(r));
      if (s.index != was.index && sleepTimer != null && sleepTimer!.at != SleepAt.time) unawaited(_sendSleep());
      if (!s.playing && was.playing && !_unloaded && s.index == _playable - 1 && _playable < queue.length &&
          s.position < 0.5) {
        _stalled = true;                  // the next song is still coming from flacmn deck: it starts when it's here
        _prefetch();
      }
      if (s.index != was.index) _prefetch();
      if (s.index != was.index || s.playing != was.playing ||
          (s.playing && clock.elapsed - _queueSaved > const Duration(seconds: 10))) {
        _saveQueue();
      }
      _updateArtwork();
      // only the place in the song moved (four times a second while playing): just what shows it is told, not every
      // list on the screen ([progress])
      final onlyPlace = !starting && error == error0 && history.length == plays && _stalled == stalled &&
          s.index == was.index && s.playing == was.playing && s.buffering == was.buffering &&
          s.duration == was.duration && s.fileRate == was.fileRate && s.outputRate == was.outputRate &&
          s.error == was.error && !s.slept;
      if (onlyPlace) {
        _progress.tick();
      } else {
        notifyListeners();
      }
    }));
    _subs.add(audio.scope.listen((b) => scope.add(b.samples, b.rate, clock.elapsed)));
    _lifecycle = AppLifecycleListener(  // iOS may end the app any time after hiding it
        onHide: _saveQueue,
        onResume: refresh);               // albums copied in with Files, or added to a player's drive, show up
    await rescan();
    receiver
      ..addListener(notifyListeners)      // Home's line says how a copy is going
      ..look();
    // what the computer sends arrives by itself; not with a stand-in engine (tests call [Receiver.autoReceive])
    if (identical(audio, FlacmnAudio.instance)) receiver.startAuto();
  }

  Future<void> addFolder() async {
    try {
      if (await audio.pickFolder() != null) await rescan();
    } on Exception catch (e) {
      // in words, never the raw exception (owner, 2026-12-01; the audit of 2026-12-03 found "PlatformException(…)")
      _fail('Couldn\'t add the folder: ${folderReason(e)}');
      notifyListeners();
    }
  }

  /// Settings › Remove on a music folder, with Undo (audit 2026-12-03: one tap took a whole library out, and getting
  /// it back meant finding it in Files again): its albums leave the library now, and the folder itself is forgotten
  /// only once the note's Undo is gone ([commit] true), so Undo ([keepFolder]) needs no trip to Files.
  Future<void> leaveFolder(String path) async {
    _leaving.add(path);
    await rescan();
  }

  /// Undo for [leaveFolder].
  Future<void> keepFolder(String path) async {
    if (!_leaving.remove(path)) return;
    await rescan();
  }

  /// The folder left with [leaveFolder] is forgotten for good (its bookmark given up).
  Future<void> forgetFolder(String path) async {
    _leaving.remove(path);
    await audio.forgetFolder(path);
    await rescan();
  }

  final _leaving = <String>{};            // folders removed in Settings, until their Undo is gone

  /// Ask iOS for time to finish in the background (beginBackgroundTask, about 30 s) while anything wants it: a song
  /// fetched from a Deck ('stream'), a copy from a computer ('receive'). One asking to stop doesn't end another's.
  Future<void> holdBackground(String why, bool on) async {
    final was = _holding.isNotEmpty;
    on ? _holding.add(why) : _holding.remove(why);
    if (_holding.isNotEmpty != was) await audio.holdInBackground(_holding.isNotEmpty).catchError((Object _) {});
  }

  final _holding = <String>{};

  /// Read the folders again, and every flacmn deck's albums (pull to refresh, the app back at the front).
  Future<void> refresh() async {
    unawaited(receiver.resume());         // a copy cut off by leaving the app carries on (audit 2026-12-03)
    await rescan();
    if (_streamer?.players.isNotEmpty ?? false) await receiver.readPlayers();
    // a computer still connected: ask it again and keep in step (likes made since, a tester's T1)
    if (receiver.connected != null && !receiver.busy) unawaited(receiver.refresh(quiet: true));
  }

  /// Read the library again from Settings: how many albums it found that weren't there before (owner, 2026-11-10:
  /// "add a message saying 'No new albums found' or the number of new albums found"), kept in [foundNew] to show.
  Future<int> readAgain() async {
    final before = {for (final a in library.albums) a.dir};
    foundNew = null;
    notifyListeners();
    await rescan();
    final n = library.albums.where((a) => !before.contains(a.dir)).length;
    foundNew = n;
    notifyListeners();
    return n;
  }

  /// What the last [readAgain] found, until it's asked again.
  int? foundNew;

  /// Read every folder (each cached on its own), then show them as one library. Asked while a scan runs, that scan
  /// goes round once more, so what changed in the meantime is seen.
  Future<void> rescan() {
    if (_scan != null) {
      _again = true;
      return _scan!;
    }
    _artistImages.clear();                // an artist.jpg added since is found on the next look
    albumLabels.reread();                 // and a received album's labels
    return _scan = () async {
      do {
        _again = false;
        await _scanOnce();
      } while (_again);
    }().whenComplete(() => _scan = null);
  }

  Future<void> _scanOnce() async {
    folders = [for (final f in await audio.folders()) if (!_leaving.contains(f)) f];
    final support = this.support ?? (await getApplicationSupportDirectory()).path;
    final cacheDir = p.join(support, 'library');
    if (_customFile == null) {
      _customFile = CustomTagsFile(p.join(support, 'custom-tags.json'));
      _takeCustom(_customFile!.read());
    }
    if (_browseFile == null) _readBrowse(p.join(support, 'browse.txt'));
    if (_streamer == null) {
      _loadGainMode(support);
      final pairings = Pairings(p.join(support, 'pairings.json'));
      _streamer = Streamer(p.join(support, 'stream'), token: pairings.token)
        ..onBusy = ((on) => holdBackground('stream', on))
        // a Deck out of reach or back: its albums leave the lists or come back ([shown])
        ..onReach = (() => scheduleMicrotask(() {
          if (_disposed) return;
          _watchReach();
          notifyListeners();
        }))
        ..onArriving = ((_) {
          if (_switching == 0) _extend();   // a play on its way gives the engine its own queue
        })
        ..load();
      streamCache = _streamer!.dir;       // before the playlists, queue and history are read
    }
    if (_playlistFile == null && folders.isNotEmpty) {
      _docs = folders.first;              // the app's Documents folder is always first
      _playlistFile = p.join(support, 'playlists.json');
      _queueFile = p.join(support, 'queue.json');
      _historyFile = p.join(support, 'history.json');
      final file = loadPlaylistFile(_playlistFile!, docs: _docs);
      playlists = file.playlists;
      deletedPlaylists = file.deleted;
      history = loadHistory(_historyFile!, docs: _docs);
      swipeHint = !File(p.join(support, 'swipe-hint-seen')).existsSync();
      matrix = Matrix.load(p.join(support, matrixFile));
      _hintFile = p.join(support, 'swipe-hint-seen');
    }
    final parts = <Library>[];
    for (final (i, root) in folders.indexed) {
      // the Documents folder (always first) moves when the app is updated, so its cache is named for what it is
      final name = i == 0 ? 'documents' : sha1.convert(root.codeUnits).toString().substring(0, 12);
      try {
        parts.add(await Library.scan(root, cachePath: p.join(cacheDir, '$name.json'),
            other: _readOther, colour: _colour, trace: _trace, artwork: audio.readArtwork, progress: (n, total) {
          scanning = (n, total);
          notifyListeners();
        }));
      } on Exception catch (e) {
        _fail('Couldn\'t read ${p.basename(root)}: ${reasonOf(e)}');
      }
    }
    scanning = null;
    final local = Library.combine(parts), into = p.join(_docs, receiveFolder);
    final streamed = _withoutTwins(local, _streamer!.albums(), into);
    library = streamed.isEmpty ? local
        : Library('', [...local.albums, ...streamed], changed: local.changed, cloud: local.cloud,
            unplayable: local.unplayable);
    _followCloud();
    notifyListeners();
    if (!_restored) await restoreQueue();
    unawaited(_fillTraces());
  }

  bool _filling = false;

  /// Streamed albums whose colour hasn't been read yet: read from their covers already cached here, so the lists show
  /// them in their colours and not purple; the album playing (or the most played, which Home is washed in) has its
  /// cover fetched for it. One rescan shows the colours read.
  Future<void> _fillTraces() async {
    final s = _streamer;
    if (s == null || _filling) return;
    _filling = true;
    var read = false;
    try {
      for (final a in library.albums) {
        final c = a.cover;
        if (a.player.isEmpty || c == null || s.traceOf(a.dir) != null || !File(c.path).existsSync()) continue;
        final bytes = loadCoverBytes('', c);
        if (bytes == null) continue;
        s.setTrace(a.dir, (await _colours(bytes))?.trace ?? '');
        read = true;
      }
    } finally {
      _filling = false;
    }
    if (read) {
      s.saveTraces();
      await rescan();
    }
    final wash = nowAlbum;
    if (wash != null && !_traceKnown(wash)) unawaited(coverBytes(wash));
  }

  /// flacmn deck's albums, less those the phone has too (owner, 2026-10-29: one copy shown): received from it
  /// (in From flacmn), or another copy with the same artist and title however they're capitalised or accented. A
  /// streamed song still in the queue, a playlist or the history is then found as the phone's copy ([entry]).
  List<Album> _withoutTwins(Library local, List<Album> streamed, String into) {
    String key(Album a) => '${plainName(a.artist)}\u0000${plainName(a.title)}';
    final byName = <String, int>{};
    for (final (i, a) in local.albums.indexed) {
      byName.putIfAbsent(key(a), () => i);
    }
    _twins.clear();
    _twinDirs.clear();
    _orphans.clear();
    final out = <Album>[];
    for (final a in streamed) {
      final li = (_docs.isEmpty ? null : local.byDir[_streamer!.receivedDir(a.dir, into) ?? '']) ?? byName[key(a)];
      if (li == null) {
        out.add(a);
        continue;
      }
      final twin = local.albums[li];
      _twinDirs[a.dir] = twin.dir;
      final byTitle = {for (final t in twin.tracks) plainName(t.title): t.path};
      for (final (k, t) in a.tracks.indexed) {
        final same = _streamer!.receivedAs(t.path, into);
        final match = same != null && local.byUri.containsKey(same) ? same
            : byTitle[plainName(t.title)] ?? (a.tracks.length == twin.tracks.length ? twin.tracks[k].path : null);
        if (match != null) {
          _twins[t.path] = match;
        } else {
          _orphans[t.path] = (dir: twin.dir, track: t);
        }
      }
    }
    return out;
  }

  final _twins = <String, String>{};      // a streamed song -> the phone's own copy of it
  // a streamed song not (yet) in the phone's copy of its album -> that copy's folder, and the song as streamed
  final _orphans = <String, ({String dir, Track track})>{};

  /// The phone's own copy of a streamed song, when it has one (its streamed path kept in a playlist or the history
  /// from before): that's what plays, so the player needn't be reached; any other song as it is.
  String _own(String path) => _twins[path] ?? path;
  final _twinDirs = <String, String>{};   // a streamed album -> the phone's own copy

  /// Songs only in iCloud so far: ask iOS for them and look again every 10 s while they arrive, giving up after
  /// 5 minutes without one arriving (offline, say). The next scan, at launch or after a change, tries again.
  void _followCloud() {
    _cloudTimer?.cancel();
    final n = library.cloud.length;
    _cloudWaits = n == 0 || n < _cloudLast ? 0 : _cloudWaits + 1;
    _cloudLast = n;
    if (n == 0) return;
    audio.download(library.cloud).catchError((Object _) {});
    if (_cloudWaits < 30) _cloudTimer = Timer(const Duration(seconds: 10), rescan);
  }

  // ---- playback

  Future<void> playAlbum(int ai, [int? track]) =>
      play([for (final t in library.albums[ai].tracks) t.path], track);

  /// Replace the queue with [paths] and play from [start] (a song tapped), or from the top (Play) when it's null.
  /// Tracks no longer in the library are left out. With shuffle on, the song tapped plays first and the rest follow
  /// in a random order; Play starts anywhere.
  Future<void> play(List<String> paths, [int? start]) => _play(paths, start);

  /// [play]; [shuffled]: [paths] are already in the order to play (none of them on the Deck, played here instead).
  Future<void> _play(List<String> paths, int? start, {bool shuffled = false}) async {
    bool here(String x) => entry(x) != null;
    var keep = paths.where(here).map(_own).toList();
    if (keep.isEmpty) return;
    var first = math.min(paths.take(start ?? 0).where(here).length, keep.length - 1);
    _pinnedEnd = 0;
    if (shuffle && !shuffled) {
      _order = List.of(keep);
      final lead = start == null ? _random.nextInt(keep.length) : first;
      keep = [keep[lead], ...(List.of(keep)..removeAt(lead))..shuffle(_random)];
      first = 0;
    }
    if (_deck != null) return _playOnDeck(keep, first);
    final gen = ++_playGen, was = (queue: queue, engine: EngineState(index: engine.index, position: engine.position, duration: engine.duration,
        fileRate: engine.fileRate, outputRate: engine.outputRate), unloaded: _unloaded);
    queue = keep;
    engine = EngineState(index: first);   // the song tapped lights up at once, not the old place in the new queue
    notifyListeners();
    _wantOnly(first);
    _pendingAt = first;
    _switching++;
    try {
      final s = _streamer;
      if (was.engine.index < was.queue.length && s != null && !s.playable(keep[first])) {
        await audio.pause();              // the old song doesn't play on under the new one's title while it's fetched
      }
      if (!await _ready(keep[first])) {   // flacmn deck can't be reached: back to what was playing (paused)
        if (gen == _playGen) {
          queue = was.queue;
          engine = was.engine;
          _unloaded = was.unloaded;
        }
        return notifyListeners();
      }
      if (gen != _playGen) return;        // something else was picked meanwhile
      _restored = true;                   // what was left last time is replaced, not brought back over this
      _unloaded = false;
      _stalled = false;
      _saveQueue();
      final items = _engineQueue();
      await audio.setQueue(items, index: first, repeat: _engineRepeat);
      if (gen == _playGen) _started(items[first]);
      if (sleepTimer != null && sleepTimer!.at != SleepAt.time) await _sendSleep();   // the song or album is new
    } finally {
      _switching--;
    }
    _prefetch();
    await _updateArtwork();               // after: a streamed album's cover is fetched for it, beside the song
  }

  /// A song streamed from flacmn deck is fetched before the engine is given it (a FLAC only until its start is here:
  /// it plays while the rest arrives), with Now playing's dots running meanwhile. False, with the reason on Home, when
  /// it can't be.
  Future<bool> _ready(String path) async {
    final s = _streamer;
    if (s == null || s.playable(path)) return true;
    _waiting = true;
    _readying = path;
    notifyListeners();
    try {
      await s.ready(path);
      return true;
    } on SyncException catch (e) {
      // flacmn deck out of reach says so in an alert, wherever the song was played from (owner, 2026-11-09: "when
      // trying to play a song while not connected to the deck I want an error to come up"); its other answers on Home
      // not when another song was picked meanwhile: that one is the one wanted (owner, 2026-12-09: "Couldn't find
      // deck comes up every time I click a new song even though the song starts playing")
      if (_readying != path) return false;
      if (e.unreachable) {
        deckUnreachable = e.message;
      } else if (!e.stopped) {
        _fail(e.message);                 // stopped: another song was picked meanwhile
      }
      return false;
    } on Exception catch (e) {
      _fail('Couldn\'t fetch the song: ${reasonOf(e)}');
      return false;
    } finally {
      if (_readying == path) {            // not when a newer song is being fetched: its dots stay until it's here
        _readying = null;
        _waiting = false;
      }
      notifyListeners();
    }
  }

  /// [item] was given to the engine to play: shown as playing till the engine's next report.
  void _started(QueueItem item) {
    _starting = true;
    _startDry = item.partial != null;
    notifyListeners();
  }

  /// What the engine is given: the queue up to the first song from flacmn deck that can't play yet, so the engine
  /// never reaches a file that's missing (it would skip it). The rest is added as it arrives ([_prefetch]).
  List<QueueItem> _engineQueue() {
    final s = _streamer;
    var n = queue.length;
    if (s != null) {
      for (var j = engine.index + 1; j < queue.length; j++) {
        if (!s.playable(queue[j])) {
          n = j;
          break;
        }
      }
    }
    _playable = n;
    final songs = queue.take(n).toList();
    final gains = queueGains(songs, _gainMode, (x) => entry(x)?.album.dir, (x) => entry(x)?.track.loudness);
    return [for (final (j, x) in songs.indexed) _item(x, gains[j])];
  }

  /// How many songs after the one playing are fetched ahead from flacmn deck or a server: 8, and at home (its
  /// Wi-Fi) as many as a fifth of the cache holds at about 40 MB a song, up to 40, so the queue goes on playing
  /// after leaving the house (the streaming review, 2026-11-26).
  int get ahead {
    final s = _streamer;
    if (s == null || !s.atHome) return 8;
    return (s.cap ~/ 5 ~/ (40 << 20)).clamp(8, 40);
  }

  /// A new song picked at [i]: the fetches for songs skipped past stop, and so does the old fetching ahead, so the
  /// player's Wi-Fi and CPU go to this one.
  void _wantOnly(int i) {
    _fetchGen++;
    _retry?.cancel();
    _streamer?.only(queue.skip(i).take(ahead + 1));
  }

  /// Fetch the song playing and the next [ahead] from flacmn deck, one at a time, while the app is awake playing,
  /// giving each to the engine as it arrives; a song that ran out waiting starts then. A dropped connection (mobile
  /// data) is tried again 10 s later. Then the cache is trimmed, keeping the songs around this one.
  void _prefetch() {
    final s = _streamer;
    if (s == null || queue.isEmpty) return;
    final at = engine.index, around = queue.skip(math.max(0, at - 1)).take(ahead + 2).toSet();
    final want = [for (final x in queue.skip(at).take(ahead + 1)) if (s.streamed(x)) x];
    final gen = ++_fetchGen;              // one fetching ahead at a time: an older one stops at its next song
    _retry?.cancel();
    s.only([...want, ?_readying]);
    if (want.isEmpty) return;
    () async {
      for (final x in want) {
        if (gen != _fetchGen) return;
        try {
          await s.fetch(x);
        } on Exception catch (e) {
          if (gen != _fetchGen || (e is SyncException && e.stopped)) return;
          _retry = Timer(const Duration(seconds: 10), _prefetch);
          return;
        }
        if (gen != _fetchGen || !queue.contains(x)) return;   // a newer prefetch carries on
        await _extend();
      }
      s.trim(around);
    }();
  }

  /// Give the engine the songs that have arrived since it was last told, starting the next one if it ran out.
  Future<void> _extend() async {
    if (_unloaded || queue.isEmpty) return;
    final had = _playable, items = _engineQueue();
    if (_playable == had) return;
    if (_stalled) {
      _stalled = false;
      engine = EngineState(index: had);
      _started(items[had]);
      await audio.setQueue(items, index: had, repeat: _engineRepeat);
    } else {
      await audio.updateQueue(items, index: engine.index, repeat: _engineRepeat);
    }
  }

  /// Bring back the queue as the app left it, paused at the same song and place, once the library is read (called
  /// after the first scan). Songs no longer in the library are left out; if the one that was playing has gone, the
  /// next one is ready instead, from its start.
  Future<void> restoreQueue() async {
    _restored = true;
    if (queue.isNotEmpty || _queueFile == null) return;
    final saved = loadQueue(_queueFile!, docs: _docs);
    if (saved == null) return;
    repeat = Repeat.values[saved.repeat];
    if (saved.order case final order?) {
      shuffle = true;
      _order = order.where((x) => entry(x) != null).map(_own).toList();
    }
    unawaited(_sendModes());
    bool here(String x) => entry(x) != null;
    final keep = saved.tracks.where(here).map(_own).toList();
    if (keep.isEmpty) return;
    final index = math.min(saved.tracks.take(saved.index).where(here).length, keep.length - 1);
    final position = keep[index] == _own(saved.tracks[saved.index]) ? saved.position : 0.0;
    queue = keep;
    engine = EngineState(index: index, position: position);
    if (position >= 30) _counted = keep[index];   // counted before the app closed
    notifyListeners();
    await _updateArtwork();
    final s = _streamer;
    if (s != null && !s.here(keep[index])) {
      _unloaded = true;                   // fetched from flacmn deck when it's played ([toggle])
      return;
    }
    await audio.setQueue(_engineQueue(), index: index, position: position, play: false, repeat: _engineRepeat);
    _prefetch();
  }

  /// Give the engine the queue left from last time, now that its song is wanted, fetching it first.
  Future<void> _load(int index, {double position = 0}) async {
    if (index >= queue.length) return;
    final gen = ++_playGen;               // called off ([toggle]) or something else picked while it's fetched
    _pendingAt = index;
    if (!await _ready(queue[index]) || gen != _playGen || !_unloaded) return;
    _unloaded = false;
    engine = EngineState(index: index, position: position);
    await audio.setQueue(_engineQueue(), index: index, position: position, repeat: _engineRepeat);
    _prefetch();
  }

  /// Keep the queue, the song and the place in it, for the next launch. Not before the last one is restored, so a
  /// launch that ends early can't write over it.
  void _saveQueue() {
    if (_queueFile == null || !_restored) return;
    _queueSaved = clock.elapsed;
    try {
      saveQueue(_queueFile!, (tracks: queue, index: engine.index, position: engine.position,
          order: shuffle ? _order ?? queue : null, repeat: repeat.index), docs: _docs);
    } on FileSystemException {
      // tried again at the next change of song, pause or 10 s of playing
    }
  }

  /// Put [paths] straight after the current track. How many were left out because the Deck playing hasn't got them.
  Future<int> playNext(List<String> paths) async {
    final missing = notOnDeck(paths);
    if (nowPath == null) {
      await play(paths);
      return missing;
    }
    final added = paths.where((x) => entry(x) != null && _onDeckToo(x)).map(_own).toList();
    queue.insertAll(engine.index + 1, added);
    _pinnedEnd = math.max(_pinnedEnd, engine.index + 1) + added.length;   // they stay next when shuffled
    if (shuffle && _order != null) {      // and come straight after the song playing when shuffle goes off
      final at = _order!.indexOf(nowPath!);
      _order!.insertAll(at < 0 ? _order!.length : at + 1, added);
    }
    await _queueChanged();
    return missing;
  }

  /// Put [paths] at the end of the queue. How many were left out because the Deck playing hasn't got them.
  Future<int> addToQueue(List<String> paths) async {
    final missing = notOnDeck(paths);
    if (nowPath == null) {
      await play(paths);
      return missing;
    }
    final added = paths.where((x) => entry(x) != null && _onDeckToo(x)).map(_own).toList();
    queue.addAll(added);
    if (shuffle) _order?.addAll(added);
    await _queueChanged();
    return missing;
  }

  /// How many of [paths] (in the library) the Deck playing hasn't got: they're left out of its queue. 0 off the Deck.
  int notOnDeck(List<String> paths) =>
      _deck == null ? 0 : paths.where((x) => entry(x) != null && _deckSong(x) == null).length;

  /// Up Next edits; [i] counts from the track after the current one. Returns the song removed and where it was in the
  /// queue, for Undo.
  Future<({String path, int at})> removeUpNext(int i) async {
    final at = engine.index + 1 + i;
    final gone = queue.removeAt(at);
    if (at < _pinnedEnd) _pinnedEnd--;
    await _queueChanged();
    return (path: gone, at: at);
  }

  /// Undo for [removeUpNext]: the song back where it was in the queue, even if the song playing has changed since;
  /// never before the song playing now, and at the end if the queue has since got shorter.
  Future<void> insertUpNext(({String path, int at}) gone) async {
    queue.insert(gone.at.clamp(math.min(engine.index + 1, queue.length), queue.length), gone.path);
    await _queueChanged();
  }

  Future<void> moveUpNext(int from, int to) async {
    final base = engine.index + 1;
    queue.insert(base + to, queue.removeAt(base + from));
    await _queueChanged();
  }

  /// Empty Up Next. Returns what was in it, for Undo ([addToQueue] puts it back).
  Future<List<String>> clearUpNext() async {
    final gone = upNext;
    queue.removeRange(math.min(engine.index + 1, queue.length), queue.length);
    _pinnedEnd = 0;
    await _queueChanged();
    return gone;
  }

  Future<void> _queueChanged() async {
    notifyListeners();
    if (_deck != null) return _sendQueue();
    _saveQueue();
    if (_unloaded) return;                // the engine is given the queue when it's played
    await audio.updateQueue(_engineQueue(), index: engine.index, repeat: _engineRepeat);
    _prefetch();
    if (sleepTimer != null && sleepTimer!.at != SleepAt.time) await _sendSleep();   // the album's end may have moved
  }

  QueueItem _item(String path, [double gain = 1]) {
    final e = entry(path);
    return QueueItem(path: _streamer?.file(path) ?? path, title: e?.track.title ?? p.basenameWithoutExtension(path),
        artist: e == null ? '' : e.track.by(e.album), album: e?.album.title ?? '', partial: _streamer?.partial(path),
        gain: gain);
  }

  /// The lock screen's cover follows the album of the track that's playing (a playlist can mix albums).
  Future<void> _updateArtwork() async {
    final a = nowAlbum;
    if (a == null || a.dir == _artworkFor) return;
    _artworkFor = a.dir;
    await audio.setArtwork(await coverBytes(a));
  }

  Future<void> toggle() async {
    if (_deck case final d?) return d.toggle();
    if (_stalled) {                       // waiting for the next song: stop waiting
      _stalled = false;
      return notifyListeners();
    }
    if (_waiting) return _callOff();
    return playing ? audio.pause()
        : _unloaded ? _load(engine.index, position: engine.position) : audio.play();
  }

  /// Play/pause while the song picked is still being fetched to start (owner, 2026-11-09): the start is called off.
  /// The song stays where it is in the queue, paused, and goes on arriving; play then starts it as for a queue
  /// brought back from last time ([_load]). What was playing before doesn't start again under its title.
  Future<void> _callOff() async {
    final at = _pendingAt ?? engine.index;
    _playGen++;                           // the play or skip waiting for it gives way when the song is here
    _readying = null;
    _waiting = false;
    _starting = false;
    _unloaded = true;                     // the engine is given the queue when it's played
    engine = EngineState(index: math.min(at, math.max(0, queue.length - 1)));
    notifyListeners();
    _saveQueue();
    await audio.pause();
    _prefetch();                          // the song keeps arriving, with those after it
  }
  Future<void> next() async {
    if (_deck case final d?) return d.next();
    if (engine.index + 1 < queue.length) {
      await skipTo(engine.index + 1);
    } else if (repeat == Repeat.all && queue.isNotEmpty) {
      await skipTo(0);                    // round to the first
    }
  }

  Future<void> previous() => _deck != null ? _deck!.previous()
      : engine.position > 3 || engine.index == 0 ? seek(0) : skipTo(engine.index - 1);
  Future<void> seek(double seconds) async {
    if (_deck case final d?) return d.seek(seconds);
    if (!_unloaded) return audio.seek(seconds);
    // a queue not given to the engine yet (from last time, or a start called off): it moves there and stays paused
    // (owner, 2026-11-09); play starts it from there
    engine = EngineState(index: engine.index, position: seconds, duration: engine.duration);
    notifyListeners();
    _saveQueue();
  }

  /// Play the queue's song at [i] (from Up Next, Next and Previous), fetched from flacmn deck first if need be.
  Future<void> skipTo(int i) async {
    if (i < 0 || i >= queue.length) return;
    if (_deck case final d?) return d.index(i);
    if (_unloaded) return _load(i);
    final gen = ++_playGen;               // Next pressed again before this song arrived: the newer one wins
    if (!(_streamer?.here(queue[i]) ?? true)) _wantOnly(i);
    _pendingAt = i;
    if (!await _ready(queue[i]) || gen != _playGen) return;
    if (i < _playable && !_stalled) return audio.skipTo(i);
    final play = engine.playing || _stalled;   // past what the engine has: give it the queue from there
    _stalled = false;
    engine = EngineState(index: i);
    notifyListeners();
    await audio.setQueue(_engineQueue(), index: i, play: play, repeat: _engineRepeat);
    _prefetch();
  }

  // ---- flacmn deck as the output (owner, 2026-11-19: "control using the app using only the music on the deck, and
  // also airplay for the phone"): picked beside the AirPlay button, the app's queue plays on the deck from its own
  // drive, and play/pause, skip, the scrubber and the queue's edits go to it (flacmn-pi docs/phone-remote.md). The
  // deck's answers, once a second, are the engine's state meanwhile, so every screen shows what the deck plays.
  // Songs the deck doesn't have are left out of the queue there; the phone's own engine stays paused.

  DeckRemote? _deck;

  /// Whether the music plays on flacmn deck now.
  bool get onDeck => _deck != null;

  /// The Deck [player] was forgotten: if the music plays on it, it comes back to this phone.
  Future<void> deckForgotten(String player) async {
    if (_deck?.player == player) await playHere();
    if (_deckRemote?.player == player) {
      _deckRemote?.dispose();
      _deckRemote = null;
    }
  }

  int? _deckVolumeShown;
  String? _deckErrorShown;

  /// The deck playing, by its own name, or null.
  String? get deckName {
    final d = _deck;
    return d == null ? null : _streamer?.players.where((k) => k.id == d.player).firstOrNull?.name;
  }

  /// Why the last thing asked of the deck didn't happen, in words, or null.
  String? get deckError => _deck?.error;

  /// The deck's volume (0 to 100), or null: not on the deck, or its volume isn't set from its player.
  int? get deckVolume => _deck?.volume;
  Future<void> setDeckVolume(int v) async => _deck?.setVolume(v);

  ({String album, String path})? _deckSong(String path) {
    final d = _deck ?? deckRemote, e = entry(path);
    return d == null ? null : _streamer?.songOn(d.player, path, album: e?.album, track: e?.track);
  }

  bool _onDeckToo(String path) => _deck == null || _deckSong(path) != null;

  /// Play on flacmn deck from now: the queue goes to it from the song playing and its place, and the phone pauses.
  /// False (with [deckError]) when there's no deck on this Wi-Fi, and when none of the queue's songs are on the Deck:
  /// the music stays here then, rather than stopping (audit 2026-12-03). Songs it hasn't got are left out of its
  /// queue, and a note says how many.
  /// [send] false (Home's flacmn deck row): the deck goes on with what it's playing, and the app takes up its queue.
  Future<bool> playOnDeck({bool send = true}) async {
    final d = deckRemote;
    if (d == null || _deck != null) return _deck != null;
    final name = shownName(_streamer?.players.where((k) => k.id == d.player).firstOrNull?.name ?? 'Deck');
    if (send && queue.isNotEmpty) {
      final missing = queue.where((x) => _deckSong(x) == null).length;
      if (missing == queue.length) {
        say(queue.length == 1 ? 'Not on $name. Playing here.' : 'None of the ${queue.length} songs are on $name. '
            'Playing here.');
        return false;
      }
      if (missing > 0) say(missing == 1 ? '1 song isn\'t on $name' : '$missing songs aren\'t on $name');
    }
    final at = engine.index, position = engine.position;
    _playGen++;
    await audio.pause();
    _deck = d
      ..addListener(_fromDeck)
      ..start();
    if (sleepTimer != null) {             // the sleep timer goes with the music: a time is kept here for the Deck
      unawaited(audio.sleep().catchError((Object _) {}));
      await _sendSleep();
    }
    notifyListeners();
    if (!send) return true;
    final songs = [for (final (i, x) in queue.indexed) (i: i, song: _deckSong(x))];
    final on = [for (final x in songs) if (x.song != null) x];
    if (on.isNotEmpty) {
      final start = on.indexWhere((x) => x.i >= at);
      await d.queue([for (final x in on) x.song!], start < 0 ? 0 : start,
          position: start >= 0 && on[start].i == at ? position : 0);
    }
    return true;
  }

  /// Back to this phone: the deck pauses, and the queue is here where the deck was, paused.
  Future<void> playHere() async {
    final d = _deck;
    if (d == null) return;
    // the deck is asked to pause, but its answer doesn't decide: one forgotten, off or out of reach still lets the
    // music come back here (owner, 2026-12-03: stuck on the Deck after forgetting it)
    try {
      if (d.state?.playing ?? false) await d.toggle().timeout(const Duration(seconds: 4));
    } on Object {
      // not answering: this phone stops using it all the same
    }
    final index = engine.index, position = engine.position;
    d
      ..removeListener(_fromDeck)
      ..stop();
    _deck = null;
    _unloaded = true;                     // the engine is given the queue when it's played
    engine = EngineState(index: index, position: position);
    _deckSleep?.cancel();
    if (sleepTimer != null) await _sendSleep();   // the time left goes back to the engine here
    notifyListeners();
    _saveQueue();
  }

  /// The deck's word: its queue, as the library's paths, and where it is.
  void _fromDeck() {
    final d = _deck, st = d?.state, s = _streamer;
    if (d == null || st == null || s == null) return notifyListeners();
    final was = engine;
    final mapped = [
      for (final x in st.queue)
        if (x.album != null && x.path != null) _own(s.pathOf(d.player, x.album!, x.path!) ?? '') else '',
    ];
    if (mapped.length != queue.length || !Iterable.generate(mapped.length).every((i) => mapped[i] == queue[i])) {
      queue = mapped;                     // the deck's queue changed there (its knobs) or is new
    }
    engine = EngineState(playing: st.playing, index: st.index, position: d.elapsed, duration: st.duration);
    // the volume shows on Now playing, which rebuilds on notifyListeners only: a drag of the slider, or a turn of
    // the deck's knob, has to reach it (owner, 2026-11-25: "the volume slider works but doesn't move on the app")
    final volumeMoved = d.volume != _deckVolumeShown || d.error != _deckErrorShown;
    if (d.error != null && d.error != _deckErrorShown) say(d.error!, failure: false);   // where it was asked
    _deckVolumeShown = d.volume;
    _deckErrorShown = d.error;
    if (engine.index != was.index || engine.playing != was.playing || error != null || volumeMoved) {
      notifyListeners();
    } else {
      _progress.tick();
    }
  }

  Future<void> _playOnDeck(List<String> paths, int start) async {
    final d = _deck!;
    final songs = [for (final (i, x) in paths.indexed) if (entry(x) != null) (i: i, song: _deckSong(x))];
    final on = [for (final x in songs) if (x.song != null) x];
    final name = shownName(deckName ?? 'Deck');
    if (on.isEmpty) {
      // none of it is on the Deck: it plays here instead, rather than nothing (owner, 2026-12-03: every song then
      // said "None of these are on Deck" and the phone was stuck on the Deck)
      if (songs.isEmpty) return;
      say('Not on $name. Playing here.');
      await playHere();
      return _play(paths, start, shuffled: true);
    }
    final missing = songs.length - on.length;
    if (missing > 0) say(missing == 1 ? '1 song isn\'t on $name' : '$missing songs aren\'t on $name');
    final at = on.indexWhere((x) => x.i >= start);
    await d.queue([for (final x in on) x.song!], at < 0 ? 0 : at);
  }

  /// The queue's edits (Play Next, Add to Queue, Up Next) sent to the deck, the song playing going on as it is.
  Future<void> _sendQueue() async {
    final d = _deck!;
    final songs = [for (final x in queue) _deckSong(x)];
    if (songs.any((x) => x == null) || songs.isEmpty) return;
    await d.queue([for (final x in songs) x!], engine.index.clamp(0, songs.length - 1));
  }

  // ---- shuffle, repeat and the sleep timer

  /// What the engine is told to repeat: repeat all only once it has the whole queue (a song from a Deck still to
  /// come would otherwise send it round early); [_extend] tells it again as the rest arrives.
  Repeat get _engineRepeat => repeat == Repeat.all && _playable < queue.length ? Repeat.off : repeat;

  Future<void> _sendModes() => audio.setModes(repeat: _engineRepeat, shuffle: shuffle, shownRepeat: repeat)
      .catchError((Object _) {});         // an engine without it (an older plugin): the queue is still shuffled here

  /// Shuffle on: the songs after the one playing go in a random order, those put there with Play Next staying next.
  /// Off: the queue goes back to the order it had, the song playing where it was in it, so what follows is what
  /// followed it then (songs added meanwhile keep their places: Play Next's after the song, Add to Queue's at the end).
  Future<void> setShuffle(bool on) async {
    if (on == shuffle) return;
    shuffle = on;
    if (queue.isEmpty) {
      _order = null;
    } else if (on) {
      _order = List.of(queue);
      final from = math.min(queue.length, math.max(engine.index + 1, _pinnedEnd));
      queue.replaceRange(from, queue.length, queue.sublist(from)..shuffle(_random));
    } else {
      _unshuffle();
    }
    await _sendModes();
    if (queue.isEmpty) return notifyListeners();
    await _queueChanged();
  }

  void toggleShuffle() => unawaited(setShuffle(!shuffle));

  /// An album's, a playlist's or every song's Shuffle (owner, 2026-12-09: "shuffle should be added outside of the
  /// queue"): shuffle on, and [paths] played in a random order from any of them.
  Future<void> playShuffled(List<String> paths) async {
    if (!shuffle) {
      shuffle = true;
      _order = null;
      await _sendModes();
    }
    await play(paths);
  }

  void _unshuffle() {
    final order = _order;
    _order = null;
    if (order == null || nowPath == null) return;
    // the songs still in the queue, in the order kept; any not in it after them, as they are now
    final left = <String, int>{};
    for (final x in queue) {
      left[x] = (left[x] ?? 0) + 1;
    }
    final back = <String>[];
    for (final x in order) {
      if ((left[x] ?? 0) > 0) {
        back.add(x);
        left[x] = left[x]! - 1;
      }
    }
    for (final x in queue.reversed) {
      if ((left[x] ?? 0) > 0) {
        back.add(x);
        left[x] = left[x]! - 1;
      }
    }
    // the song playing: the same one of its copies as now (counted from the start)
    final now = nowPath!, nth = queue.take(engine.index).where((x) => x == now).length;
    var at = -1;
    for (var k = 0, seen = 0; k < back.length; k++) {
      if (back[k] != now) continue;
      at = k;
      if (seen++ == nth) break;
    }
    queue = back;
    _pinnedEnd = 0;
    engine = EngineState(playing: engine.playing, buffering: engine.buffering, index: math.max(0, at),
        position: engine.position, duration: engine.duration, fileRate: engine.fileRate, outputRate: engine.outputRate);
  }

  /// Off, then the whole queue round, then the song again (Now playing's one button).
  Future<void> setRepeat(Repeat r) async {
    if (r == repeat) return;
    repeat = r;
    notifyListeners();
    _saveQueue();
    await _sendModes();
  }

  void cycleRepeat() => unawaited(setRepeat(Repeat.values[(repeat.index + 1) % Repeat.values.length]));

  /// The sleep timer: pause [minutes] from now, the sound fading out over its last 5 s, or at the end of the song or
  /// the album playing; null turns it off. The engine keeps it, so it holds with the phone locked.
  Future<void> setSleep(SleepAt? at, {int minutes = 0}) async {
    _deckSleep?.cancel();
    sleepTimer = at == null ? null : (at: at, until: at == SleepAt.time ? now().add(Duration(minutes: minutes)) : null);
    notifyListeners();
    await _sendSleep();
  }

  /// The fade before the sleep timer's pause.
  static const sleepFade = 5.0;

  Future<void> _sendSleep() async {
    final t = sleepTimer;
    if (_deck != null) {                  // the Deck plays, not this engine: a timer here pauses it
      _deckSleep?.cancel();
      if (t != null && t.at != SleepAt.time) {
        sleepTimer = null;                // the Deck says no song's end to this phone: only a time is offered there
        notifyListeners();
      }
      if (t?.until case final until?) {
        _deckSleep = Timer(until.difference(now()), () async {
          sleepTimer = null;
          if (_deck?.state?.playing ?? false) await _deck!.toggle();
          notifyListeners();
        });
      }
      return;
    }
    try {
      switch (t) {
        case null:
          await audio.sleep();
        case (at: SleepAt.time, :final until?):
          await audio.sleep(seconds: until.difference(now()).inMilliseconds / 1000, fade: sleepFade);
        case (:final at, until: _):
          await audio.sleep(stopAfter: at == SleepAt.album ? _albumEnd() : engine.index);
      }
    } on Exception {
      // an engine without it: nothing to do (the time left still shows, and clears when it's up)
    }
  }

  /// The queue's last song of the album playing, from the song playing on (its run of songs in a row).
  int _albumEnd() {
    final a = nowAlbum?.dir;
    var k = engine.index;
    while (a != null && k + 1 < queue.length && entry(queue[k + 1])?.album.dir == a) {
      k++;
    }
    return k;
  }

  /// The sleep timer's time left, or null: off, or set to the end of the song or the album, or already run out.
  Duration? get sleepLeft {
    final until = sleepTimer?.until;
    if (until == null) return null;
    final left = until.difference(now());
    return left.isNegative ? Duration.zero : left;
  }

  /// The sleep timer in a few words for Now playing ("Sleep 14:59", "Sleep at end of song"), or null when off.
  String? get sleepWords => switch (sleepTimer?.at) {
        null => null,
        SleepAt.song => 'Sleep at end of song',
        SleepAt.album => 'Sleep at end of album',
        SleepAt.time => sleepLeft == Duration.zero ? null : 'Sleep ${timeLeft(sleepLeft!)}',   // run out: gone
      };

  /// A time left as "14:59" (seconds rounded up).
  static String timeLeft(Duration d) {
    final s = (d.inMilliseconds / 1000).ceil();
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  // ---- the scrubber's waveform

  /// The song's shape for Now playing's scrubber ([waveShape]), or null when it can't be read. The plugin decodes the
  /// whole file once; the slices are kept for the last few songs here and in `waveforms/` in Application Support,
  /// named for the file's path, size and modified time, so a song is read again only when its file changes.
  Future<Float32List?> waveform(String path) {
    final had = _waves.remove(path);
    final f = _waves[path] = had ?? _readWaveform(path);         // the newest last
    while (_waves.length > 16) {
      _waves.remove(_waves.keys.first);
    }
    return f;
  }

  final _waves = <String, Future<Float32List?>>{};

  Future<Float32List?> _readWaveform(String path) async {
    if (_deck != null && !(_streamer?.here(path) ?? true)) {
      _waves.remove(path);                // on flacmn deck: not fetched just for its shape (a dashed line meanwhile)
      return null;
    }
    try {
      await _streamer?.fetch(path);       // a song from flacmn deck is read once it's here
    } on Exception {
      _waves.remove(path);                // asked again once it can be
      return null;
    }
    final file = _streamer?.file(path) ?? path;   // a smaller copy of a streamed song has its own shape
    File? cached;
    try {
      final st = File(file).statSync();
      final dir = support ?? (await getApplicationSupportDirectory()).path;
      final name = sha1.convert('$file ${st.size} ${st.modified.millisecondsSinceEpoch}'.codeUnits).toString();
      cached = File(p.join(dir, 'waveforms', name));
      if (cached.existsSync()) {
        final b = cached.readAsBytesSync();
        final kept = b.buffer.asFloat32List(b.offsetInBytes, b.lengthInBytes ~/ 4);
        if (kept.every((v) => v.isFinite)) return waveShape(kept);
        cached.deleteSync();              // a shape read wrongly (NaN, by an older Android plugin): read it again
      }
    } on Object {
      cached = null;                      // no folder to keep it in (tests): read it each time
    }
    try {
      final raw = await audio.waveform(file);
      if (raw == null || raw.isEmpty || !raw.every((v) => v.isFinite)) return null;
      try {
        cached
          ?..parent.createSync(recursive: true)
          ..writeAsBytesSync(raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes));
      } on FileSystemException {
        // kept for this launch only
      }
      return waveShape(raw);
    } on Exception {
      return null;
    }
  }

  // ---- what has been played

  /// A song counts as played once it has played for 30 s, or half its length if it's shorter. Playing it again from
  /// its start lets it count again.
  void _notePlay(EngineState s, EngineState was) {
    final counts = math.min(30, s.duration / 2);
    // back near its start: it may count again (under 2 s, but never past where it counts: a 3 s song would count at
    // every report between 1.5 and 2 s)
    if (s.index != was.index || s.position < math.min(2, counts)) _counted = null;
    final path = nowPath;
    if (!s.playing || path == null || path == _counted || s.duration <= 0) return;
    if (s.position < counts) return;
    _counted = path;
    history.add((path: path, at: DateTime.now()));
    if (history.length > historyLength) history.removeRange(0, history.length - historyLength);
    if (_historyFile != null) {
      try {
        saveHistory(_historyFile!, history, docs: _docs);
      } on FileSystemException {
        // kept in memory; written with the next play
      }
    }
  }

  /// The albums listened to, the most first: how many of their songs have been played, and when one last was (which
  /// breaks ties). Albums never played, or no longer in the library, aren't in it.
  /// [albumsByListening] as the lists show it: without a Deck's albums while it's out of reach ([shown]).
  List<({Album album, int plays})> shownByListening() {
    final all = albumsByListening();
    return all.any((r) => outOfReach(r.album)) ? [for (final r in all) if (!outOfReach(r.album)) r] : all;
  }

  List<({Album album, int plays})> albumsByListening() {
    // asked on every build of Home, Artists and Search (four times a second while a song plays): worked out again
    // only when the library or the history has changed
    final key = (library, history, history.length, history.lastOrNull);
    if (_ranked != null && _rankedFor == key) return _ranked!;
    _rankedFor = key;
    return _ranked = List.unmodifiable(_albumsByListening());
  }

  List<({Album album, int plays})>? _ranked;
  Object? _rankedFor;

  List<({Album album, int plays})> _albumsByListening() {
    final plays = <String, int>{}, last = <String, int>{};          // last: its newest play's place in the history
    for (final (i, e) in history.indexed) {
      final album = entry(e.path)?.album;
      if (album == null) continue;
      plays[album.dir] = (plays[album.dir] ?? 0) + 1;
      last[album.dir] = i;
    }
    final dirs = plays.keys.toList()
      ..sort((a, b) {
        final c = plays[b]!.compareTo(plays[a]!);
        return c != 0 ? c : last[b]!.compareTo(last[a]!);
      });
    return [for (final d in dirs) (album: library.albums[library.byDir[d]!], plays: plays[d]!)];
  }

  /// Recently played (owner, 2026-12-04): the albums played, newest play first, each once, with when.
  List<({Album album, DateTime at})> recentAlbums({int limit = 60}) {
    final out = <({Album album, DateTime at})>[], seen = <String>{};
    for (final e in history.reversed) {
      final a = entry(e.path)?.album;
      if (a == null || !seen.add(a.dir)) continue;
      out.add((album: a, at: e.at));
      if (out.length == limit) break;
    }
    return out;
  }

  /// The songs played, newest first, each once.
  List<({String path, DateTime at})> recentSongs({int limit = 100}) {
    final out = <({String path, DateTime at})>[], seen = <String>{};
    for (final e in history.reversed) {
      final x = entry(e.path) == null ? null : _own(e.path);
      if (x == null || !seen.add(x)) continue;
      out.add((path: x, at: e.at));
      if (out.length == limit) break;
    }
    return out;
  }

  // ---- playlists

  Playlist newPlaylist(String name) {
    final pl = Playlist(name.trim().isEmpty ? 'Playlist ${playlists.length}' : name.trim());
    playlists.add(pl);
    _savePlaylists();
    return pl;
  }

  void renamePlaylist(Playlist pl, String name) {
    if (name.trim().isEmpty || isLikedList(pl)) return;
    pl.name = name.trim();
    _savePlaylists(pl);
  }

  /// Delete [pl]. Returns where it was, for Undo ([restorePlaylist]). One synced with a computer is remembered as
  /// deleted until the next sync tells the computer.
  int deletePlaylist(Playlist pl) {
    if (isLikedList(pl)) return 0;          // never deleted: unlike its songs instead
    final at = playlists.indexOf(pl);
    playlists.remove(pl);
    if (pl.id != null && pl.computer != null) {
      deletedPlaylists.add((id: pl.id!, computer: pl.computer!, updated: nowSeconds()));
    }
    _savePlaylists();
    return at;
  }

  void restorePlaylist(Playlist pl, int at) {
    playlists.insert(at.clamp(1, playlists.length), pl);   // after Liked songs
    deletedPlaylists.removeWhere((d) => d.id == pl.id && d.computer == pl.computer);
    _savePlaylists();
  }

  /// Liked songs (owner, 2026-11-25): always [playlists]' first.
  Playlist get liked => playlists.first;

  bool isLiked(String path) => liked.tracks.contains(path);

  /// The heart on a song: liked, it goes to the top of Liked songs; unliked, it leaves it.
  void setLiked(String path, bool yes) {
    if (isLiked(path) == yes) return;
    liked.tracks.remove(path);
    if (yes) liked.tracks.insert(0, path);
    mark(liked, path, yes);
    _savePlaylists(liked);
  }

  void toggleLiked(String path) => setLiked(path, !isLiked(path));

  void addToPlaylist(Playlist pl, List<String> paths) {
    pl.tracks.addAll(paths);
    _savePlaylists(pl);
  }

  /// Returns the song removed, for Undo ([insertIntoPlaylist]).
  String removeFromPlaylist(Playlist pl, int i) {
    final gone = pl.tracks.removeAt(i);
    if (isLikedList(pl) && !pl.tracks.contains(gone)) mark(pl, gone, false);    // unliked
    _savePlaylists(pl);
    return gone;
  }

  void insertIntoPlaylist(Playlist pl, int i, String path) {
    pl.tracks.insert(i.clamp(0, pl.tracks.length), path);
    if (isLikedList(pl)) mark(pl, path, true);                   // Undo: liked again
    _savePlaylists(pl);
  }

  void movePlaylistTrack(Playlist pl, int from, int to) {
    pl.tracks.insert(to, pl.tracks.removeAt(from));
    _savePlaylists(pl);
  }

  // ---- M3U (feature audit 2026-12-04)

  /// [pl] as an M3U8's text: each song's path relative to its music folder, or its album folder as the computer
  /// offered it ([m3uPath]).
  String m3uOf(Playlist pl) {
    final into = _docs.isEmpty ? '' : p.join(_docs, receiveFolder);
    return m3uText(pl.name, [
      for (final t in pl.tracks)
        (path: m3uPath(t, folders: folders, into: into, stream: streamCache), song: _m3uSong(t),
         seconds: entry(t)?.track.dur ?? -1),
    ]);
  }

  M3uSong? _m3uSong(String path) {
    final e = entry(path);
    return e == null ? null : (path: path, artist: e.track.by(e.album), title: e.track.title);
  }

  /// Export [pl] as "`name`.m3u8" through the system's share or save sheet. Says if it couldn't.
  Future<void> exportPlaylist(Playlist pl) async {
    try {
      final dir = Directory(p.join((await getTemporaryDirectory()).path, 'export'))..createSync(recursive: true);
      final file = File(p.join(dir.path, m3uFileName(pl.name)))..writeAsStringSync(m3uOf(pl));
      await audio.exportFile(file.path);
    } on Exception catch (e) {
      _fail('Couldn\'t export ${pl.name}: ${reasonOf(e)}');
    }
  }

  /// A new playlist named [name] from an M3U's [text]: its songs found in the library, in order. Null when none were.
  ({Playlist? pl, int found, int total}) importM3u(String name, String text) {
    final entries = parseM3u(text);
    final m = M3uMatcher([
      for (final a in library.albums)
        for (final t in a.tracks) (path: t.path, artist: t.by(a), title: t.title),
    ]);
    final found = [for (final e in entries) ?m.find(e)];
    if (found.isEmpty) return (pl: null, found: 0, total: entries.length);
    final pl = newPlaylist(name);
    addToPlaylist(pl, found);
    return (pl: pl, found: found.length, total: entries.length);
  }

  /// Pick an M3U or M3U8 in Files and make it a playlist ([importM3u]). Null if cancelled or unreadable (said).
  Future<({Playlist? pl, int found, int total})?> importPlaylist() async {
    try {
      final path = await audio.pickPlaylist();
      if (path == null) return null;
      final text = decodeM3u(await File(path).readAsBytes());
      return importM3u(m3uName(path), text);
    } on Exception catch (e) {
      _fail('Couldn\'t import that playlist: ${reasonOf(e)}');
      return null;
    }
  }

  /// Save the playlists (after a sync, too); [changed] is the one just edited here, which then counts as newer.
  void savePlaylistsNow() => _savePlaylists();

  void _savePlaylists([Playlist? changed]) {
    changed?.updated = nowSeconds();
    if (_playlistFile != null) {
      try {
        savePlaylists(_playlistFile!, playlists, docs: _docs, deleted: deletedPlaylists);
      } on FileSystemException catch (e) {
        _fail('Couldn\'t save playlists: ${e.message}');
      }
    }
    notifyListeners();
  }

  final _covers = <String, Uint8List?>{};    // the least recently shown first
  int _coverBytes = 0;

  /// How much of the covers' files is kept in memory, the covers shown longest ago going first beyond it. Before, every
  /// cover ever shown was kept: scrolling through 2,000 albums held them all (often 0.5 to 2 MB each).
  static const coverBudget = 128 << 20;

  /// The cover already read, so a cover drawn again (a new screen, a cover moving between screens) shows at once
  /// rather than blank for a frame.
  Uint8List? coverNow(Album a) {
    if (!_covers.containsKey(a.dir)) return null;
    final b = _covers.remove(a.dir);
    _covers[a.dir] = b;                         // shown again: the newest
    return b;
  }

  Uint8List? _keepCover(Album a, Uint8List? bytes) {
    final had = _covers.remove(a.dir);
    _coverBytes += (bytes?.length ?? 0) - (had?.length ?? 0);
    _covers[a.dir] = bytes;
    while (_coverBytes > coverBudget && _covers.length > 1) {
      final old = _covers.keys.first;
      _coverBytes -= _covers.remove(old)?.length ?? 0;
    }
    return bytes;
  }

  Future<Uint8List?> coverBytes(Album a) async {
    if (_covers.containsKey(a.dir)) return coverNow(a);
    final c = a.cover;
    if (c != null && a.player.isNotEmpty && _streamer != null) return _streamedCover(a, c);
    final bytes = c == null ? null : (c.kind == 'tag' ? await audio.readArtwork(c.path) : loadCoverBytes('', c));
    return _keepCover(a, bytes);
  }

  /// An album on flacmn deck: its cover is fetched the first time it's shown, and the scope's colour read from it
  /// (the player gives only the cover's own colour).
  Future<Uint8List?> _streamedCover(Album a, Cover c) async {
    final s = _streamer!;
    try {
      await s.fetch(c.path);
    } on Exception {
      return null;                        // not kept: tried again when next shown
    }
    final bytes = loadCoverBytes('', c);
    if (bytes != null && a.trace.isEmpty && s.traceOf(a.dir) == null) {
      s.setTrace(a.dir, (await _colours(bytes))?.trace ?? '');
      _tracesChanged?.cancel();           // one rescan for a screenful of covers
      _tracesChanged = Timer(const Duration(seconds: 2), () {
        s.saveTraces();
        rescan();
      });
    }
    return _keepCover(a, bytes);
  }

  final _artistImages = <String, Uint8List?>{};

  /// A photo kept in an artist's own folder, `artist.jpg` (or .jpeg, .png) as Plex and Kodi read it: looked for in the
  /// folder holding each of the artist's albums. Only read, never written; null when there's none.
  Future<Uint8List?> artistImage(String name, List<Album> albums) async {
    if (_artistImages.containsKey(name)) return _artistImages[name];
    for (final dir in {for (final a in albums) p.dirname(a.dir)}) {
      for (final f in const ['artist.jpg', 'artist.jpeg', 'artist.png']) {
        try {
          final file = File(p.join(dir, f));
          if (await file.exists()) return _artistImages[name] = await file.readAsBytes();
        } on FileSystemException {
          // a folder outside what the phone lets us read: no photo from it
        }
      }
    }
    return _artistImages[name] = null;
  }

  Future<AudioMeta?> _readOther(String path) async {
    final m = await audio.readMeta(path);
    if (m == null) return null;
    return AudioMeta(
        info: m.sr > 0 || m.dur > 0 ? AudioInfo(sr: m.sr, bps: m.bps, dur: m.dur, kbps: m.kbps, codec: m.codec) : null,
        tags: m.tags);
  }

  /// A cover's colour: its 64 x 64 pixels averaged down to 24 x 24 ([shrinkRgba]), then averaged the player's way.
  static Future<String?> _colour(Uint8List bytes) async => (await _colours(bytes))?.colour;

  /// The scope's colour, from the cover at 64 x 64, as desktop flacmn picks it.
  static Future<String?> _trace(Uint8List bytes) async => (await _colours(bytes))?.trace;

  static Uint8List? _decodedFor;
  static Future<({String? colour, String? trace})?>? _decoded;

  /// Both colours from one decoding of the cover at 64 x 64 (owner, 2026-11-09: a first scan decoded each cover twice;
  /// the album's colour may differ very slightly from Flutter's own 24 px resampling). A scan asks for the colour and
  /// then the scope's colour of the same bytes, so the last decoding is kept.
  static Future<({String? colour, String? trace})?> _colours(Uint8List bytes) {
    if (identical(bytes, _decodedFor) && _decoded != null) return _decoded!;
    _decodedFor = bytes;
    return _decoded = () async {
      try {
        final codec = await ui.instantiateImageCodec(bytes, targetWidth: 64, targetHeight: 64);
        final frame = await codec.getNextFrame();
        final data = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
        frame.image.dispose();
        codec.dispose();
        if (data == null) return null;
        final px = data.buffer.asUint8List();
        return (colour: coverColourFromRgba(shrinkRgba(px, 64, 24)), trace: scopeColourFromRgba(px));
      } catch (_) {                        // not an image Flutter can decode
        return null;
      }
    }();
  }

  @override
  void dispose() {
    _disposed = true;
    _reachTimer?.cancel();
    _notes.close();
    receiver.dispose();
    _cloudTimer?.cancel();
    _tracesChanged?.cancel();
    _retry?.cancel();
    _deckSleep?.cancel();
    _lifecycle?.dispose();
    _progress.dispose();
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }
}

class _Ticks extends ChangeNotifier {
  void tick() => notifyListeners();
}
