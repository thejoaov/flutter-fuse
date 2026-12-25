import 'package:fuse_widgets/fuse_widgets.dart';

const _widgets = FuseWidgetData('goals');

/// The goals of the day. A real app keeps them in a database.
class GoalsRepository {
  int _done = 1;
  final _handled = <String>{};

  /// Shows the goals on the home screen, and handles the button there.
  Future<void> start() async {
    _widgets.listen((action) async {
      // The same tap can arrive twice, for example when the app closes here.
      if (action.name == 'finish' && _handled.add(action.id)) _done++;
      await _show();
    });
    await _show();
  }

  Future<void> _show() => _widgets.update({'done': _done, 'total': 5});
}
