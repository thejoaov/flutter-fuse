import 'commands.dart';
import 'playground.dart';
import 'sky.dart';
import 'starter.dart';

// Keep the templates available in compiled and globally installed executables.
Map<String, String> starterFiles(
  String name, {
  required bool router,
  required bool materialUi,
}) {
  final files = {
    'lib/main.dart': '''import 'package:material_ui/material_ui.dart';

import '${router ? 'routes.g.dart' : 'app/_layout.dart'}';
import 'starter.dart';

void main() => runApp(const MyApp());

class MyApp extends StatefulWidget {
  const MyApp({super.key});
  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  bool dark = false;

  @override
  Widget build(BuildContext context) => MaterialApp${router ? '.router' : ''}(
    title: '$name',
    debugShowCheckedModeBanner: false,
    theme: starterTheme(dark),
    builder: (context, child) => AppFrame(
      name: '$name',
      onToggle: () => setState(() => dark = !dark),
      child: child!,
    ),
    ${router ? 'routerConfig: fuseRouter' : 'home: const AppTabs()'},
  );
}
''',
    'lib/app/_layout.dart': router ? _routerTabs : _localTabs,
    'lib/app/index.dart': '''import 'package:material_ui/material_ui.dart';

${router ? "import '../routes.g.dart';\n" : ''}import '../sky.dart';
import '../starter.dart';

class Home extends StatelessWidget {
  ${router ? 'const Home({super.key});' : 'const Home({super.key, required this.openPlayground});\n  final VoidCallback openPlayground;'}

  @override
  Widget build(BuildContext context) => PageBody(
    children: [
      Flight(
        sky: Theme.of(context).brightness == Brightness.dark
            ? Sky.midnight
            : Sky.sunrise,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Hello, world!',
              style: TextStyle(
                color: Colors.white,
                fontSize: MediaQuery.sizeOf(context).width >= 720 ? 51 : 36,
                height: 1.1,
                fontWeight: FontWeight.w800,
                letterSpacing: -1.65,
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              'Your Fuse app is running.',
              style: TextStyle(color: Colors.white, fontSize: 17, height: 1.35),
            ),
            const SizedBox(height: 22),
            FilledButton.icon(
              onPressed: ${router ? '() => fuseRouter.navigate(Routes.playground())' : 'openPlayground'},
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: const Color(0xff472eb0),
                minimumSize: const Size(0, 48),
                padding: const EdgeInsets.symmetric(
                  horizontal: 19,
                  vertical: 10,
                ),
              ),
              icon: const Icon(Icons.tune_rounded, size: 20),
              label: const Text(
                'Open playground',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 30),
      const Heading('First steps'),
      const SizedBox(height: 10),
      const _Step(
        Icons.code_rounded,
        'Edit your first screen',
        'Change “Hello, world!” in lib/app/index.dart. Save your file and press r in the Fuse session to hot reload.',
      ),
      const _Step(
        Icons.add_box_outlined,
        'Add a tab',
        'Create lib/app/profile.dart with a Profile widget. ${router ? 'Add a TabScreen named profile to lib/app/_layout.dart and run fuse routes.' : 'Add it to the IndexedStack and add a matching BottomNavigationBarItem in lib/app/_layout.dart.'}',
      ),
      const _Step(
        Icons.palette_outlined,
        'Customize your app',
        'Change the colors in lib/starter.dart or edit the sky palettes in lib/sky.dart. Switch themes in the header to check both versions.',
      ),
    ],
  );
}

class _Step extends StatelessWidget {
  const _Step(this.icon, this.title, this.detail);

  final IconData icon;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final border = Border(bottom: BorderSide(color: colors.outlineVariant));
    return ExpansionTile(
      shape: border,
      collapsedShape: border,
      tilePadding: const EdgeInsets.symmetric(vertical: 8),
      childrenPadding: const EdgeInsets.only(left: 56, bottom: 18, right: 18),
      leading: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.primary.withAlpha(24),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsets.all(9),
          child: Icon(icon, color: colors.primary, size: 22),
        ),
      ),
      title: Text(
        title,
        style: const TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w600,
          letterSpacing: -.3,
        ),
      ),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: SelectableText(
            detail,
            style: TextStyle(
              fontSize: 16,
              height: 1.5,
              color: colors.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}
''',
    'lib/app/playground.dart': playground,
    'lib/app/commands.dart': commands,
    'lib/starter.dart': starter,
    'lib/sky.dart': sky,
    'test/widget_test.dart': '''import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:$name/main.dart';

void main() {
  testWidgets('explore the starter and keep the flight settings', (
    tester,
  ) async {
    await tester.pumpWidget(const MyApp());
    await tester.pumpAndSettle();
    expect(find.text('Hello, world!'), findsOneWidget);

    Future<void> tap(String text) async {
      await tester.ensureVisible(find.text(text));
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.byIcon(Icons.dark_mode_outlined));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.light_mode_outlined), findsOneWidget);
    await tap('Open playground');
    await tap('Midnight');
    await tap('Commands');
    expect(find.text('Command reference'), findsOneWidget);
    await tap('Playground');
    expect(find.text('Flight controls'), findsOneWidget);
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Midnight'))
          .selected,
      isTrue,
    );
    await tap('Home');
    await tap('Edit your first screen');
    expect(find.textContaining('lib/app/index.dart'), findsOneWidget);
  });
}
''',
  };
  if (materialUi) return files;
  return files.map(
    (path, source) => MapEntry(
      path,
      source.replaceFirst(
        'package:material_ui/material_ui.dart',
        'package:flutter/material.dart',
      ),
    ),
  );
}

const _routerTabs = r'''import 'package:material_ui/material_ui.dart';
import 'package:fuse_router/fuse_router.dart' as fuse;

class AppTabs extends StatelessWidget {
  const AppTabs({super.key});

  @override
  Widget build(BuildContext context) => const fuse.Tabs(
    children: [
      fuse.TabScreen(
        name: 'index',
        options: fuse.TabsOptions(
          title: 'Home',
          icon: Icon(Icons.home_rounded),
        ),
      ),
      fuse.TabScreen(
        name: 'playground',
        options: fuse.TabsOptions(
          title: 'Playground',
          icon: Icon(Icons.tune_rounded),
        ),
      ),
      fuse.TabScreen(
        name: 'commands',
        options: fuse.TabsOptions(
          title: 'Commands',
          icon: Icon(Icons.terminal_rounded),
        ),
      ),
    ],
  );
}
''';

const _localTabs = r'''import 'package:material_ui/material_ui.dart';

import 'commands.dart';
import 'index.dart';
import 'playground.dart';

class AppTabs extends StatefulWidget {
  const AppTabs({super.key});

  @override
  State<AppTabs> createState() => _AppTabsState();
}

class _AppTabsState extends State<AppTabs> {
  int index = 0;

  void select(int tab) => setState(() => index = tab);

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Expanded(
        child: IndexedStack(
          index: index,
          children: [
            Home(openPlayground: () => select(1)),
            const Playground(),
            const Commands(),
          ],
        ),
      ),
      BottomNavigationBar(
        currentIndex: index,
        onTap: select,
        type: BottomNavigationBarType.fixed,
        items: const [
          BottomNavigationBarItem(
            icon: Icon(Icons.home_rounded),
            label: 'Home',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.tune_rounded),
            label: 'Playground',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.terminal_rounded),
            label: 'Commands',
          ),
        ],
      ),
    ],
  );
}
''';
