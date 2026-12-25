/// Home screen widgets, drawn with Flutter or written in Swift and Kotlin.
///
/// To draw one with Flutter, declare a [FuseWidget], list its file in the `fuse_widgets` plugin of your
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
///
/// A widget written in Swift or Kotlin gets its data from [FuseWidgetData]:
///
/// ```dart
/// const goals = FuseWidgetData('goals');
///
/// await goals.update({'done': 3, 'total': 5});
/// ```
library;

export 'src/fuse_widget.dart'
    show FuseWidget, FuseWidgetBuilder, FuseWidgetSize;
export 'src/widget_data.dart' show FuseWidgetAction, FuseWidgetData;
