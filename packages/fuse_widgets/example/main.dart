import 'package:flutter/widgets.dart';
import 'package:fuse_widgets/fuse_widgets.dart';

/// Shows the current streak on the home screen.
///
/// The Fuse config points at the file that declares it:
///
/// ```yaml
/// plugins:
///   - name: fuse_widgets
///     options:
///       appGroup: group.com.example.app
///       widgets:
///         - name: Streak
///           ios: lib/streak_widget.dart
///           android: lib/streak_widget.dart
/// ```
final streakWidget = FuseWidget<int>(
  name: 'Streak',
  url: 'example://streak',
  semanticLabel: (days) => '$days days in a row',
  builder:
      (context, days, size) => Center(
        child: Text(
          size == FuseWidgetSize.small ? '$days' : '$days days in a row',
          style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold),
        ),
      ),
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await streakWidget.update(12);
  runApp(
    const Center(child: Text('12 days', textDirection: TextDirection.ltr)),
  );
}
