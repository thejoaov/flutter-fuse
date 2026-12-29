import Flutter
import UIKit

private let viewType = "fuse_router/bar"

public final class FuseRouterPlugin: NSObject, FlutterPlugin {
  public static func register(with registrar: FlutterPluginRegistrar) {
    registrar.register(BarFactory(registrar.messenger()), withId: viewType)
  }
}

private final class BarFactory: NSObject, FlutterPlatformViewFactory {
  let messenger: FlutterBinaryMessenger
  init(_ messenger: FlutterBinaryMessenger) { self.messenger = messenger }
  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }
  func create(withFrame frame: CGRect, viewIdentifier id: Int64, arguments args: Any?) -> FlutterPlatformView {
    Bar(frame, id, messenger, args as? [String: Any] ?? [:])
  }
}

private final class Bar: NSObject, FlutterPlatformView, UITabBarDelegate {
  let control: UIView
  let channel: FlutterMethodChannel
  init(_ frame: CGRect, _ id: Int64, _ messenger: FlutterBinaryMessenger, _ data: [String: Any]) {
    channel = FlutterMethodChannel(name: "\(viewType)/\(id)", binaryMessenger: messenger)
    control = data["title"] is String ? UIToolbar(frame: frame) : UITabBar(frame: frame)
    super.init()
    (control as? UITabBar)?.delegate = self
    update(data)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "update", let args = call.arguments as? [String: Any] else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.update(args)
      result(nil)
    }
  }
  func view() -> UIView { control }
  func tabBar(_ tabBar: UITabBar, didSelect item: UITabBarItem) {
    channel.invokeMethod("tap", arguments: item.tag)
  }
  @objc private func tap(_ item: UIBarButtonItem) {
    channel.invokeMethod("tap", arguments: item.tag)
  }
  private func update(_ data: [String: Any]) {
    let labels = data["labels"] as? [String] ?? []
    if let tabs = control as? UITabBar {
      if tabs.items?.map({ $0.title ?? "" }) != labels {
        tabs.items = labels.enumerated().map { i, label in
          let item = UITabBarItem(title: label, image: nil, tag: i)
          item.titlePositionAdjustment = UIOffset(horizontal: 0, vertical: -12)
          return item
        }
      }
      tabs.selectedItem = tabs.items?.first { $0.tag == data["selected"] as? Int }
    } else if let toolbar = control as? UIToolbar {
      var items = [UIBarButtonItem]()
      if data["back"] as? Bool == true {
        let back = UIBarButtonItem(image: UIImage(systemName: "chevron.backward"), style: .plain, target: self, action: #selector(tap(_:)))
        back.tag = -1
        items.append(back)
      }
      let title = UILabel()
      title.text = data["title"] as? String
      title.sizeToFit()
      items.append(UIBarButtonItem(customView: title))
      items.append(UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil))
      for (index, label) in labels.enumerated() {
        let action = UIBarButtonItem(title: label, style: .plain, target: self, action: #selector(tap(_:)))
        action.tag = index
        items.append(action)
      }
      toolbar.items = items
    }
  }
  deinit { channel.setMethodCallHandler(nil) }
}
