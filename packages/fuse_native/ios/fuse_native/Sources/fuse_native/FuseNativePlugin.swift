import Flutter

/// The modules and views of an app. Fuse generates the implementation, a class
/// that Objective-C sees as `FuseModules`.
public protocol NativeModules {
  @MainActor static func register(with registrar: FlutterPluginRegistrar)
}

/// Connects the generated modules to every Flutter engine of the app.
public final class FuseNativePlugin: NSObject, FlutterPlugin {
  public static func register(with registrar: FlutterPluginRegistrar) {
    // An app without contracts has no generated class.
    guard let modules = NSClassFromString("FuseModules") as? NativeModules.Type else { return }
    MainActor.assumeIsolated { modules.register(with: registrar) }
  }
}
