import Accelerate
import AVFoundation
import Flutter
import MediaPlayer
import UIKit

/// The play queue, on AVAudioEngine. Files go on one player node, and in a file's last few seconds the next one is
/// scheduled behind it, so files with the same sample rate and channels follow each other without a gap. Scheduling
/// late leaves the queue free to change (Play Next, a reorder) without stopping what's playing. A change of format
/// reconnects the node (a short gap). A tap on the main mixer sends the decoded samples to Dart for the oscilloscope.
/// A song still arriving from flacmn deck (a FLAC, or an AAC copy as ADTS, whose `partial` file is growing) is fed to
/// the node a few seconds at a time instead ([Feed]); when the song runs ahead of its download the node pauses until
/// more is here (`buffering`). An ADTS copy says in an ID3 tag how many silent frames the encoder put first and how
/// long the song is (`iTunSMPB`, [Source]); they're skipped, so songs follow each other without a gap as from an .m4a.
/// A song with a ReplayGain other than 1 (`Item.gain`, worked out in Dart from its tags) goes through a [Feed] too, its
/// samples scaled as they're read, so each song's gain starts and stops on its own first and last sample and songs
/// still follow each other without a gap; a song at 1 is scheduled from its file as before. A [Feed] reads and scales
/// on a serial queue of its own (`decoding`), a few chunks ahead; the main thread only schedules what's ready.
/// Repeat (2026-12-04): at a song's end the next one is the queue's next, the first after the last (repeat all), or
/// the same song again (repeat one), scheduled behind it the same way, so a loop is as gapless as the queue. The sleep
/// timer is kept here too, not in Dart, so it holds with the screen locked: a time (the sound fading out over its last
/// seconds, then a pause) or the end of a given item (the song or the album), where the next isn't scheduled.
/// Everything else here runs on the main thread; the node's callbacks hop back to it.
final class Player {
  /// What follows a song's end: 0 the next (none after the last), 1 the next and the first after the last, 2 itself.
  enum Repeat: Int { case off = 0, all = 1, one = 2 }

  struct Item {
    let url: URL
    let partial: URL?                        // where the song is arriving while `url` isn't here yet (FLAC, ADTS)
    let title, artist, album: String
    let gain: Float                          // its samples are played at this factor (ReplayGain); 1 as they are

    init?(_ m: [String: Any]) {
      guard let path = m["path"] as? String else { return nil }
      url = URL(fileURLWithPath: path)
      partial = (m["partial"] as? String).map { URL(fileURLWithPath: $0) }
      title = m["title"] as? String ?? url.deletingPathExtension().lastPathComponent
      artist = m["artist"] as? String ?? ""
      album = m["album"] as? String ?? ""
      let g = (m["gain"] as? NSNumber)?.floatValue ?? 1
      gain = g.isFinite && g > 0 ? g : 1
    }
  }

  /// A song's file and the part of it that is the song: all of it, except an ADTS copy from flacmn deck, whose tag
  /// says to skip the encoder's priming and stop at the song's length (an ADTS stream can't say so itself, and
  /// AVAudioFile plays it all). Positions here (`from`, `length`) count from the song's start.
  struct Source {
    let file: AVAudioFile
    let start: AVAudioFramePosition          // the file's frame the song starts at
    let length: AVAudioFramePosition         // the song's frames: from the header, so known before it has all come

    init(_ f: AVAudioFile, url: URL) {
      file = f
      if let (priming, frames) = Source.gapless(url) {
        start = priming
        length = frames
      } else {
        start = 0
        length = f.length
      }
    }

    var sampleRate: Double { file.processingFormat.sampleRate }

    /// (priming, length) from the `iTunSMPB` note in the ID3 tag an ADTS file starts with, or nil.
    static func gapless(_ url: URL) -> (AVAudioFramePosition, AVAudioFramePosition)? {
      guard url.lastPathComponent.hasSuffix(".aac") || url.lastPathComponent.hasSuffix(".aac.part"),
            let h = try? FileHandle(forReadingFrom: url) else { return nil }
      defer { try? h.close() }
      guard let head = try? h.read(upToCount: 10), head.count == 10, head.starts(with: Array("ID3".utf8)) else { return nil }
      let size = Int(head[6]) << 21 | Int(head[7]) << 14 | Int(head[8]) << 7 | Int(head[9])
      guard size < 1 << 16, let tag = try? h.read(upToCount: size), tag.count == size,
            let at = tag.range(of: Data("iTunSMPB\0".utf8)) else { return nil }
      let text = String(decoding: tag[at.upperBound...].prefix(while: { $0 != 0 }), as: UTF8.self)
      let f = text.split(separator: " ").compactMap { Int64($0, radix: 16) }
      guard f.count >= 4, f[3] > 0 else { return nil }
      return (f[1], f[3])
    }
  }

  /// A file scheduled on the node: which queue item, the node sample time it begins at, and where in the song. A song
  /// still arriving has a [Feed], which schedules it bit by bit.
  private struct Segment {
    let id: Int
    var index: Int
    let nodeStart: AVAudioFramePosition
    let fileStart: AVAudioFramePosition
    let file: Source
    let feed: Feed?
  }

  /// Schedules a song that's still arriving, a chunk at a time, as far as its file has got. A FLAC's header (an ADTS
  /// copy's tag) gives its length, so it opens with only its start here; a file object stops at the end it saw, so the
  /// file is opened again (a fraction of a millisecond, sample-exact for both, checked on a Mac) to read what has come
  /// since, from the frame it got to. A song here whole that has a ReplayGain is fed the same way. Reading (and the
  /// gain) is on the `decoding` queue, [readAhead] chunks ahead of what's scheduled; what both sides share is under
  /// a lock.
  private final class Feed {
    let item: Item
    let arriving: Bool                       // still coming from flacmn deck; else a whole song with a gain
    let start: AVAudioFramePosition          // the file's frame the song starts at ([Source])
    var next: AVAudioFramePosition           // the next frame to schedule, in the song (main thread)
    var ended = false                        // its last buffer is scheduled, with the segment's completion (main)

    // shared between the main thread and the decoding queue, under [lock]
    private let lock = NSLock()
    private var _end: AVAudioFramePosition
    private var ready: [AVAudioPCMBuffer] = []   // read and scaled, not yet scheduled
    private var busy = false                 // a read is under way on the decoding queue

    // the decoding queue's own
    private var decoded: AVAudioFramePosition    // the next frame to read
    private var reader: AVAudioFile?
    private let buffer: AVAudioPCMBuffer?

    init(_ item: Item, _ s: Source, from: AVAudioFramePosition, arriving: Bool) {
      self.item = item
      self.arriving = arriving
      _end = s.length
      start = s.start
      next = from
      decoded = from
      reader = s.file
      buffer = AVAudioPCMBuffer(pcmFormat: s.file.processingFormat, frameCapacity: AVAudioFrameCount(s.sampleRate / 2))
    }

    var end: AVAudioFramePosition { lock.withLock { _end } }
    var done: Bool { next >= end }

    /// A chunk read ahead, to schedule now (main thread), or nil when none is ready yet.
    func take() -> AVAudioPCMBuffer? {
      lock.withLock {
        guard !ready.isEmpty else { return nil }
        let b = ready.removeFirst()
        next += AVAudioFramePosition(b.frameLength)
        return b
      }
    }

    /// Read ahead on [queue] until [keep] chunks are ready (or the file hasn't got further yet), then call [then] on
    /// the main thread. One read at a time; asked again while one runs, it does nothing.
    func fill(on queue: DispatchQueue, keep: Int, then: @escaping () -> Void) {
      let go: Bool = lock.withLock {
        guard !busy, ready.count < keep, decoded < _end else { return false }
        busy = true
        return true
      }
      guard go else { return }
      queue.async { [self] in
        while lock.withLock({ ready.count < keep }), let b = read() {
          lock.withLock { ready.append(b) }
          DispatchQueue.main.async(execute: then)   // the first chunk starts a song: not held for the rest
        }
        let finished = lock.withLock {
          busy = false
          return decoded >= _end
        }
        if finished { DispatchQueue.main.async(execute: then) }   // a song shorter than it said: ended there
      }
    }

    /// The next chunk, scaled by the song's gain, or nil when the file hasn't got that far yet. The song itself once
    /// it's whole, else the part. On the decoding queue only.
    private func read() -> AVAudioPCMBuffer? {
      guard let buffer else { return nil }
      var end = lock.withLock { _end }
      guard decoded < end else { return nil }
      for attempt in 0..<2 {
        if reader == nil || attempt == 1 {
          if let whole = try? AVAudioFile(forReading: item.url) {
            reader = whole
            end = lock.withLock {              // all here: never wait for frames it hasn't got
              _end = min(_end, max(decoded, whole.length - start))
              return _end
            }
            if decoded >= end { return nil }
          } else {
            reader = item.partial.flatMap { try? AVAudioFile(forReading: $0) }
          }
        }
        guard let r = reader else { return nil }
        do {
          r.framePosition = start + decoded
          try r.read(into: buffer, frameCount: AVAudioFrameCount(min(end - decoded, AVAudioFramePosition(buffer.frameCapacity))))
          guard buffer.frameLength > 0, let out = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength) else { continue }
          out.frameLength = buffer.frameLength
          var gain = item.gain
          for c in 0..<Int(buffer.format.channelCount) {
            if gain == 1 {
              out.floatChannelData![c].update(from: buffer.floatChannelData![c], count: Int(buffer.frameLength))
            } else {                         // the song's ReplayGain, on every sample of it and no other song's
              vDSP_vsmul(buffer.floatChannelData![c], 1, &gain, out.floatChannelData![c], 1, vDSP_Length(buffer.frameLength))
            }
          }
          decoded += AVAudioFramePosition(out.frameLength)
          return out
        } catch {
          continue                           // the end it saw: open it again for what has come since
        }
      }
      return nil
    }
  }

  private let engine = AVAudioEngine()
  private let node = AVAudioPlayerNode()
  private let state: Sink
  private let scope: Sink
  private var items: [Item] = []
  private var index = 0
  private var file: Source?                  // the current item's file
  private var connected: AVAudioFormat?      // the format the node is connected with
  private var segments: [Segment] = []       // scheduled since the node last started, oldest first
  private var nextNodeStart: AVAudioFramePosition = 0
  private var nextSegmentId = 0
  private let lookahead: Double = 10         // seconds before a file's end that the next one is scheduled
  private let fed: Double = 6                // seconds of a song still arriving kept scheduled ahead
  private let resume: Double = 2             // seconds of it to have before carrying on after running dry
  private let resumeWhole: Double = 0.4      // the same for a whole song with a gain, read here as fast as it's asked
  private let readAhead = 4                  // half-second chunks a [Feed] keeps read ahead of what's scheduled
  /// Where [Feed]s read and scale their songs: off the main thread, one chunk at a time, in order.
  private let decoding = DispatchQueue(label: "flacmn.feed", qos: .userInitiated)
  private var generation = 0                 // bumped on every stop, so callbacks from old schedules are ignored
  private var playing = false
  private var buffering = false              // playing, but waiting for more of a song that's still arriving
  private var held: AVAudioFramePosition?    // the node's place while it's paused
  private var lastPosition: Double = 0       // seconds into the current item, kept up to date while playing
  private var resumeAfterInterruption = false
  private var timer: Timer?
  private var artwork: MPMediaItemArtwork?
  private var error: String?
  private var repeatMode: Repeat = .off       // what the engine does (off while the app hasn't the whole queue here)
  private var shownRepeat: Repeat = .off      // what the lock screen shows
  private var shuffled = false                // only shown: the queue is shuffled in Dart
  private var stopAfter: Int?                 // sleep: pause at the end of this item
  private var sleepAt: Date?                  // sleep: pause at this time, fading out over [sleepFade] before it
  private var sleepFade: Double = 5
  private var sleepTimer: Timer?
  private var once: [String: Any] = [:]       // said with the next state only (slept, the lock screen's asks)

  var volume: Float = 1 {
    didSet { node.volume = volume }
  }

  init(state: Sink, scope: Sink) {
    self.state = state
    self.scope = scope
    engine.attach(node)
    installTap()
    // long-form audio: AirPlay 2 to speakers and TVs straight from the engine (the output picker on Now playing)
    try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
    setUpRemoteCommands()
    observe()
  }

  // MARK: - the queue

  func setQueue(_ items: [Item], index: Int, position: Double, play: Bool, repeat r: Repeat? = nil) {
    if let r { repeatMode = r }
    self.items = items
    self.index = max(0, min(index, items.count - 1))
    start(at: position, play: play)
  }

  /// Change the queue around the item that's playing (Play Next, Add to Queue, a reorder) without interrupting it;
  /// [newIndex] is where that item now sits. If the file already scheduled behind it is no longer next (only in its
  /// last few seconds), the current one restarts where it is, which is a short gap.
  func updateQueue(_ new: [Item], index asked: Int, repeat r: Repeat? = nil) {
    if let r { repeatMode = r }
    // the app's idea of the item playing can be a moment behind (Next pressed just before a song from flacmn deck
    // arrived and was added): find the item playing in the new queue, nearest where the app put it, rather than
    // starting the app's item over, paused, which looked like the player freezing on Next
    guard items.indices.contains(index),
          let newIndex = new.indices.filter({ new[$0].url == items[index].url })
            .min(by: { abs($0 - asked) < abs($1 - asked) }) else {
      setQueue(new, index: max(0, min(asked, new.count - 1)), position: 0, play: playing, repeat: r)
      return
    }
    let old = items, shift = newIndex - index
    items = new
    index = newIndex
    var stale = false
    for k in segments.indices {
      let ni = segments[k].index + shift
      // a song scheduled behind the one playing at another gain is scheduled again; the one playing keeps its own
      if new.indices.contains(ni), new[ni].url == old[segments[k].index].url,
         k == 0 || new[ni].gain == old[segments[k].index].gain {
        segments[k].index = ni
      } else {
        stale = true
      }
    }
    if stale || !scheduledAsWanted() {
      start(at: currentPosition().seconds, play: playing)
    } else {
      scheduleNextIfDue()
      sendState()
      updateNowPlaying()
    }
  }

  func play() {
    guard !items.isEmpty else { return }
    if segments.isEmpty {                    // after the end of the queue, or after the engine was reset
      start(at: lastPosition, play: true)
      return
    }
    let session = AVAudioSession.sharedInstance()
    if let rate = file?.file.fileFormat.sampleRate {
      try? session.setPreferredSampleRate(rate)   // play hi-res at its own rate where the output can (a USB DAC)
    }
    do {
      try session.setActive(true)
      if !engine.isRunning { try engine.start() }
    } catch {
      self.error = "Couldn't start audio: \(error.localizedDescription)"
      sendState()
      return
    }
    feed()
    buffering = fedAhead().map { $0 < resumeAt() } ?? false
    if !buffering { playNode() }
    playing = true
    startTimer()
    sendState()
    updateNowPlaying()
  }

  func pause() {
    lastPosition = currentPosition().seconds
    pauseNode()
    engine.pause()
    playing = false
    buffering = false
    stopTimer()
    sendState()
    updateNowPlaying()
  }

  func seek(to seconds: Double) {
    start(at: seconds, play: playing)
  }

  func skip(to i: Int) {
    guard !items.isEmpty else { return }
    index = max(0, min(i, items.count - 1))
    start(at: 0, play: playing)
  }

  /// Repeat and shuffle from the app: [r] is what the engine does, [shown] what the lock screen shows.
  func setModes(repeat r: Repeat, shown: Repeat, shuffle: Bool) {
    repeatMode = r
    shownRepeat = shown
    shuffled = shuffle
    let c = MPRemoteCommandCenter.shared()
    c.changeRepeatModeCommand.currentRepeatType = shown == .one ? .one : shown == .all ? .all : .off
    c.changeShuffleModeCommand.currentShuffleType = shuffle ? .items : .off
    if !scheduledAsWanted() {
      start(at: currentPosition().seconds, play: playing)   // in a song's last seconds: a short gap
    } else {
      scheduleNextIfDue()
    }
  }

  /// The sleep timer: pause [seconds] from now, fading out over the last [fade]; or pause at the end of the item
  /// [stop]; neither turns it off. Main-thread timers go on firing in the background while the audio session plays
  /// (the 0.25 s timer that schedules the next song depends on the same), so it holds with the screen locked.
  func sleep(seconds: Double?, stopAfter stop: Int?, fade: Double) {
    sleepTimer?.invalidate()
    sleepTimer = nil
    engine.mainMixerNode.outputVolume = 1
    sleepFade = max(0, fade)
    sleepAt = seconds.map { Date().addingTimeInterval(max(0, $0)) }
    stopAfter = stop
    if let sleepAt {
      let t = Timer(fire: sleepAt.addingTimeInterval(-sleepFade), interval: 0.05, repeats: true) { [weak self] _ in
        self?.sleepTick()
      }
      RunLoop.main.add(t, forMode: .common)
      sleepTimer = t
    }
    if !scheduledAsWanted() { start(at: currentPosition().seconds, play: playing) }
  }

  /// Fading out towards [sleepAt], then the pause.
  private func sleepTick() {
    guard let at = sleepAt else { return }
    let left = at.timeIntervalSinceNow
    if left > 0 {                            // paused meanwhile: the time still runs, nothing to fade
      if playing { engine.mainMixerNode.outputVolume = sleepFade > 0 ? Float(min(1, left / sleepFade)) : 1 }
      return
    }
    sleepTimer?.invalidate()
    sleepTimer = nil
    sleepAt = nil
    once["slept"] = true
    if playing {
      pause()                                // sends the state, with "slept"
    } else {
      sendState()
    }
    engine.mainMixerNode.outputVolume = 1
  }

  func setArtwork(_ data: Data?) {
    if let data, let image = UIImage(data: data) {
      artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    } else {
      artwork = nil
    }
    updateNowPlaying()
  }

  // MARK: - scheduling

  /// Open the current item and start the node there, [seconds] in; schedule the next item behind it.
  private func start(at seconds: Double, play: Bool) {
    stopNode()
    guard items.indices.contains(index) else {
      sendState()
      return
    }
    guard let (f, arriving) = open(items[index]) else {
      self.error = "Couldn't open \(items[index].url.lastPathComponent)"
      if index + 1 < items.count {           // skip what can't be played, as a CD player would
        index += 1
        start(at: 0, play: play)
      } else {
        playing = false
        sendState()
      }
      return
    }
    file = f
    connect(f.file.processingFormat)
    let sr = f.sampleRate
    let from = max(0, min(AVAudioFramePosition(seconds * sr), f.length))
    lastPosition = Double(from) / sr
    schedule(index, f, from: from, arriving: arriving)
    scheduleNextIfDue()
    if play {
      self.play()
    } else {
      playing = false
      sendState()
      updateNowPlaying()
    }
  }

  /// An item's file: the song itself, or else the part of it that has arrived so far (`arriving`).
  private func open(_ item: Item) -> (Source, arriving: Bool)? {
    if let f = try? AVAudioFile(forReading: item.url) { return (Source(f, url: item.url), false) }
    if let part = item.partial, let f = try? AVAudioFile(forReading: part) { return (Source(f, url: part), true) }
    return nil
  }

  private func schedule(_ i: Int, _ f: Source, from: AVAudioFramePosition, arriving: Bool = false) {
    let frames = f.length - from
    guard frames > 0 else { return }
    let id = nextSegmentId
    nextSegmentId += 1
    let feed = arriving || items[i].gain != 1 ? Feed(items[i], f, from: from, arriving: arriving) : nil
    segments.append(Segment(id: id, index: i, nodeStart: nextNodeStart, fileStart: from, file: f, feed: feed))
    nextNodeStart += frames
    if feed != nil {
      self.feed()
    } else {
      node.scheduleSegment(f.file, startingFrame: f.start + from, frameCount: AVAudioFrameCount(frames), at: nil,
                           completionCallbackType: .dataPlayedBack, completionHandler: done(id))
    }
  }

  private func done(_ id: Int) -> AVAudioPlayerNodeCompletionHandler {
    let gen = generation
    return { [weak self] _ in
      DispatchQueue.main.async { self?.finished(id, generation: gen) }
    }
  }

  /// The node's place in its schedule: where it was paused (it has no time then), 0 before it has started.
  private func played() -> AVAudioFramePosition {
    if let held { return held }
    return max(0, playerTime()?.sampleTime ?? 0)
  }

  /// The node's own clock, or nil whenever asking could raise. `playerTime(forNodeTime:)` throws an Objective-C
  /// exception (which Swift can't catch: the app aborts) unless the engine is running with the node attached and the
  /// render time has a valid sample time; right after `engine.start()` (the first play after a launch, or after
  /// `engine.pause()`) the engine may not have rendered yet, or the session's first activation or a new sample rate
  /// may have stopped it again before the configuration-change notification reaches us (crashes on the owner's
  /// iPhone, 2026-11-10: Player.play → feed → playerTimeForNodeTime). A node that isn't playing has no time anyway.
  private func playerTime() -> AVAudioTime? {
    guard engine.isRunning, node.engine != nil, node.isPlaying,
          let t = node.lastRenderTime, t.isSampleTimeValid else { return nil }
    return node.playerTime(forNodeTime: t)
  }

  private func pauseNode() {
    held = played()
    node.pause()
  }

  /// `play()` on a node raises when its engine isn't running, so start the engine first, and leave the node waiting
  /// if it still won't run (the timer, or the configuration-change notification, carries on from there).
  private func playNode() {
    if !engine.isRunning { try? engine.start() }
    guard engine.isRunning, node.engine != nil else { return }
    node.play()
    held = nil
  }

  /// Schedule more of the song still arriving, up to [fed] seconds ahead of what's playing, as far as it has come.
  /// Only the last segment can be one: the next song is scheduled behind it once it's all scheduled.
  private func feed() {
    guard let seg = segments.last, let feed = seg.feed, !feed.ended else { return }
    let sr = seg.file.sampleRate, now = played()
    while !feed.done, Double(seg.nodeStart + feed.next - seg.fileStart - now) / sr < fed, let buf = feed.take() {
      feed.ended = feed.done
      node.scheduleBuffer(buf, at: nil, options: [], completionCallbackType: .dataPlayedBack,
                          completionHandler: feed.done ? done(seg.id) : nil)
    }
    // the whole file came out shorter than its header said: end the song there rather than wait for good
    if feed.done, !feed.ended, let tail = AVAudioPCMBuffer(pcmFormat: seg.file.file.processingFormat, frameCapacity: 1) {
      tail.frameLength = 1
      for c in 0..<Int(tail.format.channelCount) { tail.floatChannelData?[c][0] = 0 }
      feed.ended = true
      node.scheduleBuffer(tail, at: nil, options: [], completionCallbackType: .dataPlayedBack, completionHandler: done(seg.id))
    }
    // read the next chunks meanwhile, off the main thread; each is scheduled as soon as it's here
    if !feed.ended {
      feed.fill(on: decoding, keep: readAhead) { [weak self] in
        self?.feed()
        self?.watchArriving()
      }
    }
  }

  /// Seconds scheduled ahead of what's playing for a song still arriving, or nil when it's all scheduled.
  private func fedAhead() -> Double? {
    guard let seg = segments.last, let feed = seg.feed, !feed.ended else { return nil }
    return Double(seg.nodeStart + feed.next - seg.fileStart - played()) / seg.file.sampleRate
  }

  /// Seconds to have scheduled before carrying on: [resume] for a song still arriving, less for one here whole.
  private func resumeAt() -> Double {
    (segments.last?.feed?.arriving ?? true) ? resume : resumeWhole
  }

  /// Pause the node when a song still arriving runs dry (or a gained song's reading falls behind), and carry on once
  /// [resumeAt] seconds of it are scheduled.
  private func watchArriving() {
    guard playing else { return }
    let ahead = fedAhead()
    if !buffering, let ahead, ahead < 0.25 {
      buffering = true
      pauseNode()
      sendState()
    } else if buffering, ahead.map({ $0 >= resumeAt() }) ?? true {
      buffering = false
      playNode()
      sendState()
    }
  }

  /// Schedule the next item once the current one is in its last [lookahead] seconds (checked by the timer too), and
  /// all of it is scheduled.
  private func scheduleNextIfDue() {
    guard segments.count == 1, segments[0].feed?.ended ?? true, let c = connected else { return }
    let played = playing ? played() : 0
    if Double(nextNodeStart - played) / c.sampleRate < lookahead { scheduleNext() }
  }

  /// Schedule the item after the last scheduled one, if it plays in the same format (otherwise it's started fresh
  /// when it's reached).
  private func scheduleNext() {
    guard let last = segments.last, let n = after(last.index),
          let (f, arriving) = open(items[n]),
          let c = connected, sameFormat(f.file.processingFormat, c) else { return }
    schedule(n, f, from: 0, arriving: arriving)
  }

  /// The item that plays after [i] ends, by the repeat mode, or nil: the end of the queue, or the sleep timer's item.
  private func after(_ i: Int) -> Int? {
    if stopAfter == i { return nil }
    return following(i)
  }

  /// The item after [i] by the repeat mode alone (Next, the lock screen's next), or nil at the end of the queue.
  private func following(_ i: Int) -> Int? {
    guard !items.isEmpty else { return nil }
    switch repeatMode {
    case .one: return items.indices.contains(i) ? i : nil
    case .all: return (i + 1) % items.count
    case .off: return i + 1 < items.count ? i + 1 : nil
    }
  }

  /// Whether what's scheduled behind the song playing is still what should follow it (a change of repeat mode, or the
  /// sleep timer set, in a song's last seconds, may have changed that).
  private func scheduledAsWanted() -> Bool {
    guard segments.count > 1 else { return true }
    for k in 1..<segments.count where after(segments[k - 1].index) != segments[k].index { return false }
    return true
  }

  private func finished(_ id: Int, generation gen: Int) {
    guard gen == generation,                 // not from a schedule that was stopped
          let k = segments.firstIndex(where: { $0.id == id }) else { return }
    let i = segments.remove(at: k).index
    if stopAfter == i {                      // the sleep timer's song or album has ended: pause, ready at the next
      stopAfter = nil
      stopNode()
      engine.pause()
      playing = false
      if let n = following(i), n != i { index = n }
      lastPosition = 0
      once["slept"] = true
      stopTimer()
      sendState()
      updateNowPlaying()
      return
    }
    let n = after(i)
    if let next = segments.first, let n, next.index == n {
      index = next.index                     // gapless: the next file is already playing
      file = next.file
      lastPosition = 0
      scheduleNextIfDue()
      sendState()
      updateNowPlaying()
    } else if let n {
      index = n                              // a different format: start it fresh
      start(at: 0, play: true)
    } else {                                 // the end of the queue
      stopNode()
      engine.pause()
      playing = false
      lastPosition = 0
      stopTimer()
      sendState()
      updateNowPlaying()
    }
  }

  private func stopNode() {
    generation += 1
    node.stop()
    held = nil
    buffering = false
    segments = []
    nextNodeStart = 0
  }

  private func connect(_ format: AVAudioFormat) {
    if let c = connected, sameFormat(c, format) { return }
    engine.disconnectNodeOutput(node)
    engine.connect(node, to: engine.mainMixerNode, format: format)
    connected = format
  }

  private func sameFormat(_ a: AVAudioFormat, _ b: AVAudioFormat) -> Bool {
    a.sampleRate == b.sampleRate && a.channelCount == b.channelCount
  }

  /// Which item is audible now and how far into it, from the node's clock (the completion callback for a file can
  /// arrive a moment after the next one has started).
  private func currentPosition() -> (index: Int, seconds: Double) {
    guard playing, let pt = playerTime(),
          let seg = segments.last(where: { $0.nodeStart <= pt.sampleTime }) ?? segments.first else {
      return (index, lastPosition)
    }
    let frames = max(0, pt.sampleTime - seg.nodeStart) + seg.fileStart
    return (seg.index, Double(frames) / seg.file.sampleRate)
  }

  // MARK: - the scope

  private func installTap() {
    engine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buf, _ in
      guard let self, self.scope.listening, let ch = buf.floatChannelData else { return }
      let n = Int(buf.frameLength)
      let c = Int(buf.format.channelCount)
      var out = [Float](repeating: 0, count: n * 2)
      if buf.format.isInterleaved {          // one buffer, channels side by side
        let s = ch[0]
        for i in 0..<n {
          out[2 * i] = s[i * c]
          out[2 * i + 1] = s[i * c + (c > 1 ? 1 : 0)]
        }
      } else {                               // one buffer per channel
        let l = ch[0], r = ch[c > 1 ? 1 : 0]
        for i in 0..<n {
          out[2 * i] = l[i]
          out[2 * i + 1] = r[i]
        }
      }
      let data = out.withUnsafeBufferPointer { Data(buffer: $0) }
      self.scope.send(["samples": FlutterStandardTypedData(float32: data), "rate": Int(buf.format.sampleRate)])
    }
  }

  // MARK: - state, lock screen, and what the system does to us

  private func sendState() {
    let (i, pos) = currentPosition()
    if playing { lastPosition = pos }
    let f = segments.first(where: { $0.index == i })?.file ?? file
    var m: [String: Any] = [
      "playing": playing, "buffering": buffering && (segments.last?.feed?.arriving ?? true), "index": i, "position": pos,
      "duration": f.map { Double($0.length) / $0.sampleRate } ?? 0,
      "fileRate": Int(f?.file.fileFormat.sampleRate ?? 0),
      "outputRate": Int(AVAudioSession.sharedInstance().sampleRate),
    ]
    if let error {
      m["error"] = error
      self.error = nil
    }
    m.merge(once) { _, new in new }
    once = [:]
    state.send(m)
  }

  private func startTimer() {
    timer?.invalidate()
    timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
      if let self, self.playing, !self.buffering, !self.node.isPlaying, !self.segments.isEmpty {
        self.playNode()                      // the engine wouldn't run when play was pressed: try again
      }
      self?.feed()
      self?.watchArriving()
      self?.scheduleNextIfDue()
      self?.sendState()
    }
  }

  private func stopTimer() {
    timer?.invalidate()
    timer = nil
  }

  private func updateNowPlaying() {
    guard items.indices.contains(index) else {
      MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
      return
    }
    let it = items[index]
    var info: [String: Any] = [
      MPMediaItemPropertyTitle: it.title, MPMediaItemPropertyArtist: it.artist,
      MPMediaItemPropertyAlbumTitle: it.album,
      MPNowPlayingInfoPropertyElapsedPlaybackTime: currentPosition().seconds,
      MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
    ]
    if let f = file { info[MPMediaItemPropertyPlaybackDuration] = Double(f.length) / f.sampleRate }
    if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
    MPNowPlayingInfoCenter.default().nowPlayingInfo = info
  }

  private func setUpRemoteCommands() {
    let c = MPRemoteCommandCenter.shared()
    c.playCommand.addTarget { [weak self] _ in
      self?.play()
      return .success
    }
    c.pauseCommand.addTarget { [weak self] _ in
      self?.pause()
      return .success
    }
    c.togglePlayPauseCommand.addTarget { [weak self] _ in
      guard let self else { return .commandFailed }
      self.playing ? self.pause() : self.play()
      return .success
    }
    c.nextTrackCommand.addTarget { [weak self] _ in
      // repeat one still goes on to the next song when asked; repeat all goes round to the first
      guard let self, let n = self.repeatMode == .all ? self.following(self.index)
              : self.index + 1 < self.items.count ? self.index + 1 : nil else { return .noSuchContent }
      self.skip(to: n)
      return .success
    }
    // repeat and shuffle from the lock screen, a car or a watch: asked of the app, which keeps the queue and says back
    // (setModes) what it is now
    c.changeRepeatModeCommand.addTarget { [weak self] e in
      guard let self, let e = e as? MPChangeRepeatModeCommandEvent else { return .commandFailed }
      self.once["askRepeat"] = e.repeatType == .one ? 2 : e.repeatType == .all ? 1 : 0
      self.sendState()
      return .success
    }
    c.changeShuffleModeCommand.addTarget { [weak self] e in
      guard let self, let e = e as? MPChangeShuffleModeCommandEvent else { return .commandFailed }
      self.once["askShuffle"] = e.shuffleType != .off
      self.sendState()
      return .success
    }
    c.previousTrackCommand.addTarget { [weak self] _ in
      guard let self else { return .commandFailed }
      if self.currentPosition().seconds > 3 || self.index == 0 {
        self.seek(to: 0)                     // back to the start of the song first, as most players do
      } else {
        self.skip(to: self.index - 1)
      }
      return .success
    }
    c.changePlaybackPositionCommand.addTarget { [weak self] e in
      guard let self, let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
      self.seek(to: e.positionTime)
      return .success
    }
  }

  private func observe() {
    let nc = NotificationCenter.default
    let session = AVAudioSession.sharedInstance()
    nc.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { [weak self] n in
      guard let self, let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
            let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
      if type == .began {                    // a call, an alarm, another app's audio
        self.resumeAfterInterruption = self.playing
        if self.playing { self.pause() }
      } else {
        let opts = (n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt)
          .map { AVAudioSession.InterruptionOptions(rawValue: $0) }
        if self.resumeAfterInterruption, opts?.contains(.shouldResume) == true { self.play() }
        self.resumeAfterInterruption = false
      }
    }
    nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: .main) { [weak self] n in
      guard let self, let raw = n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
            AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable, self.playing else { return }
      self.pause()                           // headphones pulled out: don't carry on through the speaker
    }
    nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
      guard let self else { return }         // the output changed (a DAC plugged in): the engine has stopped
      let wasPlaying = self.playing
      self.lastPosition = self.currentPosition().seconds
      self.playing = false
      self.connected = nil
      self.start(at: self.lastPosition, play: wasPlaying)
    }
  }
}
