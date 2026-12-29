part of '../fuse_router.dart';

bool _cupertino(BuildContext context) =>
    context.dependOnInheritedWidgetOfExactType<_Style>()?.cupertino ??
    (defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.macOS);

class _Style extends InheritedWidget {
  const _Style(this.cupertino, {required super.child});
  final bool cupertino;
  @override
  bool updateShouldNotify(_Style oldWidget) => oldWidget.cupertino != cupertino;
}

class FuseApp extends StatelessWidget {
  const FuseApp({
    super.key,
    this.routerConfig,
    this.restorationScopeId,
    this.title = '',
  }) : _fixed = null;
  const FuseApp.material({
    super.key,
    this.routerConfig,
    this.restorationScopeId,
    this.title = '',
  }) : _fixed = false;
  const FuseApp.cupertino({
    super.key,
    this.routerConfig,
    this.restorationScopeId,
    this.title = '',
  }) : _fixed = true;
  final bool? _fixed;
  final FuseRouter? routerConfig;
  final String? restorationScopeId;
  final String title;
  @override
  Widget build(BuildContext context) {
    final ios = _fixed ?? _cupertino(context);
    final config = routerConfig ?? router;
    return _Style(
      ios,
      child: ios
          ? c.CupertinoApp.router(
              routerConfig: config,
              restorationScopeId: restorationScopeId,
              title: title,
            )
          : m.MaterialApp.router(
              routerConfig: config,
              restorationScopeId: restorationScopeId,
              title: title,
            ),
    );
  }
}

class Slot extends StatelessWidget {
  const Slot({super.key});
  @override
  Widget build(BuildContext context) => const Stack();
}

class TabsOptions {
  const TabsOptions({this.title, this.icon, String? href = _auto})
    : href = href == _auto ? null : href,
      hidden = href == null;
  static const _auto = '\u0000automatic';
  final String? title, href;
  final Widget? icon;
  final bool hidden;
}

class TabScreen {
  const TabScreen({required this.name, this.options = const TabsOptions()});
  final String name;
  final TabsOptions options;
}

class Drawer extends Tabs {
  const Drawer({super.key, super.children}) : super._drawer();
  static const screen = TabScreen.new;
}

class NativeTabs extends Tabs {
  const NativeTabs({super.key, super.children}) : super._native();
  static const screen = TabScreen.new;
}

class Tabs extends StatefulWidget {
  const Tabs({super.key, this.children = const []})
    : _drawerMode = false,
      _nativeMode = false;
  const Tabs._drawer({super.key, this.children = const []})
    : _drawerMode = true,
      _nativeMode = false;
  const Tabs._native({super.key, this.children = const []})
    : _drawerMode = false,
      _nativeMode = true;
  final bool _drawerMode, _nativeMode;
  final List<TabScreen> children;
  static const screen = TabScreen.new;
  @override
  State<Tabs> createState() => _TabsState();
}

class _TabsState extends State<Tabs> {
  final warned = <String>{};
  @override
  Widget build(BuildContext context) {
    final node = _Scope.of(context).node;
    if (!node.tabs) {
      throw StateError(
        'Declare LayoutKind.tabs or drawer for ${node.layout.path}',
      );
    }
    final names = node.names;
    final declared = {for (final s in widget.children) s.name: s.options};
    final visible = <String, TabsOptions>{};
    for (final name in {
      ...declared.keys,
      if (names.contains('index')) 'index',
      ...names,
    }) {
      final options = declared[name] ?? const TabsOptions();
      if (options.hidden ||
          !names.contains(name) ||
          node.engine.denied(node.fileFor(name)) != null) {
        continue;
      }
      final href = options.href;
      if (href != null) {
        final uri = Uri.tryParse(href);
        final dest = uri == null
            ? null
            : node.engine.manifest.matcher.match(
                uri,
                active: node.fileFor(name),
              );
        if (dest == null ||
            node.engine.denied(dest.file) != null ||
            (node.layout.path.isNotEmpty &&
                !dest.file.startsWith('${node.layout.path}/')) ||
            node.name(dest.file) != name) {
          continue;
        }
      }
      if (node.target(name) == null && href == null) {
        assert(() {
          if (warned.add(name)) {
            debugPrint(
              'Fuse Router: missing href for dynamic tab $name. Use href: null to hide it.',
            );
          }
          return true;
        }());
        continue;
      }
      visible[name] = options;
    }
    final keys = visible.keys.toList();
    node.initial = names.contains('index') && node.target('index') != null
        ? 'index'
        : keys.firstOrNull;
    node.initialHref = visible[node.initial]?.href;
    if (node.needsInitialTab) {
      node.needsInitialTab = false;
      final name = node.initial;
      if (name != null) {
        final href = node.initialHref;
        final start = href == null
            ? node.target(name)
            : node.engine.manifest.matcher.match(
                Uri.parse(href),
                active: node.fileFor(name),
              );
        if (start != null) {
          node.clear();
          node.engine._insert(node, start, _Op.external, null);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) node.engine.emit(replace: true);
          });
        }
      }
    }
    final labels = [for (final n in keys) visible[n]!.title ?? n];
    final index = keys.indexOf(node.selected ?? '');
    void select(int i) =>
        node.engine.select(node, keys[i], visible[keys[i]]!.href);
    final body = IndexedStack(
      index: node.branches.keys.toList().indexOf(node.selected!),
      children: [
        for (final b in node.branches.entries)
          TickerMode(
            key: ValueKey(b.key),
            enabled: b.key == node.selected,
            child: HeroControllerScope.none(child: _LayoutHost(b.value)),
          ),
      ],
    );
    if (keys.isEmpty) return body;
    if (widget._drawerMode) {
      return m.Scaffold(
        appBar: m.AppBar(title: Text(index < 0 ? '' : labels[index])),
        drawer: m.Drawer(
          child: SafeArea(
            child: Builder(
              builder: (ctx) => m.ListView(
                children: [
                  for (int i = 0; i < keys.length; i++)
                    m.ListTile(
                      title: Text(labels[i]),
                      selected: i == index,
                      onTap: () {
                        Navigator.pop(ctx);
                        select(i);
                      },
                    ),
                ],
              ),
            ),
          ),
        ),
        body: body,
      );
    }
    final ios = _cupertino(context);
    final native = widget._nativeMode && _nativeSupported;
    Widget bar;
    if (native) {
      bar = SafeArea(
        top: false,
        child: _NativeBar(labels: labels, index: index, onTap: select),
      );
    } else if (keys.length < 2 || index < 0) {
      bar = SafeArea(
        top: false,
        child: Row(
          children: [
            for (int i = 0; i < keys.length; i++)
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => select(i),
                  child: SizedBox(
                    height: 50,
                    child: Center(child: Text(labels[i])),
                  ),
                ),
              ),
          ],
        ),
      );
    } else {
      final items = [
        for (int i = 0; i < keys.length; i++)
          BottomNavigationBarItem(
            label: labels[i],
            icon:
                visible[keys[i]]!.icon ??
                Text(labels[i].isEmpty ? '' : labels[i][0]),
          ),
      ];
      bar = ios
          ? c.CupertinoTabBar(items: items, currentIndex: index, onTap: select)
          : m.BottomNavigationBar(
              items: items,
              currentIndex: index,
              onTap: select,
              type: m.BottomNavigationBarType.fixed,
            );
    }
    return ColoredBox(
      color: ios
          ? c.CupertinoColors.systemBackground.resolveFrom(context)
          : m.Theme.of(context).colorScheme.surface,
      child: Column(
        children: [
          Expanded(child: body),
          bar,
        ],
      ),
    );
  }
}
