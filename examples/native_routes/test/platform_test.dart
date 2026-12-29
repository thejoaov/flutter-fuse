import 'package:flutter/foundation.dart';
import 'package:fuse_router/fuse_router.dart' as fuse;
import 'package:flutter_test/flutter_test.dart';
import 'package:fuse_integration/main.dart' as app;
import 'package:fuse_integration/routes.g.dart';

void main() {
  testWidgets('the manifest includes available implementations exactly once', (
    tester,
  ) async {
    const ios = bool.fromEnvironment('IOS');
    debugDefaultTargetPlatformOverride = ios
        ? TargetPlatform.iOS
        : TargetPlatform.android;
    try {
      app.main();
      await tester.pumpAndSettle();
      expect(
        routeManifest.screens.keys.where((file) => file.startsWith('profile/')),
        hasLength(1),
      );
      expect(fuseRouter.canOpen(Routes.search()), !kIsWeb && ios);
      expect(fuseRouter.canOpen(Routes.settings()), !kIsWeb && !ios);
      expect(
        find.text('SwiftUI search'),
        !kIsWeb && ios ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('Compose settings'),
        !kIsWeb && !ios ? findsOneWidget : findsNothing,
      );
      if (kIsWeb) {
        await tester.tap(find.text('Open profile'));
        await tester.pumpAndSettle();
        expect(find.text('Flutter profile 0042'), findsOneWidget);
        await tester.tap(find.text('Flutter profile 0042'));
        await tester.pumpAndSettle();
        expect(find.text('0042'), findsOneWidget);
      }
      final tabs = fuse.FuseRouter(
        fuse.RouteManifest(
          screens: [
            for (final entry in routeManifest.screens.entries)
              if (entry.key == 'index' ||
                  entry.key == 'search' ||
                  entry.key == 'settings')
                fuse.Screen('(${entry.key})/${entry.key}', entry.value.builder),
          ],
          layouts: [const fuse.Layout('', kind: fuse.LayoutKind.tabs)],
        ),
        initialLocation: '/',
      );
      addTearDown(tabs.dispose);
      await tester.pumpWidget(fuse.FuseApp.material(routerConfig: tabs));
      await tester.pumpAndSettle();
      expect(
        find.text('(search)'),
        !kIsWeb && ios ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('(settings)'),
        !kIsWeb && !ios ? findsOneWidget : findsNothing,
      );
      final missing = ios ? Routes.settings() : Routes.search();
      tabs.push<void>(missing);
      await tester.pumpAndSettle();
      expect(find.text('Route not found: $missing'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
