part of '../fuse_router.dart';

typedef FocusEffect = VoidCallback? Function();

void useFocusEffect(
  BuildContext context,
  FocusEffect effect, {
  List<Object?> dependencies = const [],
  bool onlyWhenAppActive = false,
  Object? key,
}) {
  final host = _Scope.of(context).focus;
  if (host == null) {
    throw StateError('useFocusEffect must be called inside a screen');
  }
  host.register(context, key, effect, dependencies, onlyWhenAppActive);
}

class _Effect {
  _Effect(this.callback, this.dependencies, this.activeOnly);
  FocusEffect callback;
  List<Object?> dependencies;
  bool activeOnly;
  bool started = false;
  VoidCallback? cleanup;
  void stop() {
    if (!started) return;
    started = false;
    final old = cleanup;
    cleanup = null;
    old?.call();
  }
}

class _FocusHost extends StatefulWidget {
  const _FocusHost(this.node, this.entry, this.child);
  final _Node node;
  final _Entry entry;
  final Widget child;
  @override
  State<_FocusHost> createState() => _FocusState();
}

class _FocusState extends State<_FocusHost> with WidgetsBindingObserver {
  final effects = <(BuildContext, Object?), _Effect>{};
  final retired = <_Effect>[];
  bool scheduled = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => sync();
  void register(
    BuildContext context,
    Object? key,
    FocusEffect callback,
    List<Object?> deps,
    bool activeOnly,
  ) {
    final id = (context, key);
    final old = effects[id];
    if (old != null && listEquals(old.dependencies, deps)) {
      old.callback = callback;
      old.activeOnly = activeOnly;
    } else {
      if (old != null) retired.add(old);
      effects[id] = _Effect(callback, List.of(deps), activeOnly);
    }
    schedule();
  }

  void schedule() {
    if (scheduled) return;
    scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      scheduled = false;
      if (mounted) sync();
    });
  }

  void stopRetired() {
    final previous = retired.toList();
    retired.clear();
    for (final effect in previous) {
      effect.stop();
    }
  }

  void sync() {
    stopRetired();
    final engine = widget.node.engine;
    final focused =
        !engine.root.empty &&
        engine.active == widget.entry &&
        engine.pending(widget.entry.match.file) == null &&
        !engine.chain.any((n) => n.observer.popup);
    for (final pair in effects.entries.toList()) {
      final effect = pair.value;
      if (!pair.key.$1.mounted) {
        effect.stop();
        effects.remove(pair.key);
        continue;
      }
      if (!focused ||
          effect.activeOnly &&
              WidgetsBinding.instance.lifecycleState !=
                  AppLifecycleState.resumed) {
        effect.stop();
      } else if (!effect.started) {
        effect.started = true;
        effect.cleanup = effect.callback();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    schedule();
    return _Scope(
      engine: widget.node.engine,
      node: widget.node,
      entry: widget.entry,
      focus: this,
      child: widget.child,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    stopRetired();
    for (final e in effects.values) {
      e.stop();
    }
    super.dispose();
  }
}
