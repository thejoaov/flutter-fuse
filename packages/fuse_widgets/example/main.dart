import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';
import 'package:fuse_widgets/fuse_widgets.dart' as fuse_widgets;

/// Registers a widget folder the way `fuse.yaml` does.
///
/// The complete app config and native sources are in the repository under
/// `examples/widgets`.
void main() {
  final mods = ModRegistry();
  fuse_widgets.createPlugin()(
    const FuseConfig(ios: IosConfig(bundleIdentifier: 'dev.fuse.streaks')),
    mods,
    const {
      'appGroup': 'group.dev.fuse.streaks',
      'widgets': ['./widgets/streak'],
    },
  );
  assert(mods.entitlements.length == 1);
}
