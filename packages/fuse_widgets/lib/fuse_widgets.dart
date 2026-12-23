/// Home screen widgets drawn with Flutter.
///
/// Declare a [FuseWidget], list its file in the `fuse_widgets` plugin of your
/// Fuse config, and call [FuseWidget.update] when its data changes:
///
/// ```dart
/// final streakWidget = FuseWidget<int>(
///   name: 'Streak',
///   builder: (context, days, size) => Center(child: Text('$days days')),
/// );
///
/// await streakWidget.update(12);
/// ```
library;

export 'src/fuse_widget.dart'
    show FuseWidget, FuseWidgetBuilder, FuseWidgetSize;
