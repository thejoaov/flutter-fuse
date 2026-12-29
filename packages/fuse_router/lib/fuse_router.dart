/// File-based navigation and Flutter layout widgets.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart'
    show EagerGestureRecognizer, OneSequenceGestureRecognizer;
import 'package:flutter/widgets.dart' hide Stack, Route;
import 'package:flutter/widgets.dart' as widgets;
import 'package:material_ui/material_ui.dart' as m;
import 'package:cupertino_ui/cupertino_ui.dart' as c;

import 'src/url.dart';
export 'src/url.dart';

part 'src/engine.dart';
part 'src/navigation.dart';
part 'src/layouts.dart';
part 'src/focus.dart';
part 'src/native.dart';
part 'src/native_route.dart';

class Route {
  const Route();
}

class Query {
  const Query();
}

enum Access { allowed, denied, pending }

/// Keep the same key across token refreshes. Change it for a different owner.
class Guard extends ChangeNotifier {
  Guard(
    this.path, {
    this._access = Access.pending,
    Object? sessionKey,
    this.redirectTo,
    this.loading,
  }) : _key = sessionKey;
  final String path;
  final String? redirectTo;
  final WidgetBuilder? loading;
  Access _access;
  Object? _key;
  Object? get sessionKey => _key;
  Access get access => _access;
  void update(Access value, {Object? sessionKey = _unset}) {
    final next = identical(sessionKey, _unset) ? _key : sessionKey;
    if (next == _key && value == _access) return;
    _key = next;
    _access = value;
    notifyListeners();
  }

  bool covers(String file) =>
      path.isEmpty || file == path || file.startsWith('$path/');
}

const _unset = Object();

typedef ScreenBuilder = Widget Function(BuildContext context, Params params);

class Screen {
  const Screen(this.file, this.builder);
  final String file;
  final ScreenBuilder builder;
}

enum LayoutKind { stack, tabs, drawer, slot }

class Layout {
  const Layout(
    this.path, {
    this.builder,
    this.kind = LayoutKind.stack,
    this.anchor,
  });
  final String path;
  final LayoutKind kind;
  final WidgetBuilder? builder;
  final String? anchor;
}

class RouteManifest {
  RouteManifest({
    required List<Screen> screens,
    List<Layout> layouts = const [],
    this.notFound,
  }) : screens = {for (final s in screens) s.file: s},
       layouts = {'': const Layout(''), for (final l in layouts) l.path: l},
       matcher = Matcher(screens.map((s) => s.file)) {
    for (final file in this.screens.keys) {
      final parts = file.split('/');
      for (int i = 0; i < parts.length - 1; i++) {
        if (isGroup(parts[i])) {
          final path = parts.take(i + 1).join('/');
          this.layouts.putIfAbsent(path, () => Layout(path));
        }
      }
    }
  }
  final Map<String, Screen> screens;
  final Map<String, Layout> layouts;
  final Matcher matcher;
  final ScreenBuilder? notFound;
  List<Layout> parents(String file) =>
      layouts.values
          .where((l) => l.path.isEmpty || file.startsWith('${l.path}/'))
          .toList()
        ..sort((a, b) => a.path.length.compareTo(b.path.length));
}

FuseRouter? _primary;
FuseRouter get router =>
    _primary ??
    (throw StateError(
      'Mount the generated fuseRouter or register it with setPrimaryRouter first.',
    ));
FuseRouter setPrimaryRouter(FuseRouter value) => _primary = value;

class FuseRouter extends RouterConfig<RouteInformation> {
  factory FuseRouter(
    RouteManifest manifest, {
    String? initialLocation,
    List<Guard> guards = const [],
    RouteInformationProvider? provider,
  }) {
    WidgetsFlutterBinding.ensureInitialized();
    final engine = _Engine(manifest, guards);
    final info =
        provider ??
        PlatformRouteInformationProvider(
          initialRouteInformation: RouteInformation(
            uri: Uri.parse(
              initialLocation ??
                  WidgetsBinding.instance.platformDispatcher.defaultRouteName,
            ),
          ),
        );
    return FuseRouter._(engine, info, provider == null);
  }
  FuseRouter._(
    this._engine,
    RouteInformationProvider provider,
    this._ownsProvider,
  ) : super(
        routerDelegate: _engine,
        routeInformationParser: const _Parser(),
        routeInformationProvider: provider,
        backButtonDispatcher: RootBackButtonDispatcher(),
      ) {
    _engine.owner = this;
  }
  final _Engine _engine;
  final bool _ownsProvider;
  NativeRouteErrorBuilder? nativeRouteErrorBuilder;
  Uri get uri => _engine.active.match.uri;

  /// Checks platform availability independently of route guards.
  bool canOpen(String href) {
    final uri = Uri.tryParse(href);
    if (uri == null) return false;
    return _engine.manifest.matcher.match(
          _engine.root.empty ? uri : this.uri.resolveUri(uri),
        ) !=
        null;
  }

  bool canGoBack() => _engine.chain.any((n) => n.canGoBack);
  bool canDismiss() => _engine.chain.last.items.length > 1;
  Future<T?> push<T>(String href) {
    final result = Completer<Object?>();
    if (!_engine.move(href, _Op.push, result: result)) result.complete();
    return result.future.then((value) => value as T?);
  }

  void replace(String href) => _engine.move(href, _Op.replace);
  void navigate(String href) => _engine.move(href, _Op.navigate);
  void dismissTo(String href) => _engine.move(href, _Op.dismissTo);
  void setParams(Map<String, Object?> changes) => _engine.setParams(changes);
  Future<bool> back({Object? result}) => _engine.back(result);
  void dismiss([int count = 1]) => _engine.dismiss(count);
  void dismissAll() => _engine.dismiss(_engine.chain.last.items.length);
  void dispose() {
    if (identical(this, _primary)) _primary = null;
    _engine.dispose();
    if (_ownsProvider) {
      (routeInformationProvider! as PlatformRouteInformationProvider).dispose();
    }
  }
}

class _Parser extends RouteInformationParser<RouteInformation> {
  const _Parser();
  @override
  Future<RouteInformation> parseRouteInformation(
    RouteInformation routeInformation,
  ) => SynchronousFuture(routeInformation);
  @override
  RouteInformation restoreRouteInformation(RouteInformation configuration) =>
      configuration;
}
