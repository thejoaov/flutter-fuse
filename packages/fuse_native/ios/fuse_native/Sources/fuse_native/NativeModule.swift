import Flutter

/// The named arguments of a call, in the types of Flutter's standard codec.
public typealias NativeArguments = [String: Any]

/// Thrown by the generated code when Dart calls a function it does not know.
public struct UnknownNativeMethod: Error {
  public init() {}
}

/// Answers the calls that Dart makes to the module `name`.
@MainActor
public func registerNativeModule(
  _ name: String,
  with registrar: FlutterPluginRegistrar,
  call: @escaping @MainActor (_ method: String, _ arguments: NativeArguments) async throws -> Any?
) {
  let channel = FlutterMethodChannel(
    name: "fuse/\(name)", binaryMessenger: registrar.messenger())
  channel.setMethodCallHandler { request, result in
    Task { @MainActor in
      do {
        result(try await call(request.method, request.arguments as? NativeArguments ?? [:]))
      } catch is UnknownNativeMethod {
        result(FlutterMethodNotImplemented)
      } catch {
        result(
          FlutterError(
            code: String(describing: type(of: error)),
            message: error.localizedDescription,
            details: nil))
      }
    }
  }
}

/// The value of a nullable argument. Flutter sends null as `NSNull`.
public func nativeOptional(_ value: Any?) -> Any? {
  value is NSNull ? nil : value
}
