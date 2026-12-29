// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
import 'package:fuse_router/fuse_router.dart' as fuse;
import "app/(home)/index.dart" as r0;
import "app/(home,search)/profile/%5Bid%5D.dart" as r1;
import "app/(search)/search.dart" as r2;
import "app/_layout.dart" as r3;

final routeManifest = fuse.RouteManifest(
  layouts: [
    fuse.Layout("", kind: fuse.LayoutKind.tabs, anchor: null, builder: (context) => r3.MainTabs()),
  ],
  screens: [
    fuse.Screen("(home)/index", (context, p) => r0.Home()),
    fuse.Screen("(home)/profile/[id]", (context, p) => r1.Profile(id: p.path["id"]!, tab: p.query.containsKey("tab") ? p.query["tab"]! : 'overview')),
    fuse.Screen("(search)/profile/[id]", (context, p) => r1.Profile(id: p.path["id"]!, tab: p.query.containsKey("tab") ? p.query["tab"]! : 'overview')),
    fuse.Screen("(search)/search", (context, p) => r2.Search()),
  ],
  notFound: null,
);

fuse.FuseRouter createFuseRouter({String? initialLocation, List<fuse.Guard> guards = const []}) =>
    fuse.FuseRouter(routeManifest, initialLocation: initialLocation, guards: guards);

final fuseRouter = fuse.setPrimaryRouter(createFuseRouter());

abstract final class Routes {
  static String index() => fuse.buildHref("(home)/index", {}, {});
  static String profile({required String id, String? tab}) => fuse.buildHref("(home,search)/profile/[id]", {"id": id}, {"tab": tab});
  static String search() => fuse.buildHref("(search)/search", {}, {});
}
// dart format on
