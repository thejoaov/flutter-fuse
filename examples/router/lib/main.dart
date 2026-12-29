import 'package:flutter/widgets.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:fuse_router/fuse_router.dart' as fuse;

import 'routes.g.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  usePathUrlStrategy();
  runApp(
    fuse.FuseApp.material(
      routerConfig: fuseRouter,
      restorationScopeId: 'router-demo',
    ),
  );
}
