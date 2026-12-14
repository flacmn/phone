import AVFoundation
import Flutter

/// A whole song's shape, for Now playing's scrubber: the file decoded once, start to end, and cut into `bins` equal
/// slices, each the loudness (RMS of its channels) of its part of the song. Off the main thread, one song at a time;
/// a song takes a fraction of a second. The app scales it and keeps it (lib/app/collection.dart, `waveform`).
enum Waveform {
  private static let queue = DispatchQueue(label: "flacmn_audio.waveform", qos: .userInitiated)

  static func read(path: String, bins: Int, _ result: @escaping FlutterResult) {
    queue.async {
      let levels = self.levels(URL(fileURLWithPath: path), bins: max(1, bins))
      let out = levels.map { l in FlutterStandardTypedData(float32: l.withUnsafeBufferPointer { Data(buffer: $0) }) }
      DispatchQueue.main.async { result(out) }
    }
  }

  static func levels(_ url: URL, bins: Int) -> [Float32]? {
    guard let f = try? AVAudioFile(forReading: url), f.length > 0,
          let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 1 << 16) else { return nil }
    let total = f.length, channels = Int(f.processingFormat.channelCount)
    var out = [Float32](repeating: 0, count: bins)
    var bin = 0, sum = 0.0, count = 0
    var end = total / AVAudioFramePosition(bins)              // the first frame of the next slice
    var frame: AVAudioFramePosition = 0
    while frame < total {
      guard (try? f.read(into: buf)) != nil, buf.frameLength > 0, let data = buf.floatChannelData else { break }
      for i in 0..<Int(buf.frameLength) {
        while frame >= end && bin < bins - 1 {                 // this slice is done: on to the next
          out[bin] = count > 0 ? Float32((sum / Double(count)).squareRoot()) : 0
          bin += 1
          sum = 0
          count = 0
          end = total * AVAudioFramePosition(bin + 1) / AVAudioFramePosition(bins)
        }
        var s: Float = 0
        for c in 0..<channels { s += data[c][i] * data[c][i] }
        sum += Double(s / Float(channels))
        count += 1
        frame += 1
      }
    }
    if count > 0 { out[bin] = Float32((sum / Double(count)).squareRoot()) }
    return out
  }
}
