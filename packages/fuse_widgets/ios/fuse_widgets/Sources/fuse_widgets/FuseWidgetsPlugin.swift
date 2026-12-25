import Flutter
import UIKit
import WidgetKit

/// Tells Dart what to draw, reloads the widgets and carries their data and actions.
public class FuseWidgetsPlugin: NSObject, FlutterPlugin {
  private let channel: FlutterMethodChannel

  init(channel: FlutterMethodChannel) {
    self.channel = channel
    super.init()
    guard let group = FuseWidgetData.appGroup, !FuseWidgetData.readers.isEmpty else { return }
    CFNotificationCenterAddObserver(
      CFNotificationCenterGetDarwinNotifyCenter(),
      Unmanaged.passUnretained(self).toOpaque(),
      { _, observer, _, _, _ in
        guard let observer = observer else { return }
        let plugin = Unmanaged<FuseWidgetsPlugin>.fromOpaque(observer).takeUnretainedValue()
        // The notification does not say which data the action belongs to.
        for name in FuseWidgetData.readers.keys {
          plugin.channel.invokeMethod("action", arguments: name)
        }
      },
      "\(group).fuse_widgets.action" as CFString, nil, .deliverImmediately)
  }

  deinit {
    CFNotificationCenterRemoveEveryObserver(
      CFNotificationCenterGetDarwinNotifyCenter(), Unmanaged.passUnretained(self).toOpaque())
  }

  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "fuse_widgets", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(FuseWidgetsPlugin(channel: channel), channel: channel)
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    if let arguments = call.arguments as? [String: Any], let name = arguments["name"] as? String {
      do {
        result(try handle(call.method, FuseWidgetData(name), arguments))
      } catch let error as AppGroupError {
        result(FlutterError(code: "app_group", message: error.message, details: nil))
      } catch {
        result(FlutterError(code: "data", message: "\(error)", details: nil))
      }
      return
    }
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

  private func handle(_ method: String, _ data: FuseWidgetData?, _ arguments: [String: Any])
    throws -> Any?
  {
    guard let data = data else { return nil }
    switch method {
    case "updateData": try data.update(arguments["entries"] as! String)
    case "clearData": try data.clear()
    case "nextAction": return data.next()
    case "removeAction": try data.remove(arguments["id"] as! String)
    default: return FlutterMethodNotImplemented
    }
    return nil
  }

  /// Reads the `FuseWidgets` entry the prebuild wrote. Nil when iOS has no such widget.
  private func describe(_ name: String) -> Any? {
    guard let group = FuseWidgetData.appGroup,
      let sizes = (FuseWidgetData.config?["sizes"] as? [String: [String]])?[name]
    else { return nil }
    guard let container = try? FuseWidgetData.container(group) else {
      return FlutterError(
        code: "app_group", message: AppGroupError(group: group).message, details: nil)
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
