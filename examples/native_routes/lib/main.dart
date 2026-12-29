import 'package:flutter/widgets.dart';
import 'package:fuse_router/fuse_router.dart' as fuse;

import 'routes.g.dart';

void main() => runApp(fuse.FuseApp.material(routerConfig: fuseRouter));
