/// Room tuning (spcmn/plans/room-tuning.md): the phone records flacmn deck's test sweeps at the listening seat and the
/// deck works out cuts for the room's bass peaks. This is the phone's side of the deck's room service
/// (flacmn-pi `piplayer/room/service.py`, whose docstring has the protocol). The deck tells the phone the service's port
/// in `/phone/info` (`room.port`), and the token from pairing with the deck opens it too: one pairing for both.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'receive.dart';

/// A refusal or failure from the room service, in its words (`{"detail": ...}`).
class RoomException implements Exception {
  RoomException(this.message, {this.status = 0});
  final String message;
  final int status; // 401: pair again; 409: a step out of order; 422: too loud, or the recording was unusable

  bool get tooLoud => status == 422;

  @override
  String toString() => message;
}

/// What a session asks of the phone (`POST /room/session`).
class RoomSession {
  const RoomSession({
    required this.positions,
    required this.rate,
    required this.quietSeconds,
    required this.playSeconds,
    this.levelSeconds = 3.5,
    this.repeat = false,
    this.simulated = false,
  });
  final int positions, rate;
  final double quietSeconds, playSeconds; // how long to record the quiet; how long the deck takes to play a sweep
  final double levelSeconds; // how long the level check's short sweep takes
  final bool repeat; // the first spot is measured twice (a deck that checks the hold)
  final bool simulated; // a simulated room (no speaker): the deck gives the recordings

  static RoomSession fromJson(Map<String, Object?> j) => RoomSession(
    positions: (j['positions'] as num).toInt(),
    rate: (j['rate'] as num).toInt(),
    quietSeconds: (j['quiet_seconds'] as num?)?.toDouble() ?? 3,
    playSeconds: (j['play_seconds'] as num?)?.toDouble() ?? 9.5,
    levelSeconds: (j['level_seconds'] as num?)?.toDouble() ?? 3.5,
    repeat: j['repeat'] == true,
    simulated: j['simulated'] == true,
  );
}

/// One proposed cut: a peaking filter at [freq] Hz, [gain] dB (always below 0), of width [q].
typedef RoomCut = ({double freq, double gain, double q});

/// The result (`GET /room/result`): the curves at 1/6 octave, 0 dB at the speakers' own level in 200 Hz–2 kHz, the
/// cuts, how much flatter each position gets, and the room report.
class RoomResult {
  const RoomResult({
    required this.freqs,
    required this.before,
    required this.after,
    required this.cuts,
    required this.flatness,
    required this.notes,
    required this.report,
    required this.complete,
    this.lowHz,
    this.seatBefore,
    this.seatAfter,
    this.seatFlatness,
  });
  final List<double> freqs, before, after;
  final double? lowHz; // the lowest note this phone's microphone could be trusted with
  final List<double>? seatBefore, seatAfter; // the seat measured without and with the cuts (measured, not worked out)
  final ({double before, double after})? seatFlatness;
  final List<RoomCut> cuts;
  final List<({double before, double after})> flatness; // RMS dB from flat over 20–300 Hz, each position
  final List<String> notes;
  final Map<String, Object?> report;
  final bool complete;

  static List<double> _nums(Object? l) => [for (final v in l as List? ?? const []) (v as num).toDouble()];

  static RoomResult fromJson(Map<String, Object?> j) => RoomResult(
    freqs: _nums(j['freqs']),
    before: _nums(j['before']),
    after: _nums(j['after']),
    cuts: [
      for (final f in j['filters'] as List? ?? const [])
        (
          freq: ((f as Map)['freq'] as num).toDouble(),
          gain: (f['gain'] as num).toDouble(),
          q: (f['q'] as num).toDouble(),
        ),
    ],
    flatness: [
      for (final f in j['flatness'] as List? ?? const [])
        (before: ((f as Map)['before'] as num).toDouble(), after: (f['after'] as num).toDouble()),
    ],
    notes: [for (final n in j['notes'] as List? ?? const []) '$n'],
    report: Map<String, Object?>.from(j['report'] as Map? ?? const {}),
    complete: j['complete'] == true,
    lowHz: (j['low_hz'] as num?)?.toDouble(),
    seatBefore: j['measured_after'] is Map ? _nums((j['measured_after'] as Map)['before']) : null,
    seatAfter: j['measured_after'] is Map ? _nums((j['measured_after'] as Map)['after']) : null,
    seatFlatness: switch (j['measured_after']) {
      {'flatness': {'before': final num b, 'after': final num a}} => (before: b.toDouble(), after: a.toDouble()),
      _ => null,
    },
  );

  /// The room report's sentences worth showing: its character, then its tips.
  List<String> get sentences => [
    if (report['character'] case {'text': final String t} when t.isNotEmpty) t,
    for (final t in report['tips'] as List? ?? const [])
      if (t is Map && t['text'] is String) t['text'] as String else if (t is String) t,
  ];
}

/// The correction the deck keeps (`GET /room/current`): whether there is one, whether it is on, when it was measured,
/// its cuts, and the result as it was when it was kept (null for one kept before the deck kept results: cuts only).
class RoomCurrent {
  const RoomCurrent({required this.saved, required this.on, required this.cuts, this.measured, this.result});
  final bool saved, on;
  final List<RoomCut> cuts;
  final DateTime? measured;
  final RoomResult? result;

  static RoomCurrent fromJson(Map<String, Object?> j) {
    final r = j['result'];
    final m = j['measured'];
    return RoomCurrent(
      saved: j['saved'] == true,
      on: j['on'] == true,
      cuts: [
        for (final f in j['filters'] as List? ?? const [])
          (
            freq: ((f as Map)['freq'] as num).toDouble(),
            gain: (f['gain'] as num).toDouble(),
            q: (f['q'] as num).toDouble(),
          ),
      ],
      measured: m is num ? DateTime.fromMillisecondsSinceEpoch((m * 1000).round()) : null,
      result: r is Map ? RoomResult.fromJson(Map<String, Object?>.from(r)) : null,
    );
  }
}

/// Little-endian 16-bit mono PCM as a WAV file, as the room service reads it.
Uint8List wavFile(Uint8List pcm16, int rate) {
  final n = pcm16.length & ~1;
  final b = ByteData(44 + n);
  void tag(int at, String s) {
    for (var i = 0; i < 4; i++) {
      b.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  b.setUint32(4, 36 + n, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  b.setUint32(16, 16, Endian.little);
  b.setUint16(20, 1, Endian.little); // PCM
  b.setUint16(22, 1, Endian.little); // mono
  b.setUint32(24, rate, Endian.little);
  b.setUint32(28, rate * 2, Endian.little);
  b.setUint16(32, 2, Endian.little);
  b.setUint16(34, 16, Endian.little);
  tag(36, 'data');
  b.setUint32(40, n, Endian.little);
  final out = b.buffer.asUint8List();
  out.setRange(44, 44 + n, pcm16);
  return out;
}

class RoomClient {
  /// The room service of [deck], at its host and [port] (from its `/phone/info`), with the deck's [token].
  RoomClient(this.deck, {required this.port, required this.token, HttpClient? http}) : _http = http ?? HttpClient();
  final Computer deck;
  final int port;
  final String token;
  final HttpClient _http;

  Uri _uri(String path, [Map<String, String>? query]) =>
      Uri(scheme: 'http', host: deck.host, port: port, path: path, queryParameters: query);

  Future<Object?> _call(
    String method,
    String path, {
    Object? json,
    Uint8List? wav,
    Map<String, String>? query,
    Duration wait = const Duration(seconds: 20),
  }) async {
    final HttpClientResponse res;
    final String text;
    try {
      final req = await _http.openUrl(method, _uri(path, query)).timeout(const Duration(seconds: 10));
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      final body = wav ?? (json == null ? Uint8List(0) : utf8.encode(jsonEncode(json)));
      req.headers.contentType = wav != null ? ContentType('audio', 'wav') : ContentType.json;
      req.contentLength = body.length; // not chunked: the deck's server (Python's) reads by length only
      req.add(body);
      res = await req.close().timeout(wait);
      text = await utf8.decodeStream(res).timeout(wait);
    } on TimeoutException {
      throw RoomException('${shownName(deck.name)} stopped answering.');
    } on SocketException {
      throw RoomException('Can\'t reach ${shownName(deck.name)} on this Wi-Fi.');
    } on HttpException {
      throw RoomException('Can\'t reach ${shownName(deck.name)} on this Wi-Fi.');
    }
    Object? j;
    try {
      j = text.isEmpty ? null : jsonDecode(text);
    } on FormatException {
      j = null;
    }
    if (res.statusCode != 200) {
      final detail = j is Map && j['detail'] is String ? j['detail'] as String : null;
      if (res.statusCode == 401) {
        throw RoomException(detail ?? 'Pair with ${shownName(deck.name)} again.', status: 401);
      }
      throw RoomException(detail ?? '${shownName(deck.name)} answered ${res.statusCode}.', status: res.statusCode);
    }
    return j;
  }

  Map<String, Object?> _map(Object? j) => Map<String, Object?>.from(j as Map);

  /// Start a session of [positions] spots (the deck's own number when null), saying which phone and microphone
  /// source measure, so a phone that measures badly can be told apart later.
  Future<RoomSession> start({int? positions, String model = '', String source = '', bool repeat = true}) async =>
      RoomSession.fromJson(
        _map(
          await _call(
            'POST',
            '/room/session',
            json: {
              'positions': ?positions,
              'repeat': repeat,
              if (model.isNotEmpty || source.isNotEmpty) 'phone': {'model': model, 'source': source},
            },
          ),
        ),
      );

  /// The room's quiet, recorded first. Answers the noise level in dB.
  Future<double> quiet(Uint8List wav) async =>
      ((_map(await _call('POST', '/room/recording', wav: wav, query: {'kind': 'quiet'})))['noise_db'] as num)
          .toDouble();

  /// Play the sweep for the next position; answers once it, and the room's echo, have ended (about 9.5 s).
  /// [repeat]: the deck wants the first spot again, to check the phone is held still.
  Future<({int position, int of, bool repeat})> play() async {
    final j = _map(await _call('POST', '/room/play', wait: const Duration(seconds: 60)));
    return (position: (j['position'] as num).toInt(), of: (j['of'] as num).toInt(), repeat: j['repeat'] == true);
  }

  /// The level check: the deck plays a short sweep (about 3.5 s) for [levelRecording].
  Future<void> playLevel() => _call('POST', '/room/play', query: {'kind': 'level'}, wait: const Duration(seconds: 60));

  /// The level check's recording: [verdict] is up, down or good, [message] the sentence to show.
  Future<({String verdict, String message})> levelRecording(Uint8List wav) async {
    final j = _map(
      await _call('POST', '/room/recording', wav: wav, query: {'kind': 'level'}, wait: const Duration(seconds: 60)),
    );
    return (verdict: '${j['verdict']}', message: '${j['message'] ?? ''}');
  }

  /// The sweep through the proposed cuts, at the seat: what they do, measured.
  Future<void> playAfter() => _call('POST', '/room/play', query: {'kind': 'after'}, wait: const Duration(seconds: 60));

  Future<void> afterRecording(Uint8List wav) =>
      _call('POST', '/room/recording', wav: wav, query: {'kind': 'after'}, wait: const Duration(seconds: 60));

  /// The blind A/B: the deck picks at random which of A and B has the cuts, and says only once one is picked.
  Future<void> abStart() => _call('POST', '/room/ab/start');

  Future<void> abPlay(String side) => _call('POST', '/room/ab/play', json: {'side': side});

  /// Pick the side that sounds better: the cuts stay on only if it was the corrected one.
  Future<({bool kept, String corrected, String message})> abPick(String side) async {
    final j = _map(await _call('POST', '/room/ab/pick', json: {'side': side}));
    return (kept: j['kept'] == true, corrected: '${j['corrected']}', message: '${j['message'] ?? ''}');
  }

  /// The recording of the sweep just played. Throws [RoomException] with [RoomException.tooLoud] when the room was
  /// too loud, or when the first spot measured twice didn't agree: that position can be done again.
  Future<({int position, int of, double snr})> sweep(Uint8List wav) async {
    final j = _map(
      await _call('POST', '/room/recording', wav: wav, query: {'kind': 'sweep'}, wait: const Duration(seconds: 60)),
    );
    return (
      position: (j['position'] as num).toInt(),
      of: (j['of'] as num).toInt(),
      snr: (j['snr_db'] as num).toDouble(),
    );
  }

  Future<RoomResult> result() async =>
      RoomResult.fromJson(_map(await _call('GET', '/room/result', wait: const Duration(seconds: 60))));

  /// Keep the cuts: the deck writes them for CamillaDSP and switches the correction on. Answers its message.
  Future<({bool on, String message})> apply() async {
    final j = _map(await _call('POST', '/room/apply'));
    return (on: j['applied'] == true, message: '${j['message'] ?? ''}');
  }

  Future<String> off() async => '${_map(await _call('POST', '/room/off'))['message'] ?? ''}';

  /// The correction the deck keeps. A deck from before it kept one answers 404: no correction to show.
  Future<RoomCurrent> current() async {
    try {
      return RoomCurrent.fromJson(_map(await _call('GET', '/room/current')));
    } on RoomException catch (e) {
      if (e.status == 404) return const RoomCurrent(saved: false, on: false, cuts: []);
      rethrow;
    }
  }

  /// Switch the kept correction on again. Answers the deck's message.
  Future<String> on() async => '${_map(await _call('POST', '/room/on'))['message'] ?? ''}';

  /// Switch the correction off and forget it: the deck plays bit-perfect again, until the room is tuned again.
  Future<String> remove() async => '${_map(await _call('POST', '/room/remove'))['message'] ?? ''}';

  /// A simulated room only: what the phone would have recorded ([kind] quiet or sweep), so the whole exchange can be
  /// tried with no speaker.
  Future<Uint8List> simulated(String kind) async {
    final req = await _http.openUrl('GET', _uri('/room/sim/recording', {'kind': kind}));
    req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    final res = await req.close();
    final b = BytesBuilder(copy: false);
    await res.forEach(b.add);
    if (res.statusCode != 200) {
      throw RoomException('No simulated recording (${res.statusCode}).', status: res.statusCode);
    }
    return b.takeBytes();
  }

  void close() => _http.close(force: true);
}
