import AVKit
import Flutter
import UIKit

/// iOS's own output picker (AirPlay speakers and TVs, Bluetooth, headphones) as a Flutter platform view,
/// "flacmn_audio/route_picker": the button Now playing shows. Its tint comes from Dart as "#rrggbb".
final class RoutePickerFactory: NSObject, FlutterPlatformViewFactory {
  func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?) -> FlutterPlatformView {
    RoutePicker(frame: frame, args: args as? [String: Any] ?? [:])
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol { FlutterStandardMessageCodec.sharedInstance() }
}

final class RoutePicker: NSObject, FlutterPlatformView {
  private let picker: AVRoutePickerView

  init(frame: CGRect, args: [String: Any]) {
    picker = AVRoutePickerView(frame: frame)
    picker.backgroundColor = .clear
    picker.prioritizesVideoDevices = false
    if let hex = args["tint"] as? String, let c = RoutePicker.colour(hex) {
      picker.tintColor = c
      picker.activeTintColor = c
    }
    super.init()
  }

  func view() -> UIView { picker }

  /// iOS's list of speakers without its button on screen: Now playing's speaker button opens it (owner, 2026-11-25:
  /// "a speaker button that allows you to see the deck or any bluetooth speakers"). A picker kept out of sight in the
  /// window, its own button pressed. False if iOS's picker has no button to press.
  private static var hidden: AVRoutePickerView?

  static func show() -> Bool {
    guard let window = UIApplication.shared.connectedScenes
      .compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return false }
    let picker = hidden ?? AVRoutePickerView(frame: .zero)
    picker.prioritizesVideoDevices = false
    picker.alpha = 0.011                    // there but not seen (a hidden view's button doesn't open the list)
    if picker.superview !== window { window.addSubview(picker) }
    // a real size where the list can hang from (a popover on an iPad), so its button is laid out to be pressed
    let b = window.bounds
    picker.frame = CGRect(x: b.midX - 22, y: b.maxY - 120, width: 44, height: 44)
    picker.layoutIfNeeded()
    hidden = picker
    guard let button = RoutePicker.button(in: picker) else { return false }
    button.sendActions(for: .touchUpInside)
    return true
  }

  private static func button(in view: UIView) -> UIButton? {
    for v in view.subviews {
      if let b = v as? UIButton { return b }
      if let b = button(in: v) { return b }
    }
    return nil
  }

  private static func colour(_ hex: String) -> UIColor? {
    guard hex.hasPrefix("#"), hex.count == 7, let v = Int(hex.dropFirst(), radix: 16) else { return nil }
    return UIColor(red: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255,
                   blue: CGFloat(v & 255) / 255, alpha: 1)
  }
}
