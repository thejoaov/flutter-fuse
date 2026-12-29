part of '../fuse_router.dart';

enum _Op { push, navigate, replace, dismissTo, external }

class _Entry {
  _Entry(this.id, this.match, {this.child, this.result});
  final int id;
  bool authorized = false;
  VoidCallback? onRemoved;
  Map<String, String>? restoredOwners;
  Destination match;
  final _Node? child;
  final Completer<Object?>? result;
  widgets.Route<dynamic>? route;
  bool get blocked => route?.popDisposition == RoutePopDisposition.doNotPop;
  void finish([Object? value]) {
    if (child != null && !child!.empty) {
      final pending = child!.top.result;
      if (pending != null && !pending.isCompleted) pending.complete(value);
    }
    onRemoved?.call();
    child?.clear();
    if (result?.isCompleted == false) result!.complete(value);
  }
}

/// A layout owns either one stack or a set of independently retained branches.
class _Node {
  _Node(this.engine, this.layout);
  final _Engine engine;
  final Layout layout;
  final key = GlobalKey<NavigatorState>();
  final items = <_Entry>[];
  final branches = <String, _Node>{};
  String? selected, initial, initialHref;
  bool needsInitialTab = false;
  late final observer = _Observer(engine);
  _Node? get branch => branches[selected];
  bool get tabs =>
      layout.kind == LayoutKind.tabs || layout.kind == LayoutKind.drawer;
  bool get empty => tabs ? branch == null || branch!.empty : items.isEmpty;
  _Node? get next => tabs ? branch : items.lastOrNull?.child;
  bool get canGoBack => tabs
      ? initial != null && selected != initial
      : items.length > 1 || observer.popup;
  Iterable<_Node> get chain sync* {
    yield this;
    if (next != null) yield* next!.chain;
  }

  _Entry get top => chain.last.items.last;
  void clear() {
    for (final item in items) {
      item.finish();
    }
    for (final node in branches.values) {
      node.clear();
    }
    items.clear();
    branches.clear();
    selected = null;
  }

  String name(String file) {
    final relative = layout.path.isEmpty
        ? file
        : file.substring(layout.path.length + 1);
    final child = engine._childLayout(this, file);
    if (child != null) {
      return child.path.substring(
        layout.path.isEmpty ? 0 : layout.path.length + 1,
      );
    }
    return relative.endsWith('/index')
        ? relative.substring(0, relative.length - 6)
        : relative;
  }

  String fileFor(String name) =>
      [if (layout.path.isNotEmpty) layout.path, name].join('/');
  List<String> get names => {
    for (final f in engine.manifest.screens.keys)
      if (layout.path.isEmpty || f.startsWith('${layout.path}/')) name(f),
  }.toList()..sort();
  Destination? target(String name, {Destination? parent}) {
    final file = fileFor(name);
    final source = parent ?? (empty ? null : top.match);
    final inherited = <String, Object>{};
    if (source != null) {
      for (final part in pattern(layout.path).where(isParam)) {
        final key = keyOf(part);
        final values = source.params.path.getAll(key);
        if (values.isNotEmpty) {
          inherited[key] = isRest(part) ? values : values.first;
        }
      }
    }
    for (final f in [
      file,
      '$file/index',
      ...engine.manifest.screens.keys.where((s) => s.startsWith('$file/')),
    ]) {
      if (!engine.manifest.screens.containsKey(f) ||
          pattern(f)
              .where(isParam)
              .any((part) => !inherited.containsKey(keyOf(part))) ||
          engine.denied(f) != null) {
        continue;
      }
      return engine.manifest.matcher.match(
        Uri.parse(buildHref(f, inherited)),
        exact: f,
      );
    }
    return null;
  }

  bool allowExit(_Entry e) {
    if (e.child != null && !e.child!.empty) {
      final inner = e.child!.chain.firstWhere((n) => !n.tabs);
      if (!inner.allowExit(inner.items.last)) return false;
    }
    if (e.blocked) {
      e.route?.onPopInvokedWithResult(false, null);
      return false;
    }
    return true;
  }

  bool trim(int keep) {
    while (items.length > keep) {
      final original = engine._retry;
      engine._retry ??= () {
        trim(keep);
        engine.emit(replace: true);
      };
      try {
        if (!allowExit(items.last)) return false;
      } finally {
        engine._retry = original;
      }
      items.removeLast().finish();
    }
    return true;
  }

  Map<String, Object?> snapshot() => tabs
      ? {
          'tab': selected,
          'branches': {
            for (final e in branches.entries) e.key: e.value.snapshot(),
          },
        }
      : {
          'items': [
            for (final e in items)
              {
                'file': e.match.file,
                'uri': e.match.uri.toString(),
                if (e.child != null) 'child': e.child!.snapshot(),
                'owners': e.restoredOwners ?? engine.owners(e.match.file),
              },
          ],
        };
}

class _Engine extends RouterDelegate<RouteInformation> with ChangeNotifier {
  _Engine(this.manifest, this.guards) {
    for (final g in guards) {
      _keys[g] = g.sessionKey;
      g.addListener(_guardChanged);
    }
  }
  final RouteManifest manifest;
  final List<Guard> guards;
  final _keys = <Guard, Object?>{};
  late final FuseRouter owner;
  late final _Node root = _Node(this, manifest.layouts['']!);
  final host = GlobalKey();
  int _serial = 0;
  bool disposed = false;
  VoidCallback? _retry;
  T _withRetry<T>(VoidCallback retry, T Function() action) {
    final previous = _retry;
    _retry = retry;
    try {
      return action();
    } finally {
      _retry = previous;
    }
  }

  List<_Node> get chain => root.chain.toList();
  _Entry get active => root.top;
  Guard? denied(String file) => guards
      .where((g) => g.covers(file) && g.access == Access.denied)
      .firstOrNull;
  Guard? pending(String file) => guards
      .where((g) => g.covers(file) && g.access == Access.pending)
      .firstOrNull;
  Map<String, String> owners(String file) => {
    for (final g in guards)
      if (g.covers(file) && g.sessionKey != null)
        g.path: g.sessionKey.toString(),
  };
  Destination _missing(Uri uri) => Destination('+not-found', uri, {});
  Destination? _fallback(_Node node) {
    final anchor = node.layout.anchor;
    return (anchor == null ? null : node.target(anchor)) ??
        node.target('index') ??
        node.names.map(node.target).nonNulls.firstOrNull;
  }

  Destination? _resolve(Uri uri, {bool cold = false}) {
    var dest = manifest.matcher.match(
      uri,
      active: cold || root.empty ? null : active.match.file,
    );
    if (dest == null && (uri.path == '/' || uri.path.isEmpty) && root.tabs) {
      root.needsInitialTab = true;
      dest = _missing(uri);
    }
    dest ??= _missing(uri);
    final visited = <String>{};
    while (dest != null) {
      final guard = denied(dest.file);
      if (guard == null) return dest;
      if (guard.redirectTo == null || !visited.add(dest.file)) {
        if (!cold) return null;
        for (final layout in manifest.parents(dest.file).reversed) {
          final fallback = _fallback(_Node(this, layout));
          if (fallback != null) return fallback;
        }
        return null;
      }
      dest = manifest.matcher.match(Uri.parse(guard.redirectTo!));
    }
    return null;
  }

  void refresh() {
    if (!disposed) notifyListeners();
  }

  // Flutter accepts a single history intent per frame. Later mutations (for
  // example a push followed immediately by setParams) update that same entry.
  bool _reporting = false;
  void emit({bool replace = false}) {
    if (disposed) return;
    final context = host.currentContext;
    if (context == null || _reporting) {
      notifyListeners();
      return;
    }
    _reporting = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _reporting = false);
    if (replace) {
      Router.neglect(context, notifyListeners);
    } else {
      Router.navigate(context, notifyListeners);
    }
  }

  bool move(String href, _Op op, {Completer<Object?>? result}) {
    final uri = root.empty ? Uri.parse(href) : active.match.uri.resolve(href);
    final match = _resolve(uri);
    if (match == null) return false;
    final before = root.empty ? null : active;
    final applied = _withRetry(
      () => move(uri.toString(), op),
      () => _insert(root, match, op, result),
    );
    if (applied || (!root.empty && before != active)) {
      emit(replace: op == _Op.replace || op == _Op.dismissTo);
    }
    return applied;
  }

  Layout? _childLayout(_Node node, String file) {
    return manifest
        .parents(file)
        .where((l) => l.path.length > node.layout.path.length)
        .firstOrNull;
  }

  bool _insert(
    _Node node,
    Destination dest,
    _Op op,
    Completer<Object?>? result,
  ) {
    final child = _childLayout(node, dest.file);
    if (node.tabs) {
      final name = node.name(dest.file);
      node.initial ??= node.names.contains('index')
          ? 'index'
          : node.names.where((n) => node.target(n) != null).firstOrNull;
      node.selected = name;
      final next = node.branches.putIfAbsent(
        name,
        () => _Node(this, child ?? Layout(node.layout.path)),
      );
      return _insert(next, dest, op, result);
    }
    if (child != null) {
      final index = node.items.lastIndexWhere(
        (i) => i.child?.layout.path == child.path,
      );
      if (index >= 0 && (index == node.items.length - 1 || op != _Op.push)) {
        if (!node.trim(index + 1)) return false;
        return _insert(node.items.last.child!, dest, op, result);
      }
    }
    if (op == _Op.external) {
      node.clear();
      final anchor = node.layout.anchor;
      final base = anchor == null ? null : node.target(anchor, parent: dest);
      if (base != null &&
          !base.same(dest) &&
          (child == null ||
              _childLayout(node, base.file)?.path != child.path)) {
        _insert(node, base, _Op.push, null);
      }
    }
    if (op == _Op.navigate || op == _Op.dismissTo) {
      final i = node.items.lastIndexWhere(
        (item) => item.child == null && item.match.same(dest),
      );
      if (i >= 0) {
        if (!node.trim(i + 1)) return false;
        node.items.last.match = dest;
        return true;
      }
    }
    if ((op == _Op.replace || op == _Op.dismissTo) && node.items.isNotEmpty) {
      if (!node.trim(node.items.length - 1)) return false;
    }
    final nested = child == null ? null : _Node(this, child);
    node.items.add(
      _Entry(
        ++_serial,
        dest,
        child: nested,
        result: nested == null ? result : null,
      ),
    );
    if (nested != null) return _insert(nested, dest, op, result);
    return true;
  }

  void setParams(Map<String, Object?> changes) {
    final old = active.match;
    final uri = Uri.parse(old.update(changes));
    final next = manifest.matcher.match(uri, exact: old.file);
    if (next == null) throw ArgumentError.value(changes);
    if (old.same(next)) {
      active.match = next;
    } else if (!_withRetry(
      () => setParams(changes),
      () => _insert(root, next, _Op.replace, null),
    )) {
      return;
    }
    emit(replace: true);
  }

  void dismiss(int count) {
    if (count < 0) throw ArgumentError.value(count);
    final node = chain.last;
    final before = node.items.length;
    node.trim((before - count).clamp(1, before));
    if (before != node.items.length) emit(replace: true);
  }

  void select(_Node node, String name, String? href) {
    if (node.selected == name) {
      dismissAllIn(node);
      return;
    }
    final existing = node.branches[name];
    if (existing != null && !existing.empty) {
      node.selected = name;
      emit();
      return;
    }
    final dest = href == null
        ? node.target(name)
        : manifest.matcher.match(Uri.parse(href), active: node.fileFor(name));
    if (dest == null || denied(dest.file) != null) return;
    _insert(node, dest, _Op.navigate, null);
    emit();
  }

  void dismissAllIn(_Node node) {
    final stack = node.chain.last;
    if (stack.items.length > 1) {
      stack.trim(1);
      emit(replace: true);
    }
  }

  Future<bool> back(Object? result) async {
    for (final node in chain) {
      if (node.observer.popup && node.key.currentState != null) {
        return node.key.currentState!.maybePop<Object?>(result);
      }
    }
    for (final node in chain.reversed) {
      if (node.tabs) {
        if (node.selected != node.initial && node.initial != null) {
          select(node, node.initial!, node.initialHref);
          return true;
        }
        continue;
      }
      final nav = node.key.currentState;
      if (nav != null && node.items.last.blocked) {
        _withRetry(() => back(result), () => node.allowExit(node.items.last));
        return true;
      }
      if (nav != null && await nav.maybePop<Object?>(result)) return true;
      if (nav == null && node.items.length > 1) {
        if (node.allowExit(node.items.last)) {
          node.items.removeLast().finish(result);
          emit(replace: true);
        }
        return true;
      }
    }
    return false;
  }

  @override
  Future<bool> popRoute() => back(null);

  void _guardChanged() {
    final changed = guards.where((g) => g.sessionKey != _keys[g]).toList();
    final replaced = changed.where((g) => _keys[g] != null).toSet();
    for (final g in changed) {
      _keys[g] = g.sessionKey;
    }
    if (root.empty) return;
    final previous = active;
    final file = previous.match.file;
    final redirect = denied(file)?.redirectTo;
    void prune(_Node n) {
      for (final b in n.branches.values) {
        prune(b);
      }
      n.branches.removeWhere((_, b) => b.empty);
      if (n.tabs && n.branch == null) n.selected = null;
      for (final e in n.items.toList()) {
        if (e.child != null) prune(e.child!);
        final restoring = e.restoredOwners;
        final unresolved = pending(e.match.file) != null;
        final removed =
            e.child?.empty ??
            (denied(e.match.file) != null ||
                (restoring != null
                    ? !unresolved && !mapEquals(restoring, owners(e.match.file))
                    : changed.any(
                        (g) =>
                            (e.authorized || replaced.contains(g)) &&
                            g.covers(e.match.file),
                      )));
        if (!unresolved) e.restoredOwners = null;
        if (removed) {
          n.items.remove(e);
          e.finish();
        }
      }
      if (n.empty &&
          n.layout.path.isNotEmpty &&
          denied(n.layout.path) == null) {
        final fallback = _fallback(n);
        if (fallback != null) _insert(n, fallback, _Op.push, null);
      }
    }

    prune(root);
    if (redirect != null) {
      final dest = _resolve(Uri.parse(redirect));
      if (dest != null) _insert(root, dest, _Op.navigate, null);
    }
    if (root.empty) {
      _insert(
        root,
        _fallback(root) ?? _missing(Uri.parse('/')),
        _Op.external,
        null,
      );
    }
    if (active == previous) {
      refresh();
    } else {
      emit(replace: true);
    }
  }

  @override
  RouteInformation? get currentConfiguration => root.empty
      ? null
      : RouteInformation(
          uri: active.match.uri,
          state: {'fuse': root.snapshot()},
        );

  void _restore(_Node n, Map<Object?, Object?> data) {
    if (n.tabs) {
      final branches = data['branches'];
      if (branches is! Map<Object?, Object?>) return;
      for (final name in n.names) {
        final stored = branches[name];
        if (stored is! Map<Object?, Object?>) continue;
        final path = n.fileFor(name);
        final b = _Node(this, manifest.layouts[path] ?? Layout(n.layout.path));
        _restore(b, stored);
        if (!b.empty) n.branches[name] = b;
      }
      n.selected = n.branches.containsKey(data['tab'])
          ? data['tab'] as String
          : n.branches.keys.firstOrNull;
      n.initial = n.names.contains('index')
          ? 'index'
          : n.names.where((s) => n.target(s) != null).firstOrNull;
      return;
    }
    final items = data['items'];
    if (items is! List<Object?>) return;
    for (final item in items.whereType<Map<Object?, Object?>>()) {
      final file = item['file'];
      final uri = Uri.tryParse(item['uri'].toString());
      if (file is! String ||
          uri == null ||
          (n.layout.path.isNotEmpty && !file.startsWith('${n.layout.path}/'))) {
        continue;
      }
      final dest = manifest.matcher.match(uri, exact: file);
      if (dest == null) continue;
      final layout = _childLayout(n, file);
      _Node? child;
      if (layout != null) {
        final nested = item['child'];
        if (nested is! Map<Object?, Object?>) continue;
        child = _Node(this, layout);
        _restore(child, nested);
        if (child.empty) continue;
      }
      final entry = _Entry(++_serial, dest, child: child);
      if (child == null) {
        final saved = item['owners'];
        if (denied(file) != null ||
            saved is! Map<Object?, Object?> ||
            saved.keys.any((k) => k is! String) ||
            saved.values.any((v) => v is! String)) {
          continue;
        }
        if (pending(file) != null) {
          entry.restoredOwners = Map<String, String>.from(saved);
        } else if (!mapEquals<Object?, Object?>(saved, owners(file))) {
          continue;
        }
      }
      n.items.add(entry);
    }
  }

  @override
  Future<void> setNewRoutePath(RouteInformation configuration) {
    final state = configuration.state;
    if (state is Map<Object?, Object?> &&
        state['fuse'] is Map<Object?, Object?>) {
      root.clear();
      _restore(root, state['fuse']! as Map<Object?, Object?>);
      if (!root.empty) return SynchronousFuture(null);
      // A stale history entry must not silently reopen another account's URL.
      final target = manifest.matcher.match(configuration.uri);
      if (target != null && guards.any((g) => g.covers(target.file))) {
        final redirect = denied(target.file)?.redirectTo;
        final safe = redirect == null
            ? null
            : _resolve(Uri.parse(redirect), cold: true);
        _insert(
          root,
          safe ?? _fallback(root) ?? _missing(Uri.parse('/')),
          _Op.external,
          null,
        );
        return SynchronousFuture(null);
      }
    }
    final dest =
        _resolve(configuration.uri, cold: true) ?? _missing(Uri.parse('/'));
    _insert(root, dest, _Op.external, null);
    return SynchronousFuture(null);
  }

  @override
  Future<void> setRestoredRoutePath(RouteInformation configuration) {
    final startup = owner.routeInformationProvider!.value;
    setNewRoutePath(configuration);
    if (startup.uri.path != '/' && startup.uri != configuration.uri) {
      return setNewRoutePath(startup);
    }
    return SynchronousFuture(null);
  }

  @override
  Widget build(BuildContext context) => _Scope(
    key: host,
    engine: this,
    node: root,
    child: _BackNotifications(
      engine: this,
      child: Overlay.wrap(child: _LayoutHost(root)),
    ),
  );
  @override
  void dispose() {
    disposed = true;
    for (final g in guards) {
      g.removeListener(_guardChanged);
    }
    root.clear();
    super.dispose();
  }
}
