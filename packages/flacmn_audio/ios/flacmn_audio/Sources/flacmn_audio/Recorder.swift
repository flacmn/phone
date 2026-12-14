import AVFoundation
import Flutter

/// The microphone, for room tuning (spcmn/plans/room-tuning.md, "The microphone"): mono 16-bit PCM at 48 kHz, in
/// measurement mode, which turns off iOS's automatic gain and the microphone's high-pass filter. The music should
/// be paused first (the Dart side does it); afterwards the session goes back to playback, as Player set it.
///
/// `start` asks for the microphone if it hasn't been allowed yet, and answers once recording has begun (or with an
/// error). `stop` answers with the samples as little-endian Int16 bytes.
final class Recorder {
  static let rate = 48_000.0
  private let engine = AVAudioEngine()
  private var converter: AVAudioConverter?
  private let lock = NSLock()
  private var data = Data()
  private var recording = false

  func start(_ result: @escaping FlutterResult) {
    let ask: (@escaping (Bool) -> Void) -> Void = { done in
      if #available(iOS 17.0, *) {
        AVAudioApplication.requestRecordPermission(completionHandler: done)
      } else {
        AVAudioSession.sharedInstance().requestRecordPermission(done)
      }
    }
    ask { allowed in
      DispatchQueue.main.async {
        guard allowed else {
          result(FlutterError(code: "denied", message: "flacmn isn't allowed to use the microphone. Allow it in "
                              + "Settings › flacmn.", details: nil))
          return
        }
        do {
          result(try self.begin())
        } catch {
          self.restore()
          result(FlutterError(code: "record", message: "Couldn't start recording: \(error.localizedDescription)",
                              details: nil))
        }
      }
    }
  }

  private func begin() throws -> [String: Any] {
    if recording { _ = finish() }
    let session = AVAudioSession.sharedInstance()
    try session.setCategory(.record, mode: .measurement, options: [])
    try session.setPreferredSampleRate(Recorder.rate)
    try session.setActive(true)
    let input = engine.inputNode
    let from = input.outputFormat(forBus: 0)
    guard from.sampleRate > 0, let to = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Recorder.rate,
                                                       channels: 1, interleaved: true),
          let conv = AVAudioConverter(from: from, to: to) else {
      throw NSError(domain: "flacmn", code: 1, userInfo: [NSLocalizedDescriptionKey: "no microphone"])
    }
    if from.channelCount > 1 { conv.channelMap = [0] }   // the first microphone only, never a mix of several
    converter = conv
    lock.withLock { data = Data(capacity: Int(Recorder.rate) * 2 * 12) }
    input.installTap(onBus: 0, bufferSize: 4096, format: from) { [weak self] buffer, _ in
      self?.take(buffer, to: to)
    }
    engine.prepare()
    try engine.start()
    recording = true
    return ["rate": Int(Recorder.rate), "source": "measurement", "inputRate": Int(from.sampleRate),
            "model": Recorder.model()]
  }

  private func take(_ buffer: AVAudioPCMBuffer, to: AVAudioFormat) {
    guard let conv = converter else { return }
    let cap = AVAudioFrameCount(Double(buffer.frameLength) * to.sampleRate / buffer.format.sampleRate) + 64
    guard let out = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: cap) else { return }
    var given = false
    var err: NSError?
    conv.convert(to: out, error: &err) { _, status in
      if given {
        status.pointee = .noDataNow
        return nil
      }
      given = true
      status.pointee = .haveData
      return buffer
    }
    guard err == nil, out.frameLength > 0, let p = out.int16ChannelData else { return }
    let bytes = Data(bytes: p[0], count: Int(out.frameLength) * 2)
    lock.withLock { data.append(bytes) }
  }

  func stop(_ result: @escaping FlutterResult) {
    result(FlutterStandardTypedData(bytes: finish()))
  }

  private func finish() -> Data {
    if recording {
      engine.inputNode.removeTap(onBus: 0)
      engine.stop()
      recording = false
    }
    converter = nil
    restore()
    return lock.withLock { let d = data; data = Data(); return d }
  }

  /// Back to playback, as Player sets it (long-form audio, for AirPlay 2).
  private func restore() {
    let session = AVAudioSession.sharedInstance()
    try? session.setActive(false, options: .notifyOthersOnDeactivation)
    try? session.setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
  }

  /// The phone's model ("iPhone15,2"), sent with each session so phones that measure badly can be told apart.
  static func model() -> String {
    var info = utsname()
    uname(&info)
    return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
  }
}
