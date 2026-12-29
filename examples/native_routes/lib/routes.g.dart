// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
import 'package:fuse_router/fuse_router.dart' as fuse;
import "app/cities.dart" as r0;
import "app/index.dart" as r1;
import "app/profile/%5Bid%5D.dart" as r2;
import 'package:fuse_native/runtime.dart' as native;

final routeManifest = fuse.RouteManifest(
  layouts: [
  ],
  screens: [
    fuse.Screen("cities", (context, p) => r0.Cities()),
    fuse.Screen("index", (context, p) => r1.Home()),
    fuse.Screen("profile/[id]", fuse.supportsNativeRoute(const {native.TargetPlatform.iOS, native.TargetPlatform.android}) ? ((context, p) => fuse.NativeRoute(view: (props, failed) => native.NativeViewHost(name: "route/profile%2F%5Bid%5D", platforms: const {native.TargetPlatform.iOS, native.TargetPlatform.android}, properties: props, onEvent: (_, _) {}, onError: failed))) : ((context, p) => r2.Profile(id: p.path["id"]!))),
    if (fuse.supportsNativeRoute(const {native.TargetPlatform.iOS})) fuse.Screen("search", (context, p) => fuse.NativeRoute(view: (props, failed) => native.NativeViewHost(name: "route/search", platforms: const {native.TargetPlatform.iOS}, properties: props, onEvent: (_, _) {}, onError: failed))),
    if (fuse.supportsNativeRoute(const {native.TargetPlatform.android})) fuse.Screen("settings", (context, p) => fuse.NativeRoute(view: (props, failed) => native.NativeViewHost(name: "route/settings", platforms: const {native.TargetPlatform.android}, properties: props, onEvent: (_, _) {}, onError: failed))),
  ],
  notFound: null,
);

fuse.FuseRouter createFuseRouter({String? initialLocation, List<fuse.Guard> guards = const []}) =>
    fuse.FuseRouter(routeManifest, initialLocation: initialLocation, guards: guards);

final fuseRouter = fuse.setPrimaryRouter(createFuseRouter());

abstract final class Routes {
  static String cities() => fuse.buildHref("cities", {}, {});
  static String index() => fuse.buildHref("index", {}, {});
  static String profile({required String id, List<String>? tag, String? tab}) => fuse.buildHref("profile/[id]", {"id": id}, {"tag": tag, "tab": tab});
  static String search() => fuse.buildHref("search", {}, {});
  static String settings() => fuse.buildHref("settings", {}, {});
}
// dart format on
