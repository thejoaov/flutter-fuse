import Flutter
import SwiftUI

/// Sends an event of a view to Dart.
public typealias NativeEmitter = @MainActor (_ event: String, _ arguments: [String: Any?]) -> Void

/// Lets Dart show the SwiftUI view that `content` returns for each set of
/// properties.
@MainActor
public func registerNativeView<Content: View>(
  _ name: String,
  with registrar: FlutterPluginRegistrar,
  content: @escaping @MainActor (_ properties: NativeArguments, _ emit: @escaping NativeEmitter) ->
    Content
) {
  registrar.register(
    NativeViewFactory(name: name, messenger: registrar.messenger(), content: content),
    withId: "fuse/\(name)")
}

private final class NativeViewFactory<Content: View>: NSObject, FlutterPlatformViewFactory {
  typealias Builder = @MainActor (NativeArguments, @escaping NativeEmitter) -> Content

  init(name: String, messenger: FlutterBinaryMessenger, content: @escaping Builder) {
    self.name = name
    self.messenger = messenger
    self.content = content
  }

  private let name: String
  private let messenger: FlutterBinaryMessenger
  private let content: Builder

  func create(withFrame frame: CGRect, viewIdentifier id: Int64, arguments: Any?)
    -> FlutterPlatformView
  {
    MainActor.assumeIsolated {
      NativeViewHost(
        frame: frame,
        channel: FlutterMethodChannel(name: "fuse/\(name)/\(id)", binaryMessenger: messenger),
        properties: arguments as? NativeArguments ?? [:],
        content: content)
    }
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }
}

@MainActor
private final class NativeViewHost<Content: View>: NSObject, FlutterPlatformView {
  init(
    frame: CGRect,
    channel: FlutterMethodChannel,
    properties: NativeArguments,
    content: @escaping NativeViewFactory<Content>.Builder
  ) {
    self.channel = channel
    self.content = content
    container = HostingContainer(frame: frame)
    super.init()
    controller = UIHostingController(rootView: render(properties))
    container.host(controller)
    channel.setMethodCallHandler { [weak self] call, result in
      MainActor.assumeIsolated {
        if call.method == "update" {
          self?.update(call.arguments as? NativeArguments ?? [:])
          result(nil)
        } else {
          result(FlutterMethodNotImplemented)
        }
      }
    }
  }

  deinit {
    channel.setMethodCallHandler(nil)
  }

  private let channel: FlutterMethodChannel
  private let content: NativeViewFactory<Content>.Builder
  private let container: HostingContainer
  private var controller: UIHostingController<Content>!

  /// Events sent before Dart was ready to receive them.
  private var pending: [(String, [String: Any?])]? = []

  nonisolated func view() -> UIView {
    MainActor.assumeIsolated { container }
  }

  private func render(_ properties: NativeArguments) -> Content {
    content(properties) { [weak self] event, arguments in self?.emit(event, arguments) }
  }

  /// Keeps the `@State` of the view, because its type and position are the same.
  private func update(_ properties: NativeArguments) {
    controller.rootView = render(properties)
    let events = pending ?? []
    pending = nil
    for (event, arguments) in events { emit(event, arguments) }
  }

  private func emit(_ event: String, _ arguments: [String: Any?]) {
    if pending != nil {
      pending?.append((event, arguments))
    } else {
      channel.invokeMethod(event, arguments: arguments)
    }
  }
}

/// Fills Flutter's view and joins the controller that shows it, so SwiftUI can
/// present sheets and alerts.
private final class HostingContainer: UIView {
  private var controller: UIViewController?

  func host(_ controller: UIViewController) {
    self.controller = controller
    controller.view.backgroundColor = .clear
    controller.view.frame = bounds
    controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    // Flutter decides where the view goes, including safe areas.
    if #available(iOS 16.4, *) {
      (controller as? SafeAreaIgnoring)?.ignoreSafeArea()
    }
    addSubview(controller.view)
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    guard let controller else { return }
    if window == nil {
      controller.willMove(toParent: nil)
      controller.removeFromParent()
    } else if controller.parent == nil, let parent = parentController {
      parent.addChild(controller)
      controller.didMove(toParent: parent)
    }
  }

  private var parentController: UIViewController? {
    var responder: UIResponder? = superview
    while let current = responder {
      if let controller = current as? UIViewController { return controller }
      responder = current.next
    }
    return nil
  }
}

@MainActor
private protocol SafeAreaIgnoring {
  @available(iOS 16.4, *) func ignoreSafeArea()
}

extension UIHostingController: SafeAreaIgnoring {
  @available(iOS 16.4, *) fileprivate func ignoreSafeArea() { safeAreaRegions = [] }
}
