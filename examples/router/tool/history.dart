import 'package:material_ui/material_ui.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:fuse_router/fuse_router.dart' as f;

void main() {
  usePathUrlStrategy();
  final guard = f.Guard('(b)/private', access: f.Access.allowed);
  final manifest = f.RouteManifest(
    layouts: [const f.Layout('', kind: f.LayoutKind.tabs)],
    screens: [
      for (final s in [
        '(a)/index',
        '(b)/search',
        '(a)/p/[id]',
        '(b)/p/[id]',
        '(b)/private',
        '(b)/other',
      ])
        f.Screen(s, (ctx, p) {
          final r = f.useRouter(ctx);
          return Scaffold(
            body: Column(
              children: [
                Text('show $s ${p["id"] ?? ""}'),
                for (final (i, cb) in <(String, VoidCallback)>[
                  ('group a', () => r.push<void>('/(a)/p/42')),
                  ('group b', () => r.push<void>('/(b)/p/42')),
                  ('replace', () => r.replace('/(b)/p/88')),
                  ('private', () => r.push<void>('/private')),
                  ('other', () => r.push<void>('/other')),
                  ('logout', () => guard.update(f.Access.denied)),
                ])
                  SizedBox(
                    height: 60,
                    width: 300,
                    child: TextButton(onPressed: cb, child: Text(i)),
                  ),
              ],
            ),
          );
        }),
    ],
  );
  runApp(
    f.FuseApp.material(routerConfig: f.FuseRouter(manifest, guards: [guard])),
  );
}
