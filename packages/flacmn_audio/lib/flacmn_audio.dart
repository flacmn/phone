/// flacmn's native side: the audio engine, the music folders the app may read, tags from files that aren't FLAC, and
/// finding computers running flacmn to receive albums from.
/// One interface for both platforms; iOS is `ios/flacmn_audio/Sources/flacmn_audio/`, Android `android/src/main/kotlin/`.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart';

/// One file in the play queue, with what the lock screen shows for it.
class QueueItem {
  const QueueItem({
    required this.path,
    required this.title,
    this.artist = '',
    this.album = '',
    this.partial,
    this.gain = 1,
  });
  final String
  path; // absolute path, inside a folder from [FlacmnAudio.folders]
  final String title, artist, album;
  final String? partial; // where a FLAC [path] is arriving while it isn't here yet: it plays from that meanwhile
  final double
  gain; // the factor its samples are played at (ReplayGain); 1 as the file is

  Map<String, Object> toMap() => {
    'path': path,
    'title': title,
    'artist': artist,
    'album': album,
    'partial': ?partial,
    if (gain != 1) 'gain': gain,
  };
}

/// What the engine does at the end of a song: go on to the next and stop after the last ([off]), go back to the
/// first after the last ([all]), or play the same song again ([one]). Either way it's gapless where the formats allow.
enum Repeat { off, all, one }

/// What the engine is doing. Sent when anything changes, and a few times a second while playing.
class EngineState {
  const EngineState({
    this.playing = false,
    this.buffering = false,
    this.index = 0,
    this.position = 0,
    this.duration = 0,
    this.fileRate = 0,
    this.outputRate = 0,
    this.error,
    this.slept = false,
    this.askRepeat,
    this.askShuffle,
  });

  final bool playing;
  final bool
  buffering; // playing, but waiting for more of a song that's still arriving
  final int index; // which queue item
  final double position; // seconds into it
  final double duration; // its length, seconds
  final int fileRate; // its sample rate, Hz
  final int
  outputRate; // the rate the phone (or a USB DAC) is actually playing at
  final String?
  error; // the last problem, such as a file that couldn't be opened
  final bool slept; // the sleep timer ran out and the engine paused (said once)
  final Repeat? askRepeat; // the lock screen (or a car, a watch) asked for this repeat mode (said once)
  final bool? askShuffle; // ...or for shuffle on or off

  static EngineState fromMap(Map<Object?, Object?> m) => EngineState(
    playing: m['playing'] as bool? ?? false,
    buffering: m['buffering'] as bool? ?? false,
    index: m['index'] as int? ?? 0,
    position: (m['position'] as num?)?.toDouble() ?? 0,
    duration: (m['duration'] as num?)?.toDouble() ?? 0,
    fileRate: m['fileRate'] as int? ?? 0,
    outputRate: m['outputRate'] as int? ?? 0,
    error: m['error'] as String?,
    slept: m['slept'] as bool? ?? false,
    askRepeat: switch (m['askRepeat']) {
      final int r when r >= 0 && r < 3 => Repeat.values[r],
      _ => null,
    },
    askShuffle: m['askShuffle'] as bool?,
  );
}

/// A block of the decoded audio, for the oscilloscope: interleaved stereo floats (-1 to 1) at [rate] Hz.
class ScopeBlock {
  const ScopeBlock(this.samples, this.rate);
  final Float32List samples;
  final int rate;
}

/// Tags and stream details of a file that isn't FLAC, in the same shape as the Dart FLAC reader's.
class FileMeta {
  const FileMeta({
    this.sr = 0,
    this.bps = 0,
    this.dur = 0,
    this.kbps = 0,
    this.codec = '',
    this.tags = const {},
  });
  final int sr, bps;
  final double dur, kbps;
  final String codec; // "alac" for Apple Lossless
  final Map<String, String> tags; // upper-case keys: TITLE, ARTIST, ALBUMARTIST, ALBUM, DATE, TRACKNUMBER, DISCNUMBER,
  // GENRE (every value, a line apart), COMPILATION ("1")
}

/// How a recording was started: its rate, which of the phone's sources it came from ("measurement" on iOS,
/// "unprocessed" or "voice_recognition" on Android), the phone's model, and the microphone's own rate.
class RecordingStarted {
  const RecordingStarted({
    required this.rate,
    required this.source,
    required this.model,
    this.inputRate = 0,
  });
  final int rate, inputRate;
  final String source, model;
}

class FlacmnAudio {
  FlacmnAudio._();
  static final instance = FlacmnAudio._();

  static const _m = MethodChannel('flacmn_audio');
  static const _stateChannel = EventChannel('flacmn_audio/state');
  static const _scopeChannel = EventChannel('flacmn_audio/scope');
  static const _computersChannel = EventChannel('flacmn_audio/computers');
  static const _copyChannel = EventChannel('flacmn_audio/copy');

  late final Stream<EngineState> states = _stateChannel
      .receiveBroadcastStream()
      .map((e) => EngineState.fromMap(e as Map<Object?, Object?>))
      .asBroadcastStream();

  late final Stream<ScopeBlock> scope = _scopeChannel
      .receiveBroadcastStream()
      .map((e) {
        final m = e as Map<Object?, Object?>;
        return ScopeBlock(m['samples'] as Float32List, m['rate'] as int);
      })
      .asBroadcastStream();

  // ---- playback

  /// Replace the queue and start at [index], [position] seconds in. Files that follow each other with the same
  /// sample rate and channels play without a gap. [repeat]: what happens at the end of a song ([Repeat]).
  Future<void> setQueue(
    List<QueueItem> items, {
    int index = 0,
    double position = 0,
    bool play = true,
    Repeat repeat = Repeat.off,
  }) => _m.invokeMethod('setQueue', {
    'items': [for (final i in items) i.toMap()],
    'index': index,
    'position': position,
    'play': play,
    'repeat': repeat.index,
  });

  /// Change the queue without interrupting what's playing (Play Next, Add to Queue, a reorder); [index] is where the
  /// item that's playing now sits in [items].
  Future<void> updateQueue(
    List<QueueItem> items, {
    required int index,
    Repeat repeat = Repeat.off,
  }) => _m.invokeMethod('updateQueue', {
    'items': [for (final i in items) i.toMap()],
    'index': index,
    'repeat': repeat.index,
  });

  /// Repeat and shuffle changed in the app: [repeat] is what the engine does at a song's end, [shuffle] only what
  /// the lock screen shows (the queue is shuffled in Dart). [shownRepeat] is the lock screen's repeat mode, when the
  /// engine is told off only because the queue isn't all here yet.
  Future<void> setModes({
    required Repeat repeat,
    required bool shuffle,
    Repeat? shownRepeat,
  }) => _m.invokeMethod('setModes', {
    'repeat': repeat.index,
    'shuffle': shuffle,
    'shown': (shownRepeat ?? repeat).index,
  });

  /// The sleep timer, kept by the engine so it holds with the screen locked: pause [seconds] from now, the sound
  /// fading out over the last [fade] seconds; or pause at the end of the queue's item [stopAfter] (the end of the song
  /// or the album), ready at the next one. Neither: the timer is off. Its state says `slept` once when it pauses.
  Future<void> sleep({double? seconds, int? stopAfter, double fade = 5}) =>
      _m.invokeMethod('sleep', {
        'seconds': ?seconds,
        'stopAfter': ?stopAfter,
        'fade': fade,
      });

  Future<void> play() => _m.invokeMethod('play');
  Future<void> pause() => _m.invokeMethod('pause');
  Future<void> seek(double seconds) =>
      _m.invokeMethod('seek', {'position': seconds});
  Future<void> skipTo(int index) => _m.invokeMethod('skipTo', {'index': index});

  /// 0 to 1. The phone's own volume buttons still work on top of this.
  Future<void> setVolume(double v) =>
      _m.invokeMethod('setVolume', {'volume': v.clamp(0.0, 1.0)});

  /// The cover the lock screen shows for the current album (image bytes), or null for none.
  Future<void> setArtwork(Uint8List? image) =>
      _m.invokeMethod('setArtwork', {'image': image});

  // ---- music folders

  /// Let the user pick a folder in Files; it's remembered across launches. Null if they cancelled.
  Future<String?> pickFolder() => _m.invokeMethod<String>('pickFolder');

  /// The folders the app may read: each picked folder still reachable, and the app's own Documents folder (which
  /// shows in Files as On My iPhone > flacmn, so albums can be copied in from a computer).
  Future<List<String>> folders() async => [
    ...?(await _m.invokeListMethod<String>('folders')),
  ];

  Future<void> forgetFolder(String path) =>
      _m.invokeMethod('forgetFolder', {'path': path});

  /// Let the user pick an M3U or M3U8 playlist in Files: a copy the app may read (its file name kept), or null if they
  /// cancelled.
  Future<String?> pickPlaylist() => _m.invokeMethod<String>('pickPlaylist');

  /// Offer the file at [path] (an exported playlist) through the system's share sheet (iOS: Save to Files, AirDrop,
  /// Mail) or save sheet (Android). False if cancelled.
  Future<bool> exportFile(String path) async =>
      await _m.invokeMethod<bool>('exportFile', {'path': path}) ?? false;

  /// Ask iCloud Drive to download songs that are only placeholders on the phone so far.
  Future<void> download(List<String> paths) =>
      _m.invokeMethod('download', {'paths': paths});

  // ---- receiving albums from a computer

  /// Computers running flacmn on the home network, while listened to: each a map of id, name, host and port. The
  /// whole list is sent again whenever one appears or goes.
  Stream<List<Map<Object?, Object?>>> computers() => _computersChannel
      .receiveBroadcastStream()
      .map((e) => [for (final m in e as List) m as Map<Object?, Object?>]);

  /// Files copied by iOS's background downloader (iOS only; Copier.swift): {id, event: progress, got},
  /// {id, event: done} and {id, event: failed, status?, message, cancelled}.
  late final Stream<Map<Object?, Object?>> copyEvents = _copyChannel
      .receiveBroadcastStream()
      .map((e) => e as Map<Object?, Object?>)
      .asBroadcastStream();

  /// Hand files to the background downloader: each job {id, url, headers, part, from, pin?}. Each id's state:
  /// "queued", "pending" (already being fetched) or the outcome kept for it, as the events give it.
  Future<Map<Object?, Object?>> copyQueue(
    List<Map<String, Object?>> jobs, {
    String label = '',
  }) async =>
      await _m.invokeMethod<Map<Object?, Object?>>('copyQueue', {
        'jobs': jobs,
        'label': label,
      }) ??
      const {};

  /// Outcomes seen: the native side forgets them.
  Future<void> copyTake(List<String> ids) =>
      _m.invokeMethod('copyTake', {'ids': ids});

  /// Stop these background fetches, or all of them.
  Future<void> copyCancel([List<String>? ids]) =>
      _m.invokeMethod('copyCancel', {'ids': ids});

  /// Keep the screen on (while albums are copying, since iOS pauses the app when the phone locks).
  Future<void> keepAwake(bool on) => _m.invokeMethod('keepAwake', {'on': on});

  /// Ask iOS for time to finish a download (about 30 s) if the app is put in the background while nothing plays.
  Future<void> holdInBackground(bool on) =>
      _m.invokeMethod('holdInBackground', {'on': on});

  /// The app's own page in the phone's Settings (the microphone's switch, for Tune your room). False where it can't.
  Future<bool> openSettings() async {
    try {
      return await _m.invokeMethod<bool>('openSettings') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// iOS's own list of speakers (AirPlay speakers and TVs, Bluetooth, headphones), as its button would open it.
  /// False where it can't (Android).
  Future<bool> showOutputs() async {
    try {
      return await _m.invokeMethod<bool>('showOutputs') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Open the phone's file browser at [path], a folder of the app's own (iOS: the Files app, On My iPhone › flacmn).
  /// False where it can't (Android, for now).
  Future<bool> openFolder(String path) async {
    try {
      return await _m.invokeMethod<bool>('openFolder', {'path': path}) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  // ---- the microphone, for room tuning (spcmn/plans/room-tuning.md)

  /// Start recording: mono, 16-bit, 48 kHz, with the phone's own processing off (iOS: measurement mode; Android: the
  /// UNPROCESSED source where there is one, else VOICE_RECOGNITION). Asks for the microphone the first time. Pause
  /// the music first. Throws [PlatformException] (code `denied` when the microphone isn't allowed).
  Future<RecordingStarted> startRecording() async {
    final m =
        await _m.invokeMapMethod<String, Object?>('startRecording') ?? const {};
    return RecordingStarted(
      rate: m['rate'] as int? ?? 48000,
      source: m['source'] as String? ?? '',
      model: m['model'] as String? ?? '',
      inputRate: m['inputRate'] as int? ?? 0,
    );
  }

  /// Stop recording: the samples since [startRecording], little-endian 16-bit PCM.
  Future<Uint8List> stopRecording() async =>
      await _m.invokeMethod<Uint8List>('stopRecording') ?? Uint8List(0);

  /// The phone's name, shown on the computer when pairing.
  Future<String> deviceName() async =>
      await _m.invokeMethod<String>('deviceName') ?? 'iPhone';

  // ---- files that aren't FLAC

  Future<FileMeta?> readMeta(String path) async {
    final m = await _m.invokeMapMethod<String, Object?>('readMeta', {
      'path': path,
    });
    if (m == null) return null;
    return FileMeta(
      sr: m['sr'] as int? ?? 0,
      bps: m['bps'] as int? ?? 0,
      dur: (m['dur'] as num?)?.toDouble() ?? 0,
      kbps: (m['kbps'] as num?)?.toDouble() ?? 0,
      codec: m['codec'] as String? ?? '',
      tags: {
        for (final e in (m['tags'] as Map? ?? {}).entries)
          '${e.key}': '${e.value}',
      },
    );
  }

  /// The cover embedded in an MP3 or M4A file, or null.
  Future<Uint8List?> readArtwork(String path) =>
      _m.invokeMethod<Uint8List>('readArtwork', {'path': path});

  /// A song's shape from start to end, for the scrubber: [bins] equal slices of it, each its loudness (RMS, 0 to 1).
  /// The whole file is decoded, so this takes a moment; null if it can't be read.
  Future<Float32List?> waveform(String path, {int bins = 400}) =>
      _m.invokeMethod<Float32List>('waveform', {'path': path, 'bins': bins});
}
