part of '../fuse_router.dart';

class _Scope extends InheritedWidget {
  const _Scope({
    super.key,
    required this.engine,
    required this.node,
    required super.child,
    this.entry,
    this.focus,
  });
  final _Engine engine;
  final _Node node;
  final _Entry? entry;
  final _FocusState? focus;
  static _Scope of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Scope>() ??
      (throw StateError('No Fuse Router in context'));
  @override
  bool updateShouldNotify(_Scope oldWidget) => true;
}

FuseRouter useRouter(BuildContext context) => _Scope.of(context).engine.owner;
Params useLocalSearchParams(BuildContext context) {
  final scope = _Scope.of(context);
  return (scope.entry ?? scope.node.top).match.params;
}

Params useGlobalSearchParams(BuildContext context) =>
    _Scope.of(context).engine.active.match.params;
String usePathname(BuildContext context) => useRouter(context).uri.path;
List<String> useSegments(BuildContext context) =>
    _Scope.of(context).engine.active.match.file.split('/');

class _Observer extends NavigatorObserver {
  _Observer(this.engine);
  final _Engine engine;
  bool popup = false;
  @override
  void didChangeTop(
    widgets.Route<dynamic> topRoute,
    widgets.Route<dynamic>? previousTopRoute,
  ) {
    final next = topRoute.settings is! Page;
    if (popup != next) {
      popup = next;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!engine.disposed) engine.refresh();
      });
    }
  }
}

class _LayoutHost extends StatelessWidget {
  const _LayoutHost(this.node);
  final _Node node;
  @override
  Widget build(BuildContext context) {
    if (node.empty) return const SizedBox.shrink();
    final builder = node.layout.builder;
    return _Scope(
      engine: node.engine,
      node: node,
      child: builder == null
          ? switch (node.layout.kind) {
              LayoutKind.tabs => const Tabs(),
              LayoutKind.drawer => const Drawer(),
              LayoutKind.slot => const Slot(),
              LayoutKind.stack => const Stack(),
            }
          : Builder(builder: builder),
    );
  }
}

enum Presentation { card, modal, transparentModal, formSheet }

class StackOptions {
  const StackOptions({
    this.title,
    this.headerShown = true,
    this.presentation = Presentation.card,
    this.actions = const [],
    this.nativeToolbar = false,
  });
  final String? title;
  final bool headerShown, nativeToolbar;
  final Presentation presentation;
  final List<ToolbarAction> actions;
}

class StackScreen {
  const StackScreen({required this.name, this.options = const StackOptions()});
  final String name;
  final StackOptions options;
}

class Stack extends StatelessWidget {
  const Stack({
    super.key,
    this.children = const [],
    this.screenOptions = const StackOptions(headerShown: false),
  });
  final List<StackScreen> children;
  final StackOptions screenOptions;
  static const screen = StackScreen.new;

  @override
  Widget build(BuildContext context) {
    final node = _Scope.of(context).node;
    if (node.tabs) {
      throw StateError('Stack needs a stack layout: ${node.layout.path}');
    }
    return Navigator(
      key: node.key,
      observers: [node.observer],
      pages: [for (final item in node.items) _page(context, node, item)],
      onDidRemovePage: (page) {
        final i = node.items.indexWhere((e) => page.key == ValueKey(e.id));
        if (i > 0) {
          node.items.removeAt(i).finish();
          scheduleMicrotask(() => node.engine.emit(replace: true));
        }
      },
    );
  }

  Page<Object?> _page(BuildContext context, _Node node, _Entry e) {
    final name = node.name(e.match.file);
    final options =
        children.where((c) => c.name == name).firstOrNull?.options ??
        screenOptions;
    final content = _PageContent(node, e, options);
    void popped(bool didPop, Object? value) {
      if (!didPop) return;
      final result = e.child != null && !e.child!.empty
          ? e.child!.top.result
          : e.result;
      if (result?.isCompleted == false) result!.complete(value);
    }

    final key = ValueKey(e.id);
    final modal = options.presentation == Presentation.modal;
    if (options.presentation == Presentation.transparentModal ||
        options.presentation == Presentation.formSheet) {
      return _OverlayPage(
        key: key,
        name: name,
        child: content,
        sheet: options.presentation == Presentation.formSheet,
        onPopInvoked: popped,
      );
    }
    if (_cupertino(context)) {
      return c.CupertinoPage<Object?>(
        name: name,
        key: key,
        fullscreenDialog: modal,
        onPopInvoked: popped,
        child: content,
      );
    }
    return _MaterialPage(
      node: node,
      name: name,
      key: key,
      fullscreenDialog: modal,
      onPopInvoked: popped,
      child: content,
    );
  }
}

// Each retained Navigator has its own current route. Only the foremost one
// can participate in the system's interactive Android back gesture.
class _MaterialPage extends m.MaterialPage<Object?> {
  const _MaterialPage({
    required this.node,
    required super.child,
    required super.key,
    required super.name,
    required super.fullscreenDialog,
    required super.onPopInvoked,
  });
  final _Node node;
  @override
  widgets.Route<Object?> createRoute(BuildContext context) =>
      _MaterialRoute(this);
}

class _MaterialRoute extends PageRoute<Object?>
    with m.MaterialRouteTransitionMixin<Object?> {
  _MaterialRoute(_MaterialPage page) : super(settings: page);
  _MaterialPage get page => settings as _MaterialPage;
  @override
  bool get maintainState => true;
  @override
  bool get fullscreenDialog => page.fullscreenDialog;
  @override
  bool get popGestureEnabled {
    final chain = page.node.engine.chain;
    return chain.last == page.node &&
        !chain.any((n) => n.observer.popup) &&
        super.popGestureEnabled;
  }

  @override
  Widget buildContent(BuildContext context) => page.child;
}

class _OverlayPage extends Page<Object?> {
  const _OverlayPage({
    super.key,
    required super.name,
    required this.child,
    required this.sheet,
    required super.onPopInvoked,
  });
  final Widget child;
  final bool sheet;
  @override
  widgets.Route<Object?> createRoute(BuildContext context) =>
      PageRouteBuilder<Object?>(
        settings: this,
        opaque: false,
        barrierDismissible: true,
        barrierLabel: name,
        barrierColor: const Color(0x66000000),
        pageBuilder: (context, animation, secondaryAnimation) {
          final page = ModalRoute.of(context)!.settings as _OverlayPage;
          return sheet
              ? Align(
                  alignment: Alignment.bottomCenter,
                  child: FractionallySizedBox(
                    heightFactor: .75,
                    child: page.child,
                  ),
                )
              : page.child;
        },
      );
}

class _PageContent extends StatelessWidget {
  const _PageContent(this.node, this.entry, this.options);
  final _Node node;
  final _Entry entry;
  final StackOptions options;
  @override
  Widget build(BuildContext context) {
    entry.route = ModalRoute.of(context);
    final engine = node.engine;
    final dest = entry.match;
    if (entry.child != null) {
      return entry.child!.empty
          ? const SizedBox.shrink()
          : _LayoutHost(entry.child!);
    }
    if (engine.denied(dest.file) != null || !node.items.contains(entry)) {
      return const SizedBox.shrink();
    }
    final guard = engine.pending(dest.file);
    final builder =
        engine.manifest.screens[dest.file]?.builder ?? engine.manifest.notFound;
    final body = _FocusHost(
      node,
      entry,
      Builder(
        builder: (context) {
          final child =
              builder?.call(context, dest.params) ??
              Center(child: Text('Route not found: ${dest.uri.path}'));
          if (!options.headerShown) return child;
          final title = options.title ?? node.name(dest.file);
          if (options.nativeToolbar) {
            return Column(
              children: [
                SafeArea(
                  bottom: false,
                  child: NativeToolbar(title: title, actions: options.actions),
                ),
                Expanded(child: child),
              ],
            );
          }
          if (_cupertino(context)) {
            return c.CupertinoPageScaffold(
              navigationBar: c.CupertinoNavigationBar(
                middle: Text(title),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final action in options.actions)
                      c.CupertinoButton(
                        padding: EdgeInsets.zero,
                        onPressed: action.onPressed,
                        child: Text(action.title),
                      ),
                  ],
                ),
              ),
              child: SafeArea(child: child),
            );
          }
          return m.Scaffold(
            appBar: m.AppBar(
              title: Text(title),
              actions: [
                for (final a in options.actions)
                  m.TextButton(onPressed: a.onPressed, child: Text(a.title)),
              ],
            ),
            body: child,
          );
        },
      ),
    );
    if (guard == null) entry.authorized = true;
    return widgets.Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: guard != null,
          child: TickerMode(
            enabled: guard == null,
            child: ExcludeFocus(
              excluding: guard != null,
              child: entry.authorized ? body : const SizedBox.shrink(),
            ),
          ),
        ),
        if (guard != null)
          guard.loading?.call(context) ??
              const Center(child: m.CircularProgressIndicator()),
      ],
    );
  }
}

class Link extends StatelessWidget {
  const Link({
    super.key,
    required this.href,
    required this.child,
    this.push = false,
    this.replace = false,
  });
  final String href;
  final Widget child;
  final bool push, replace;
  @override
  Widget build(BuildContext context) {
    final r = useRouter(context);
    return Semantics(
      link: true,
      linkUrl: Uri.tryParse(href),
      child: GestureDetector(
        onTap: () {
          if (push) {
            r.push<void>(href);
          } else if (replace) {
            r.replace(href);
          } else {
            r.navigate(href);
          }
        },
        child: child,
      ),
    );
  }
}

class Redirect extends StatefulWidget {
  const Redirect({super.key, required this.href});
  final String href;
  @override
  State<Redirect> createState() => _RedirectState();
}

class _RedirectState extends State<Redirect> {
  String? sent;
  @override
  Widget build(BuildContext context) {
    final r = useRouter(context);
    if (sent != widget.href) {
      sent = widget.href;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && r.uri.toString() != widget.href) r.replace(widget.href);
      });
    }
    return const SizedBox.shrink();
  }
}

/// Publish the combined disposition to WidgetsApp instead of letting an
/// inactive tab's Navigator decide whether Android should exit the app.
class _BackNotifications extends StatelessWidget {
  const _BackNotifications({required this.engine, required this.child});
  final _Engine engine;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    void report() {
      if (!context.mounted || engine.disposed || engine.root.empty) return;
      NavigationNotification(
        canHandlePop: engine.chain.any(
          (n) => n.canGoBack || (!n.tabs && n.items.last.blocked),
        ),
      ).dispatch(context);
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => report());
    return NotificationListener<NavigationNotification>(
      onNotification: (notification) {
        report();
        return true;
      },
      child: child,
    );
  }
}
