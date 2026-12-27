import 'package:fuse_native/fuse_native.dart';

/// A timer drawn in SwiftUI, Jetpack Compose and HTML.
@NativeView(web: true)
abstract class PlayerSpec {
  /// The text above the progress bar.
  String get title;

  /// How long it plays, in seconds.
  int get duration;

  /// Runs when the time is over.
  void onEnded(int seconds);
}
