/// The scrubber's waveform: a song's loudness from start to end, as the plugin reads it (the RMS of equal slices of
/// the song, `Waveform.swift`), scaled for drawing and gathered into as many bars as the scrubber has room for.
library;

import 'dart:math' as math;
import 'dart:typed_data';

/// [raw] scaled so the song's loudest slice is 1, on a gentle curve (x^0.8) so quiet passages still show.
Float32List waveShape(Float32List raw) {
  var mx = 0.0;
  for (final v in raw) {
    if (v.isFinite && v > mx) mx = v;
  }
  final out = Float32List(raw.length);
  if (mx <= 0) return out;
  for (var i = 0; i < raw.length; i++) {
    out[i] = raw[i].isFinite ? math.pow((raw[i] / mx).clamp(0.0, 1.0), 0.8).toDouble() : 0;
  }
  return out;
}

/// [shape] as [n] bars, each the loudest slice it covers, so a sharp beat isn't averaged away.
List<double> waveBars(Float32List shape, int n) {
  if (shape.isEmpty || n <= 0) return List.filled(math.max(0, n), 0);
  return [
    for (var b = 0; b < n; b++)
      () {
        final from = b * shape.length ~/ n, to = math.max(from + 1, (b + 1) * shape.length ~/ n);
        var v = 0.0;
        for (var i = from; i < to; i++) {
          v = math.max(v, shape[i]);
        }
        return v;
      }(),
  ];
}
