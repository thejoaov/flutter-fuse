/// Annotations for the contracts that connect Dart to Swift, Kotlin and the web.
///
/// Write a contract in a `*.native.dart` file. `fuse prebuild` reads it, finds
/// the Swift and Kotlin files with the same name and generates the rest.
/// With `web: true`, a `*.web.dart` file next to the contract implements it for
/// the browser.
library;

/// Marks a contract whose functions are written in Swift and Kotlin.
///
/// The name ends in `Spec`. Every member is a method that returns a [Future].
///
/// ```dart
/// // lib/battery/battery.native.dart
/// import 'package:fuse_native/fuse_native.dart';
///
/// @NativeModule()
/// abstract class BatterySpec {
///   /// The charge, from 0 to 100.
///   Future<int> level();
/// }
/// ```
///
/// Fuse generates a `Battery` class in `battery.g.dart`, next to the contract.
final class NativeModule {
  const NativeModule({this.web = false});

  /// Whether the `*.web.dart` file next to the contract implements it for the
  /// web, with a class that has the name of the generated one.
  final bool web;
}

/// Marks a contract whose view is written in SwiftUI and Jetpack Compose.
///
/// The name ends in `Spec`. Getters are the properties of the view, and `void`
/// methods are the events it sends to Dart.
///
/// ```dart
/// // lib/player/player.native.dart
/// import 'package:fuse_native/fuse_native.dart';
///
/// @NativeView()
/// abstract class PlayerSpec {
///   String get url;
///   void onEnded(int seconds);
/// }
/// ```
///
/// Fuse generates a `Player` widget in `player.g.dart`, next to the contract.
final class NativeView {
  const NativeView({this.web = false});

  /// Whether the `*.web.dart` file next to the contract implements it for the
  /// web, with a widget that has the name and the parameters of the generated
  /// one.
  final bool web;
}
