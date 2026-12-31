part of '../fuse_plugin_sdk.dart';

/// Identifies a provider by platform, name and data type.
final class ModKey<T extends Object> {
  const ModKey(this.platform, this.name);

  final FusePlatform platform;
  final String name;

  @override
  String toString() => '${platform.name}.$name';
}

/// The continuation for the previously registered mod.
typedef NextMod<T> = Future<T> Function(T value);

/// A transform that can wrap the actions registered before it.
typedef ModMiddleware<T> =
    FutureOr<T> Function(T value, ModContext context, NextMod<T> next);

/// A project-defined provider for a named mod.
final class ModProvider<T extends Object> {
  const ModProvider({required this.read, required this.write, this.introspect});

  final FutureOr<T> Function(ModContext context) read;
  final FutureOr<void> Function(T value, ModContext context) write;

  /// Enables inspection and converts the result to JSON-compatible data.
  /// [read] and the registered actions must be free of filesystem writes.
  final Object? Function(T value)? introspect;
}

/// Named providers available on standard Flutter projects.
abstract final class NativeMods {
  static const androidManifest = ModKey<XmlDocument>(
    FusePlatform.android,
    'manifest',
  );
  static const appBuildGradle = ModKey<String>(
    FusePlatform.android,
    'appBuildGradle',
  );
  static const projectBuildGradle = ModKey<String>(
    FusePlatform.android,
    'projectBuildGradle',
  );
  static const settingsGradle = ModKey<String>(
    FusePlatform.android,
    'settingsGradle',
  );
  static const gradleProperties = ModKey<Map<String, String>>(
    FusePlatform.android,
    'gradleProperties',
  );
  static const strings = ModKey<XmlDocument>(FusePlatform.android, 'strings');
  static const colors = ModKey<XmlDocument>(FusePlatform.android, 'colors');
  static const colorsNight = ModKey<XmlDocument>(
    FusePlatform.android,
    'colorsNight',
  );
  static const styles = ModKey<XmlDocument>(FusePlatform.android, 'styles');
  static const mainActivity = ModKey<String>(
    FusePlatform.android,
    'mainActivity',
  );
  static const mainApplication = ModKey<String>(
    FusePlatform.android,
    'mainApplication',
  );
  static const infoPlist = ModKey<Map<String, Object?>>(
    FusePlatform.ios,
    'infoPlist',
  );
  static const entitlements = ModKey<Map<String, Object?>>(
    FusePlatform.ios,
    'entitlements',
  );
  static const xcodeProject = ModKey<Pbxproj>(FusePlatform.ios, 'xcodeproj');
  static const appDelegate = ModKey<String>(FusePlatform.ios, 'appDelegate');
  static const podfile = ModKey<String>(FusePlatform.ios, 'podfile');
  static const podfileProperties = ModKey<Map<String, Object?>>(
    FusePlatform.ios,
    'podfileProperties',
  );

  static const all = <ModKey<Object>>[
    androidManifest,
    appBuildGradle,
    projectBuildGradle,
    settingsGradle,
    gradleProperties,
    strings,
    colors,
    colorsNight,
    styles,
    mainActivity,
    mainApplication,
    infoPlist,
    entitlements,
    xcodeProject,
    appDelegate,
    podfile,
    podfileProperties,
  ];
}

final class _ModChain<T extends Object> {
  final actions = <ModAction<T>>[];
  final middleware = Map<ModAction<T>, ModMiddleware<T>>.identity();
}

/// Collects mods during configuration evaluation.
final class ModRegistry {
  ModRegistry({this.profile, this.generatedPlatforms = const {}});

  /// Profile selected for this registration, if the project declares profiles.
  final String? profile;

  /// Platforms that must keep shared sources independent of the variant.
  final Set<FusePlatform> generatedPlatforms;

  final _keys = <String, ModKey<Object>>{
    for (final key in NativeMods.all) key.toString(): key,
  };
  final _chains = <ModKey<Object>, _ModChain<Object>>{};
  final _providers =
      <
        ModKey<Object>,
        ({
          bool canInspect,
          Future<void> Function(ModContext, Map<String, Object?>) evaluate,
        })
      >{};
  final _registrations = <(String, String)>[];
  String _owner = 'app config';

  /// Declares all additional app-relative inputs read by this plugin.
  /// Opt in to portable caching only when outputs contain no private data.
  void fingerprint({
    Iterable<String> inputs = const [],
    Iterable<String> environment = const [],
    Iterable<String> androidInputs = const [],
    Iterable<String> iosInputs = const [],
    bool cacheSafe = false,
  }) {
    fingerprintEnvironment.addAll(environment);
    final declared = fingerprintInputs.putIfAbsent(
      _owner,
      () => {for (final os in FusePlatform.values) os: <String>{}},
    );
    declared[FusePlatform.android]!.addAll([...inputs, ...androidInputs]);
    declared[FusePlatform.ios]!.addAll([...inputs, ...iosInputs]);
    if (!cacheSafe) _privatePlugins.add(_owner);
    if (_privatePlugins.contains(_owner)) {
      portablePlugins.remove(_owner);
    } else {
      portablePlugins.add(_owner);
    }
  }

  final fingerprintEnvironment = <String>{};
  final _privatePlugins = <String>{};
  final fingerprintInputs = <String, Map<FusePlatform, Set<String>>>{};
  final portablePlugins = <String>{};

  /// Plugin names already applied through [createRunOncePlugin].
  final runOnce = <String, String?>{};

  /// Registration provenance in configuration order.
  List<Map<String, String>> get registrations => [
    for (final (name, source) in _registrations)
      {'mod': name, 'plugin': source},
  ];

  /// Runs the synchronous registration of one config plugin.
  T registerFrom<T>(String plugin, T Function() register) {
    final previous = _owner;
    _owner = plugin;
    try {
      return register();
    } finally {
      _owner = previous;
    }
  }

  _ModChain<T> _chain<T extends Object>(ModKey<T> key) {
    final canonical = _keys.putIfAbsent(key.toString(), () => key);
    if (!identical(canonical, key)) {
      throw StateError(
        'Mod $key already has a registered key. Reuse that key.',
      );
    }
    return _chains.putIfAbsent(key, _ModChain<T>.new) as _ModChain<T>;
  }

  /// Registers a transform. The most recently registered transform runs first.
  void withMod<T extends Object>(ModKey<T> key, ModAction<T> action) {
    _chain(key).actions.add(action);
    _registrations.add((key.toString(), _owner));
  }

  /// Registers a mod around the previously registered handlers.
  void withBaseMod<T extends Object>(
    ModKey<T> key,
    ModMiddleware<T> action, {
    bool skipEmptyMod = false,
  }) {
    if (skipEmptyMod &&
        !(_chains[key]?.actions.isNotEmpty ?? false) &&
        !_providers.containsKey(key)) {
      return;
    }
    final chain = _chain(key);
    T placeholder(T value, ModContext _) => value;
    chain.actions.add(placeholder);
    chain.middleware[placeholder] = action;
    _registrations.add((key.toString(), _owner));
  }

  /// Registers a reader and writer for a custom mod.
  /// Subsequent plugins may add actions for the same key.
  void withProvider<T extends Object>(ModKey<T> key, ModProvider<T> provider) {
    if (NativeMods.all.any((native) => native.toString() == key.toString()) ||
        _providers.containsKey(key)) {
      throw StateError('Provider already exists for $key.');
    }
    _chain(key);
    _providers[key] = (
      canInspect: provider.introspect != null,
      evaluate:
          (context, results) =>
              _evaluateProvider(key, provider, context, results),
    );
    _registrations.add((key.toString(), _owner));
  }

  /// Whether the provider has any registered handlers.
  bool hasMod<T extends Object>(ModKey<T> key) =>
      _chain(key).actions.isNotEmpty;

  /// Evaluates a named mod against a value supplied by its provider.
  Future<T> apply<T extends Object>(
    ModKey<T> key,
    T value,
    ModContext context,
  ) {
    final chain = _chain(key);
    final actions = chain.actions.toList();
    Future<T> invoke(int index, T current) async {
      if (index < 0) return current;
      final action = actions[index];
      final wrapper = chain.middleware[action];
      if (wrapper != null) {
        return wrapper(
          current,
          context,
          (updated) => invoke(index - 1, updated),
        );
      }
      return invoke(index - 1, await action(current, context));
    }

    return invoke(actions.length - 1, value);
  }

  /// Validates that every custom action has a provider.
  void validateProviders({void Function(String)? warn}) {
    for (final key in _chains.keys) {
      if (!NativeMods.all.contains(key) && !_providers.containsKey(key)) {
        final message = 'Missing provider for $key.';
        if (warn == null) throw StateError(message);
        warn(message);
      }
    }
  }

  /// Evaluates custom providers in registration order for a platform.
  Future<void> applyProviders(
    ModContext context,
    Map<String, Object?> results,
  ) async {
    for (final entry in _providers.entries) {
      final key = entry.key;
      final provider = entry.value;
      if (key.platform != context.platform ||
          context.introspect && !provider.canInspect) {
        continue;
      }
      await provider.evaluate(context, results);
    }
  }

  Future<void> _evaluateProvider<T extends Object>(
    ModKey<T> key,
    ModProvider<T> provider,
    ModContext context,
    Map<String, Object?> results,
  ) async {
    final value = await apply(key, await provider.read(context), context);
    if (!context.introspect) await provider.write(value, context);
    results[key.name] = provider.introspect?.call(value) ?? value;
  }

  /// Android manifest handlers.
  List<ModAction<XmlDocument>> get androidManifest =>
      _chain(NativeMods.androidManifest).actions;

  /// iOS property list handlers.
  List<ModAction<Map<String, Object?>>> get infoPlist =>
      _chain(NativeMods.infoPlist).actions;

  /// iOS entitlement handlers.
  List<ModAction<Map<String, Object?>>> get entitlements =>
      _chain(NativeMods.entitlements).actions;

  /// Text handlers grouped by platform and relative native file.
  final text = <FusePlatform, Map<String, List<ModAction<String>>>>{};

  /// First-phase handlers for arbitrary file changes.
  final dangerous = <FusePlatform, List<NativeAction>>{};

  /// Last-phase handlers for arbitrary file changes.
  final finalized = <FusePlatform, List<NativeAction>>{};

  void withAndroidManifest(ModAction<XmlDocument> action) =>
      withMod(NativeMods.androidManifest, action);
  void withInfoPlist(ModAction<Map<String, Object?>> action) =>
      withMod(NativeMods.infoPlist, action);
  void withEntitlements(ModAction<Map<String, Object?>> action) =>
      withMod(NativeMods.entitlements, action);
  void withXcodeProject(ModAction<Pbxproj> action) =>
      withMod(NativeMods.xcodeProject, action);
  void withAppDelegate(ModAction<String> action) =>
      withMod(NativeMods.appDelegate, action);
  void withPodfile(ModAction<String> action) =>
      withMod(NativeMods.podfile, action);
  void withAppBuildGradle(ModAction<String> action) =>
      withMod(NativeMods.appBuildGradle, action);
  void withGradleProperties(ModAction<Map<String, String>> action) =>
      withMod(NativeMods.gradleProperties, action);

  /// Registers a text transform for a path relative to a native directory.
  void withTextFile(
    FusePlatform platform,
    String relativePath,
    ModAction<String> action,
  ) {
    (text[platform] ??= {}).putIfAbsent(relativePath, () => []).add(action);
    _registrations.add(('${platform.name}.text:$relativePath', _owner));
  }

  /// Registers a mod that runs before structured mods.
  void withDangerousMod(FusePlatform platform, NativeAction action) {
    (dangerous[platform] ??= []).add(action);
    _registrations.add(('${platform.name}.dangerous', _owner));
  }

  /// Registers a mod that runs after structured mods.
  void withFinalizedMod(FusePlatform platform, NativeAction action) {
    (finalized[platform] ??= []).add(action);
    _registrations.add(('${platform.name}.finalized', _owner));
  }
}
