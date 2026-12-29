part of '../fuse_router.dart';

bool supportsNativeRoute(Set<TargetPlatform> platforms) =>
    !kIsWeb && platforms.contains(defaultTargetPlatform);

typedef NativeRouteErrorBuilder = Widget Function(
  BuildContext,
  Object,
  VoidCallback,
);
typedef NativeRouteView = Widget Function(
  Map<String, Object?>,
  ValueChanged<Object>,
);

/// The generated manifest supplies the view factory so Dart-only apps don't
/// import fuse_native. A channel belongs to one presentation, never to a URL.
class NativeRoute extends StatelessWidget {
  const NativeRoute({super.key, required this.view});
  final NativeRouteView view;
  @override
  Widget build(BuildContext context) {
    final scope = _Scope.of(context);
    // No guarantee of native-surface isolation under Offstage. Tear down
    // the entire presentation, including its command port and pending waits.
    if (scope.engine.pending(scope.entry!.match.file) != null) {
      return const SizedBox.shrink();
    }
    return _Presentation(view);
  }
}

class _Presentation extends StatefulWidget {
  const _Presentation(this.view);
  final NativeRouteView view;
  @override
  State<_Presentation> createState() => _NativeRouteState();
}

class _NativeRouteState extends State<_Presentation>
    with WidgetsBindingObserver {
  static int _serial = 0;
  MethodChannel port = MethodChannel('fuse/routes/${++_serial}');
  late _Engine engine;
  late _Entry entry;
  final waits = <String, Completer<Object?>>{};
  bool removed = false, canPop = true, suspended = false, listening = false;
  int focusGeneration = 0;
  void checkFocus() {
    if (!focused) {
      retry = null;
      focusGeneration++;
    }
  }

  int attempt = 0, generation = 0;
  VoidCallback? retry;
  Object? error;
  bool get focused =>
      !removed &&
      !engine.root.empty &&
      engine.active == entry &&
      engine.pending(entry.match.file) == null &&
      engine.denied(entry.match.file) == null &&
      !engine.chain.any((n) => n.observer.popup) &&
      !suspended;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    port.setMethodCallHandler(handle);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = _Scope.of(context);
    engine = scope.engine;
    entry = scope.entry!;
    entry.onRemoved = remove;
    if (!listening) {
      listening = true;
      engine.addListener(checkFocus);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (mounted) setState(() {});
  }

  void remove() {
    removed = true;
    retry = null;
    for (final c in waits.values) {
      if (!c.isCompleted) {
        c.completeError(
          PlatformException(code: 'cancelled', message: 'Source removed'),
        );
      }
    }
    waits.clear();
  }

  @override
  void dispose() {
    remove();
    WidgetsBinding.instance.removeObserver(this);
    entry.onRemoved = null;
    engine.removeListener(checkFocus);
    port.setMethodCallHandler(null);
    super.dispose();
  }

  void blocked(bool popped, Object? result) {
    if (popped || canPop || removed) return;
    final resume = engine._retry ?? () => engine.back(result);
    // A bulk dismissal may have just made this entry the top page.
    if (!focused) return;
    setState(() {
      retry = resume;
      attempt++;
    });
  }

  Future<Object?> handle(MethodCall call) async {
    final args = call.arguments as Map<Object?, Object?>? ?? const {};
    final id = args['request'] as String?;
    if (removed || error != null) throw PlatformException(code: 'cancelled');
    switch (call.method) {
      case 'cancel':
        final pending = waits.remove(id);
        if (pending != null && !pending.isCompleted) {
          pending.completeError(PlatformException(code: 'cancelled'));
        }
        return null;
      case 'canPop':
        setState(() => canPop = args['value'] as bool);
        return null;
      case 'suspend':
        setState(() => suspended = args['value'] as bool);
        checkFocus();
        return null;
    }
    if (!focused) throw PlatformException(code: 'unfocused');
    if (call.method == 'retry') {
      final resume = retry;
      if (resume == null || args['attempt'] != attempt) {
        throw PlatformException(code: 'expired');
      }
      final before = focusGeneration;
      final bypass = !canPop;
      setState(() {
        retry = null;
        canPop = true;
      });
      await WidgetsBinding.instance.endOfFrame;
      try {
        if (!focused || before != focusGeneration) {
          throw PlatformException(code: 'expired');
        }
        resume();
      } finally {
        if (bypass && mounted && !removed) setState(() => canPop = false);
      }
      return null;
    }
    if (call.method == 'back') return engine.back(args['result']);
    if (call.method == 'dismissAll') {
      engine.owner.dismissAll();
      return null;
    }
    if (call.method == 'dismiss') {
      engine.owner.dismiss(args['count'] as int? ?? 1);
      return null;
    }
    if (call.method == 'setParams') {
      final map = Map<String, Object?>.from(args['changes']! as Map);
      engine.setParams(
        map.map((k, v) => MapEntry(k, v is List ? v.cast<String>() : v)),
      );
      return null;
    }
    final href = args['href'] as String?;
    if (href == null) throw PlatformException(code: 'invalid');
    final op = switch (call.method) {
      'push' || 'select' => _Op.push,
      'replace' => _Op.replace,
      'navigate' => _Op.navigate,
      'dismissTo' => _Op.dismissTo,
      _ => throw MissingPluginException(call.method),
    };
    final result = call.method == 'select' ? Completer<Object?>() : null;
    if (!engine.move(href, op, result: result)) {
      throw PlatformException(code: 'rejected');
    }
    if (result == null) return null;
    final key = id!;
    final wait = waits[key] = Completer<Object?>();
    result.future.then((value) {
      if (wait.isCompleted) return;
      if (!_valid(value)) {
        wait.completeError(PlatformException(code: 'typeMismatch'));
      } else {
        wait.complete(value);
      }
    });
    try {
      return await wait.future;
    } finally {
      waits.remove(key);
    }
  }

  bool _valid(Object? value) =>
      value == null ||
      value is String ||
      value is bool ||
      value is int ||
      value is double ||
      value is Uint8List ||
      value is List<Object?> && value.every(_valid) ||
      value is Map<Object?, Object?> &&
          value.keys.every((k) => k is String) &&
          value.values.every(_valid);

  @override
  Widget build(BuildContext context) {
    final owner = engine.owner;
    if (!focused) retry = null;
    final failure = error;
    if (failure != null) {
      void recreate() => setState(() {
        error = null;
        generation++;
        port.setMethodCallHandler(null);
        port = MethodChannel('fuse/routes/${++_serial}')
          ..setMethodCallHandler(handle);
      });
      return owner.nativeRouteErrorBuilder?.call(context, failure, recreate) ??
          Center(
            child: GestureDetector(
              onTap: recreate,
              child: const Text('Could not open this screen. Tap to retry.'),
            ),
          );
    }
    final media = MediaQuery.of(context);
    List<double> insets(EdgeInsets v) => [v.left, v.top, v.right, v.bottom];
    final dest = entry.match;
    final props = <String, Object?>{
      'port': port.name,
      'uri': dest.uri.toString(),
      'file': dest.file,
      'path': dest.params.path.toMap(),
      'query': dest.params.query.toMap(),
      'available': engine.manifest.screens.keys.toList(),
      'focused': focused,
      'active':
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
      'attempt': retry == null ? null : attempt,
      'padding': insets(media.padding),
      'keyboard': insets(media.viewInsets),
    };
    final token = generation;
    return PopScope<Object?>(
      canPop: canPop,
      onPopInvokedWithResult: blocked,
      child: KeyedSubtree(
        key: ValueKey(token),
        child: widget.view(props, (e) {
          if (mounted && !removed && token == generation) {
            setState(() => error = e);
          }
        }),
      ),
    );
  }
}
