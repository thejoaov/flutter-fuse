import Flutter
import UIKit
import WidgetKit

/// Tells Dart what to draw and reloads the widgets.
public class FuseWidgetsPlugin: NSObject, FlutterPlugin {
  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "fuse_widgets", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(FuseWidgetsPlugin(), channel: channel)
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let name = call.arguments as? String else {
      result(FlutterMethodNotImplemented)
      return
    }
    switch call.method {
    case "describe":
      result(describe(name))
    case "reload":
      if #available(iOS 14, *) {
        WidgetCenter.shared.reloadTimelines(ofKind: name)
      }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// Reads the `FuseWidgets` entry the prebuild wrote. Nil when iOS has no such widget.
  private func describe(_ name: String) -> Any? {
    guard
      let config = Bundle.main.object(forInfoDictionaryKey: "FuseWidgets") as? [String: Any],
      let group = config["appGroup"] as? String,
      let sizes = (config["sizes"] as? [String: [String]])?[name]
    else { return nil }
    guard
      let container = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: group)
    else {
      return FlutterError(
        code: "app_group",
        message: "The app cannot open the App Group \(group). Check its signing.",
        details: nil)
    }
    let folder = container.appendingPathComponent("fuse_widgets/\(name)")
    let known =
      (try? Data(contentsOf: folder.appendingPathComponent("sizes.json"))).flatMap {
        try? JSONDecoder().decode([String: [Double]].self, from: $0)
      } ?? [:]
    return [
      "folder": folder.path,
      "pixelRatio": Double(UIScreen.main.scale),
      "targets": sizes.map { size -> [String: Any] in
        let extent = known[size] ?? typical(size)
        return ["size": size, "width": extent[0], "height": extent[1]]
      },
    ]
  }

  /// Widget sizes by screen width, until the extension reports the real ones.
  private func typical(_ size: String) -> [Double] {
    let bounds = UIScreen.main.bounds
    let width = Double(min(bounds.width, bounds.height))
    let table: [(screen: Double, side: Double, wide: Double, tall: Double)] = [
      (428, 170, 364, 382), (414, 169, 360, 379), (390, 158, 338, 354),
      (375, 155, 329, 345), (320, 141, 292, 311),
    ]
    let row = table.first { width >= $0.screen } ?? table[table.count - 1]
    switch size {
    case "medium": return [row.wide, row.side]
    case "large": return [row.wide, row.tall]
    default: return [row.side, row.side]
    }
  }
}
