import CryptoKit
import Flutter
import UIKit
import UserNotifications

/// Copying received files with iOS's background downloader, so a copy carries on with the app in the background,
/// suspended or closed, and the phone locked (owner's approved "copying with the app closed or the phone locked").
///
/// Dart hands over each file as a job: its URL and headers, and the hidden ".part" it fills (`from` bytes already
/// there). iOS downloads it to a file of its own; when it's whole this writes it into the part (appended after a
/// 206, in place of it after a 200) and says so. Checking the SHA-256 and renaming the part stay with Dart
/// (receive.dart), which finds a whole part when the app is open again and doesn't fetch it a second time.
///
/// Calls on "flacmn_audio": copyQueue {jobs: [{id, url, headers, part, from, pin?}], label}, copyTake {ids},
/// copyCancel {ids?} (none: all), copyPending. Events on "flacmn_audio/copy": {id, event: progress, got},
/// {id, event: done} and {id, event: failed, status?, message, cancelled}. An outcome is kept (on disk, as the app
/// may have been closed when it came) until Dart takes it.
final class Copier: NSObject, FlutterStreamHandler, URLSessionDownloadDelegate {
  static let shared = Copier()
  static let identifier = "com.spcmn.flacmn.copy"

  /// iOS's handler from `handleEventsForBackgroundURLSession`, called once the session's events are delivered.
  var finishedEvents: (() -> Void)?

  private let queue: OperationQueue = {
    let q = OperationQueue()
    q.maxConcurrentOperationCount = 1          // the delegate's calls and the state below, one at a time
    return q
  }()
  private var events: FlutterEventSink?        // main thread only
  private var outcomes: [String: [String: Any]] = [:]    // id -> the outcome Dart hasn't taken
  private var pins: [String: String] = [:]     // "host:port" -> the certificate's SHA-256 (flacmn deck away)
  private var placed: [Int: [String: Any]] = [:]         // task -> what its file came to, until it completes
  private var lastProgress: [Int: CFAbsoluteTime] = [:]
  private var label = ""                       // the computer, for the notification
  private var copied = 0                       // files done since the last notification
  private var loaded = false

  lazy var session: URLSession = {
    let c = URLSessionConfiguration.background(withIdentifier: Copier.identifier)
    c.sessionSendsLaunchEvents = true
    c.isDiscretionary = false
    c.httpMaximumConnectionsPerHost = 3        // as the copy in Dart: three files at once
    c.timeoutIntervalForRequest = 60
    return URLSession(configuration: c, delegate: self, delegateQueue: queue)
  }()

  // ---- state kept between launches ------------------------------------------------------------------------------

  private var stateFile: URL {
    let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent("copy-state.json")
  }

  private func load() {                        // on the queue
    if loaded { return }
    loaded = true
    guard let data = try? Data(contentsOf: stateFile),
          let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
    outcomes = j["outcomes"] as? [String: [String: Any]] ?? [:]
    pins = j["pins"] as? [String: String] ?? [:]
    label = j["label"] as? String ?? ""
    copied = j["copied"] as? Int ?? 0
  }

  private func save() {                        // on the queue
    let j: [String: Any] = ["outcomes": outcomes, "pins": pins, "label": label, "copied": copied]
    if let data = try? JSONSerialization.data(withJSONObject: j) { try? data.write(to: stateFile, options: .atomic) }
  }

  /// A path kept relative to the app's home: iOS moves the app's folder when it's updated.
  private static func kept(_ path: String) -> String {
    let home = NSHomeDirectory()
    return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
  }

  private static func found(_ path: String) -> URL {
    URL(fileURLWithPath: path.hasPrefix("~/") ? NSHomeDirectory() + path.dropFirst(1) : path)
  }

  private struct Job {
    let id: String, part: String, from: Int64
    init?(_ description: String?) {
      guard let d = description?.data(using: .utf8),
            let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
            let id = j["id"] as? String, let part = j["part"] as? String else { return nil }
      self.id = id
      self.part = part
      from = (j["from"] as? NSNumber)?.int64Value ?? 0
    }
  }

  // ---- calls from Dart ------------------------------------------------------------------------------------------

  /// Queue each job not already queued; answers each id's state: "queued", "pending" (already being fetched) or the
  /// outcome kept for it (taken by [take]).
  func enqueue(_ args: [String: Any], result: @escaping FlutterResult) {
    let jobs = args["jobs"] as? [[String: Any]] ?? []
    session.getAllTasks { tasks in
      self.queue.addOperation {
        self.load()
        if let l = args["label"] as? String, !l.isEmpty { self.label = l }
        let running = Set(tasks.filter { $0.state == .running || $0.state == .suspended }
          .compactMap { Job($0.taskDescription)?.id })
        var states: [String: Any] = [:]
        for j in jobs {
          guard let id = j["id"] as? String, let s = j["url"] as? String, let url = URL(string: s),
                let part = j["part"] as? String else { continue }
          if let o = self.outcomes[id] {
            states[id] = o
            continue
          }
          if running.contains(id) {
            states[id] = "pending"
            continue
          }
          let from = (j["from"] as? NSNumber)?.int64Value ?? 0
          var req = URLRequest(url: url)
          for (k, v) in j["headers"] as? [String: String] ?? [:] { req.setValue(v, forHTTPHeaderField: k) }
          if from > 0 { req.setValue("bytes=\(from)-", forHTTPHeaderField: "Range") }
          if let pin = j["pin"] as? String, let host = url.host {
            self.pins["\(host):\(url.port ?? 443)"] = pin.lowercased()
          }
          let task = self.session.downloadTask(with: req)
          let d: [String: Any] = ["id": id, "part": Copier.kept(part), "from": from]
          task.taskDescription = String(data: (try? JSONSerialization.data(withJSONObject: d)) ?? Data(),
                                        encoding: .utf8)
          task.resume()
          states[id] = "queued"
        }
        self.save()
        DispatchQueue.main.async { result(states) }
      }
    }
    Copier.allowNotifications()
  }

  func take(_ ids: [String]) {
    queue.addOperation {
      self.load()
      for id in ids { self.outcomes.removeValue(forKey: id) }
      self.save()
    }
  }

  func cancel(_ ids: [String]?, result: @escaping FlutterResult) {
    session.getAllTasks { tasks in
      for t in tasks {
        if let ids, let id = Job(t.taskDescription)?.id, !ids.contains(id) { continue }
        t.cancel()
      }
      DispatchQueue.main.async { result(nil) }
    }
  }

  func pending(result: @escaping FlutterResult) {
    session.getAllTasks { tasks in
      let ids = tasks.filter { $0.state == .running || $0.state == .suspended }.compactMap { Job($0.taskDescription)?.id }
      DispatchQueue.main.async { result(ids) }
    }
  }

  // ---- events to Dart -------------------------------------------------------------------------------------------

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    self.events = events
    _ = session                                // tasks from before this launch report from here on
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    events = nil
    return nil
  }

  private func send(_ value: [String: Any]) {
    DispatchQueue.main.async { self.events?(value) }
  }

  // ---- the session's delegate (on the queue) --------------------------------------------------------------------

  func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                  totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
    guard let job = Job(downloadTask.taskDescription) else { return }
    let now = CFAbsoluteTimeGetCurrent()
    if now - (lastProgress[downloadTask.taskIdentifier] ?? 0) < 0.25 { return }
    lastProgress[downloadTask.taskIdentifier] = now
    let ranged = (downloadTask.response as? HTTPURLResponse)?.statusCode == 206
    send(["id": job.id, "event": "progress", "got": (ranged ? job.from : 0) + totalBytesWritten])
  }

  /// The file is whole: into the part now (iOS deletes `location` once this returns).
  func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
    guard let job = Job(downloadTask.taskDescription) else { return }
    let res = downloadTask.response as? HTTPURLResponse
    let status = res?.statusCode ?? 0
    let part = Copier.found(job.part)
    let fm = FileManager.default
    var outcome: [String: Any] = ["event": "done"]
    do {
      switch status {
      case 200:                                // the whole file (from the start, whatever was there)
        try fm.createDirectory(at: part.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: part.path) { try fm.removeItem(at: part) }
        try fm.moveItem(at: location, to: part)
      case 206:                                // the rest, after the part's bytes
        let have = (try? fm.attributesOfItem(atPath: part.path)[.size] as? NSNumber)?.int64Value ?? -1
        let range = res?.value(forHTTPHeaderField: "Content-Range") ?? ""
        guard have == job.from, range.hasPrefix("bytes \(job.from)-") else {
          try? fm.removeItem(at: part)         // not what's there: begin again next time
          outcome = ["event": "failed", "message": "part changed"]
          break
        }
        try Copier.append(location, to: part)
      case 416:                                // the part is all of it already
        break
      default:
        let body = (try? String(contentsOf: location, encoding: .utf8)).map { String($0.prefix(400)) } ?? ""
        outcome = ["event": "failed", "status": status, "message": body]
      }
    } catch {
      outcome = ["event": "failed", "message": error.localizedDescription]
    }
    placed[downloadTask.taskIdentifier] = outcome
  }

  private static func append(_ from: URL, to: URL) throws {
    let read = try FileHandle(forReadingFrom: from), write = try FileHandle(forWritingTo: to)
    defer {
      try? read.close()
      try? write.close()
    }
    try write.seekToEnd()
    while let chunk = try read.read(upToCount: 4 << 20), !chunk.isEmpty { try write.write(contentsOf: chunk) }
    try write.synchronize()
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    load()
    lastProgress.removeValue(forKey: task.taskIdentifier)
    guard let job = Job(task.taskDescription) else { return }
    var outcome = placed.removeValue(forKey: task.taskIdentifier) ?? ["event": "done"]
    if let error = error as NSError? {
      let cancelled = error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled
      outcome = ["event": "failed", "message": error.localizedDescription, "cancelled": cancelled]
    }
    if outcome["event"] as? String == "done" { copied += 1 }
    outcomes[job.id] = outcome
    save()
    var event = outcome
    event["id"] = job.id
    send(event)
    session.getAllTasks { left in
      if left.isEmpty { self.queue.addOperation { self.allDone() } }
    }
  }

  func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
    DispatchQueue.main.async {
      self.finishedEvents?()
      self.finishedEvents = nil
    }
  }

  /// Every file handed over has come: say so when flacmn isn't in front (owner's approved "a notification when
  /// done"). Delivered quietly (provisional), so iOS asks nothing first.
  private func allDone() {                     // on the queue
    let n = copied, from = label
    guard n > 0 else { return }
    copied = 0
    save()
    DispatchQueue.main.async {
      guard UIApplication.shared.applicationState != .active else { return }
      let c = UNMutableNotificationContent()
      c.title = "Copy finished"
      c.body = "\(n) file\(n == 1 ? "" : "s")\(from.isEmpty ? "" : " from \(from)"). Open flacmn to add them."
      UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "flacmn-copy", content: c, trigger: nil))
    }
  }

  private static func allowNotifications() {
    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .provisional]) { _, _ in }
  }

  // flacmn deck away from home: only its own certificate, by the SHA-256 it gave when paired (as `pinnedClient`)
  func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                  completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
    trust(challenge, completionHandler)
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                  completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
    trust(challenge, completionHandler)
  }

  private func trust(_ challenge: URLAuthenticationChallenge,
                     _ done: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
    load()
    let space = challenge.protectionSpace
    guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust, let trust = space.serverTrust,
          let pin = pins["\(space.host):\(space.port)"] else {
      return done(.performDefaultHandling, nil)
    }
    if let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first {
      let hex = SHA256.hash(data: SecCertificateCopyData(leaf) as Data).map { String(format: "%02x", $0) }.joined()
      if hex == pin { return done(.useCredential, URLCredential(trust: trust)) }
    }
    done(.cancelAuthenticationChallenge, nil)
  }
}
