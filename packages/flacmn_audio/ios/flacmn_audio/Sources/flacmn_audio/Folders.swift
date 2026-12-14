import Flutter
import UIKit
import UniformTypeIdentifiers

/// The music folders the user picked in Files, kept as bookmarks so the app can still read them after a relaunch.
/// Access to each is started once and held while the app runs, so Dart reads the files directly with dart:io.
final class Folders: NSObject, UIDocumentPickerDelegate {
  private let key = "flacmn.folders"
  private var open: [String: URL] = [:]       // path -> its URL, with access started
  private var pending: FlutterResult?
  private var pickingPlaylist = false

  func pick(_ result: @escaping FlutterResult) {
    guard pending == nil else {
      result(FlutterError(code: "busy", message: "A folder picker is already open", details: nil))
      return
    }
    guard let top = Folders.topViewController() else {
      result(FlutterError(code: "no_view", message: "Nothing to show the folder picker on", details: nil))
      return
    }
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
    picker.delegate = self
    picker.allowsMultipleSelection = false
    pending = result
    top.present(picker, animated: true)
  }

  /// An M3U or M3U8 playlist from Files, copied for the app to read (the picker's copy keeps the file's name).
  func pickPlaylist(_ result: @escaping FlutterResult) {
    guard pending == nil else {
      result(FlutterError(code: "busy", message: "A picker is already open", details: nil))
      return
    }
    guard let top = Folders.topViewController() else {
      result(FlutterError(code: "no_view", message: "Nothing to show the picker on", details: nil))
      return
    }
    var types: [UTType] = [.m3uPlaylist]
    for ext in ["m3u8", "m3u"] {
      if let t = UTType(filenameExtension: ext), !types.contains(t) { types.append(t) }
    }
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
    picker.delegate = self
    picker.allowsMultipleSelection = false
    pending = result
    pickingPlaylist = true
    top.present(picker, animated: true)
  }

  /// The system's share sheet for the file at [path] (an exported playlist): Save to Files, AirDrop, Mail and the
  /// rest. True when it was shared or saved, false when cancelled.
  static func export(_ path: String, _ result: @escaping FlutterResult) {
    guard let top = topViewController() else {
      result(FlutterError(code: "no_view", message: "Nothing to show the share sheet on", details: nil))
      return
    }
    let sheet = UIActivityViewController(activityItems: [URL(fileURLWithPath: path)], applicationActivities: nil)
    if let pop = sheet.popoverPresentationController {         // an iPad shows it as a popover: in the middle
      pop.sourceView = top.view
      pop.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
      pop.permittedArrowDirections = []
    }
    var done = false
    sheet.completionWithItemsHandler = { _, completed, _, _ in
      guard !done else { return }
      done = true
      result(completed)
    }
    top.present(sheet, animated: true)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let url = urls.first else { return finish(nil) }
    if pickingPlaylist { return finish(url.path) }        // a copy in the app's own folder: no access to hold
    guard url.startAccessingSecurityScopedResource() else {
      return finish(FlutterError(code: "denied", message: "flacmn wasn't allowed to read that folder", details: nil))
    }
    do {
      let data = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
      var saved = bookmarks()
      saved[url.path] = data
      store(saved)
      open[url.path] = url
      finish(url.path)
    } catch {
      url.stopAccessingSecurityScopedResource()
      finish(FlutterError(code: "bookmark", message: "Couldn't remember that folder: \(error.localizedDescription)",
                          details: nil))
    }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    finish(nil)
  }

  /// The app's Documents folder first, then every picked folder that can be reached now. One that can't (a USB drive
  /// that's unplugged) is kept for next time.
  func all() -> [String] {
    var saved = bookmarks()
    var changed = false
    for (path, data) in bookmarks() where open[path] == nil {
      var stale = false
      guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale),
            url.startAccessingSecurityScopedResource() else { continue }
      open[url.path] = url
      if stale || url.path != path,
         let fresh = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
        saved[path] = nil                     // moved or renamed: remember it where it is now
        saved[url.path] = fresh
        changed = true
      }
    }
    if changed { store(saved) }
    let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].path
    return [docs] + open.keys.sorted().filter { $0 != docs }
  }

  func forget(_ path: String) {
    open.removeValue(forKey: path)?.stopAccessingSecurityScopedResource()
    var saved = bookmarks()
    saved[path] = nil
    store(saved)
  }

  /// Ask iCloud Drive for songs that are only placeholders on the phone so far. The library sees each one when it has
  /// arrived (iOS downloads them in the background, while there's a connection).
  static func download(_ paths: [String]) {
    for path in paths {
      try? FileManager.default.startDownloadingUbiquitousItem(at: URL(fileURLWithPath: path))
    }
  }

  private func finish(_ value: Any?) {
    pending?(value)
    pending = nil
    pickingPlaylist = false
  }

  private func bookmarks() -> [String: Data] {
    UserDefaults.standard.dictionary(forKey: key) as? [String: Data] ?? [:]
  }

  private func store(_ b: [String: Data]) {
    UserDefaults.standard.set(b, forKey: key)
  }

  static func topViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first
    var vc = window?.rootViewController
    while let presented = vc?.presentedViewController { vc = presented }
    return vc
  }
}
