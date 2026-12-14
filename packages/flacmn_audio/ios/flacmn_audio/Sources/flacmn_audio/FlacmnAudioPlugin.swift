import Flutter
import UIKit

/// The channels: "flacmn_audio" for calls, "flacmn_audio/state" and "flacmn_audio/scope" for what the engine sends
/// back, "flacmn_audio/computers" for computers running flacmn nearby, "flacmn_audio/copy" for files copied in the
/// background (Copier.swift). The Dart side is lib/flacmn_audio.dart.
public class FlacmnAudioPlugin: NSObject, FlutterPlugin {
  private let state = Sink()
  private let scope = Sink()
  private lazy var player = Player(state: state, scope: scope)
  private let folders = Folders()
  private let computers = Computers()
  private let recorder = Recorder()
  private var background: UIBackgroundTaskIdentifier = .invalid   // see "holdInBackground"

  public static func register(with registrar: FlutterPluginRegistrar) {
    let instance = FlacmnAudioPlugin()
    let channel = FlutterMethodChannel(name: "flacmn_audio", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(instance, channel: channel)
    FlutterEventChannel(name: "flacmn_audio/state", binaryMessenger: registrar.messenger())
      .setStreamHandler(instance.state)
    FlutterEventChannel(name: "flacmn_audio/scope", binaryMessenger: registrar.messenger())
      .setStreamHandler(instance.scope)
    FlutterEventChannel(name: "flacmn_audio/computers", binaryMessenger: registrar.messenger())
      .setStreamHandler(instance.computers)
    FlutterEventChannel(name: "flacmn_audio/copy", binaryMessenger: registrar.messenger())
      .setStreamHandler(Copier.shared)
    registrar.addApplicationDelegate(instance)
    registrar.register(RoutePickerFactory(), withId: "flacmn_audio/route_picker")
  }

  /// iOS woke the app (or launched it) for the background copy's events: Copier delivers them, then calls this.
  public func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                          completionHandler: @escaping () -> Void) -> Bool {
    guard identifier == Copier.identifier else { return false }
    Copier.shared.finishedEvents = completionHandler
    _ = Copier.shared.session
    return true
  }

  private func endBackground() {
    if background != .invalid {
      UIApplication.shared.endBackgroundTask(background)
      background = .invalid
    }
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "setQueue":
      let items = (args["items"] as? [[String: Any]] ?? []).compactMap(Player.Item.init)
      player.setQueue(items, index: args["index"] as? Int ?? 0, position: args["position"] as? Double ?? 0,
                      play: args["play"] as? Bool ?? true, repeat: (args["repeat"] as? Int).flatMap(Player.Repeat.init))
      result(nil)
    case "updateQueue":
      let items = (args["items"] as? [[String: Any]] ?? []).compactMap(Player.Item.init)
      player.updateQueue(items, index: args["index"] as? Int ?? 0,
                         repeat: (args["repeat"] as? Int).flatMap(Player.Repeat.init))
      result(nil)
    case "setModes":
      let r = Player.Repeat(rawValue: args["repeat"] as? Int ?? 0) ?? .off
      player.setModes(repeat: r, shown: Player.Repeat(rawValue: args["shown"] as? Int ?? 0) ?? r,
                      shuffle: args["shuffle"] as? Bool ?? false)
      result(nil)
    case "sleep":
      player.sleep(seconds: (args["seconds"] as? NSNumber)?.doubleValue, stopAfter: args["stopAfter"] as? Int,
                   fade: (args["fade"] as? NSNumber)?.doubleValue ?? 5)
      result(nil)
    case "play":
      player.play()
      result(nil)
    case "pause":
      player.pause()
      result(nil)
    case "seek":
      player.seek(to: args["position"] as? Double ?? 0)
      result(nil)
    case "skipTo":
      player.skip(to: args["index"] as? Int ?? 0)
      result(nil)
    case "setVolume":
      player.volume = Float(args["volume"] as? Double ?? 1)
      result(nil)
    case "setArtwork":
      player.setArtwork((args["image"] as? FlutterStandardTypedData)?.data)
      result(nil)
    case "pickFolder":
      folders.pick(result)
    case "pickPlaylist":
      folders.pickPlaylist(result)
    case "exportFile":
      Folders.export(args["path"] as? String ?? "", result)
    case "folders":
      result(folders.all())
    case "forgetFolder":
      folders.forget(args["path"] as? String ?? "")
      result(nil)
    case "download":
      Folders.download(args["paths"] as? [String] ?? [])
      result(nil)
    case "readMeta":
      Meta.read(path: args["path"] as? String ?? "", result)
    case "readArtwork":
      Meta.artwork(path: args["path"] as? String ?? "", result)
    case "waveform":
      Waveform.read(path: args["path"] as? String ?? "", bins: args["bins"] as? Int ?? 400, result)
    case "keepAwake":
      UIApplication.shared.isIdleTimerDisabled = args["on"] as? Bool ?? false
      result(nil)
    case "holdInBackground":
      // a song fetched from flacmn deck while nothing plays: ask iOS for the time to finish (about 30 s) rather
      // than being suspended mid-download when the phone is locked
      if args["on"] as? Bool ?? false {
        if background == .invalid {
          background = UIApplication.shared.beginBackgroundTask(withName: "flacmn fetch") { [weak self] in
            self?.endBackground()
          }
        }
      } else {
        endBackground()
      }
      result(nil)
    case "copyQueue":
      Copier.shared.enqueue(args, result: result)
    case "copyTake":
      Copier.shared.take(args["ids"] as? [String] ?? [])
      result(nil)
    case "copyCancel":
      Copier.shared.cancel(args["ids"] as? [String], result: result)
    case "copyPending":
      Copier.shared.pending(result: result)
    case "startRecording":
      recorder.start(result)
    case "stopRecording":
      recorder.stop(result)
    case "openSettings":
      // the app's own page in Settings, where the microphone is allowed (Tune your room, when it was refused)
      guard let url = URL(string: UIApplication.openSettingsURLString) else {
        result(false)
        return
      }
      UIApplication.shared.open(url)
      result(true)
    case "deviceName":
      result(UIDevice.current.name)
    case "showOutputs":
      result(RoutePicker.show())
    case "openFolder":
      // the Files app at a folder of the app's own (On My iPhone › flacmn): its path under the
      // "shareddocuments" scheme, which Files answers
      guard var url = URLComponents(url: URL(fileURLWithPath: args["path"] as? String ?? "", isDirectory: true),
                                    resolvingAgainstBaseURL: false) else {
        result(false)
        return
      }
      url.scheme = "shareddocuments"
      guard let open = url.url else {
        result(false)
        return
      }
      UIApplication.shared.open(open, options: [:]) { result($0) }
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}

/// One event channel's listener. Everything is sent on the main thread, as Flutter requires. `listening` is also read
/// from the audio thread (the scope tap), so it is kept apart from `events`, under a lock.
final class Sink: NSObject, FlutterStreamHandler {
  private var events: FlutterEventSink?       // main thread only
  private let lock = NSLock()
  private var on = false

  var listening: Bool { lock.withLock { on } }

  func send(_ value: Any) {
    if Thread.isMainThread {
      events?(value)
    } else {
      DispatchQueue.main.async { self.events?(value) }
    }
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    self.events = events
    lock.withLock { on = true }
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    events = nil
    lock.withLock { on = false }
    return nil
  }
}
