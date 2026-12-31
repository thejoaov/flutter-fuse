import 'dart:convert';
import 'dart:io';

import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';
import 'package:path/path.dart' as p;
import 'package:toml/toml.dart';
import 'package:yaml/yaml.dart';

part 'build_properties_io.dart';

const configFiles = ['fuse.yaml', 'fuse.yml', 'fuse.toml', 'fuse.json'];

/// Validates the exact directory passed to the CLI.
Directory appRoot(Directory directory) {
  final root = directory.absolute;
  if (!File(p.join(root.path, 'pubspec.yaml')).existsSync()) {
    throw FormatException(
      'No pubspec.yaml found in ${root.path}. Run Fuse in your Flutter app or pass its directory.',
    );
  }
  return root;
}

Map<String, Object?> readPubspec(Directory root) => objectMap(
  loadYaml(File(p.join(root.path, 'pubspec.yaml')).readAsStringSync()),
  'pubspec.yaml',
);

File? staticConfigFile(Directory root) {
  for (final name in configFiles) {
    final file = File(p.join(root.path, name));
    if (file.existsSync()) return file;
  }
  return null;
}

Map<String, Object?> staticMap(Directory root) =>
    _readConfigMap(staticConfigFile(root));

Map<String, Object?> _readConfigMap(File? file) {
  final source = file?.readAsStringSync();
  final Object? raw = switch (p.extension(file?.path ?? '')) {
    '.json' => jsonDecode(source!),
    '.toml' => TomlDocument.parse(source!).toMap(),
    '.yaml' || '.yml' => _parseYaml(source!, file!.uri),
    _ => null,
  };
  return objectMap(raw, file?.path ?? 'configuration');
}

/// The `tests` key of the config file, which only `fuse test` uses.
Map<String, Object?>? readTestConfig(Directory root) {
  final tests = _readConfigMap(staticConfigFile(root))['tests'];
  return tests == null ? null : objectMap(tests, 'tests');
}

FuseConfig readStaticConfig(
  Directory root, {
  void Function(String)? warn,
  Map<String, Object?>? values,
}) {
  final file = staticConfigFile(root);
  final pubspec = readPubspec(root);
  final appName = stringValue(pubspec['name'], 'pubspec name');
  final map = values ?? _readConfigMap(file);
  final android = objectMap(map['android'], 'android');
  final ios = objectMap(map['ios'], 'ios');
  final iosIcon = ios['icon'];
  final iosPrivateConfig = objectMap(ios['config'], 'ios.config');
  final plugins = listValue(map['plugins'], 'plugins');
  if (warn != null && file != null) {
    void checkKeys(
      Map<String, Object?> values,
      Set<String> known,
      String prefix,
    ) {
      for (final key in values.keys.where((key) => !known.contains(key))) {
        warn('${file.path}: Unknown configuration key "$prefix$key".');
      }
    }

    checkKeys(map, {
      'name',
      'version',
      'scheme',
      'orientation',
      'android',
      'ios',
      'platforms',
      'plugins',
      'extra',
      'icon',
      'splash',
      'locales',
      'primaryColor',
      'autolinking',
      'buildProperties',
      'androidStatusBar',
      'androidNavigationBar',
      'tests',
      'profiles',
    }, '');
    checkKeys(android, {
      'strategy',
      'flavorDimensions',
      'flavors',
      'flavor',
      'scheme',
      'package',
      'iconResources',
      'iconResource',
      'roundIconResource',
      'versionCode',
      'permissions',
      'blockedPermissions',
      'intentFilters',
      'allowBackup',
      'predictiveBackGestureEnabled',
      'softwareKeyboardLayoutMode',
      'googleServicesFile',
      'icon',
      'adaptiveIcon',
      'splash',
    }, 'android.');
    checkKeys(ios, {
      'strategy',
      'buildScheme',
      'scheme',
      'bundleIdentifier',
      'appleTeamId',
      'buildNumber',
      'infoPlist',
      'iconSet',
      'entitlements',
      'associatedDomains',
      'privacyManifests',
      'googleServicesFile',
      'supportsTablet',
      'isTabletOnly',
      'version',
      'config',
      'userInterfaceStyle',
      'requireFullScreen',
      'usesNonExemptEncryption',
      'deploymentTarget',
      'icon',
      'splash',
      'target',
    }, 'ios.');
    for (final (index, plugin) in plugins.indexed) {
      if (plugin is Map<String, Object?>) {
        checkKeys(plugin, {'name', 'path', 'options'}, 'plugins[$index].');
      }
    }
  }
  for (final key in ['androidStatusBar', 'androidNavigationBar']) {
    if (map.containsKey(key)) {
      warn?.call(
        '$key is deprecated. Configure system overlays in Flutter or in a native styles mod.',
      );
    }
  }
  final versionCode = android['versionCode'];
  if (versionCode != null && (versionCode is! int || versionCode < 1)) {
    throw const FormatException(
      'android.versionCode must be a positive integer.',
    );
  }
  final platforms = listValue(map['platforms'], 'platforms');
  return FuseConfig(
    icon: stringValue(map['icon'], 'icon'),
    primaryColor: stringValue(map['primaryColor'], 'primaryColor'),
    buildProperties: _readBuildProperties(map['buildProperties']),
    autolinkingExclude: stringList(
      objectMap(map['autolinking'], 'autolinking')['exclude'],
      'autolinking.exclude',
    ),
    splash: readSplash(map['splash'], 'splash'),
    locales: objectMap(map['locales'], 'locales'),
    name: stringValue(map['name'], 'name') ?? appName,
    version: stringValue(map['version'], 'version'),
    schemes: schemeValues(map['scheme'], 'scheme'),
    orientation: switch (map['orientation']) {
      null => null,
      'default' => FuseOrientation.system,
      'portrait' => FuseOrientation.portrait,
      'landscape' => FuseOrientation.landscape,
      _ =>
        throw const FormatException(
          'orientation must be default, portrait or landscape.',
        ),
    },
    android: AndroidConfig(
      blockedPermissions: stringList(
        android['blockedPermissions'],
        'android.blockedPermissions',
      ),
      intentFilters: readIntentFilters(
        android['intentFilters'],
        'android.intentFilters',
      ),
      allowBackup: boolValue(android['allowBackup'], 'android.allowBackup'),
      predictiveBackGestureEnabled: boolValue(
        android['predictiveBackGestureEnabled'],
        'android.predictiveBackGestureEnabled',
      ),
      softwareKeyboardLayoutMode: stringValue(
        android['softwareKeyboardLayoutMode'],
        'android.softwareKeyboardLayoutMode',
      ),
      googleServicesFile: stringValue(
        android['googleServicesFile'],
        'android.googleServicesFile',
      ),
      icon: stringValue(android['icon'], 'android.icon'),
      adaptiveIcon: stringMap(android['adaptiveIcon'], 'android.adaptiveIcon'),
      splash: readSplash(android['splash'], 'android.splash'),
      schemes: schemeValues(android['scheme'], 'android.scheme'),
      package: stringValue(android['package'], 'android.package'),
      iconResources: stringValue(
        android['iconResources'],
        'android.iconResources',
      ),
      iconResource: stringValue(
        android['iconResource'],
        'android.iconResource',
      ),
      roundIconResource: stringValue(
        android['roundIconResource'],
        'android.roundIconResource',
      ),
      versionCode: versionCode as int?,
      permissions:
          listValue(android['permissions'], 'android.permissions')
              .map(
                (value) =>
                    stringValue(value, 'android.permissions item') ??
                    (throw const FormatException('Null Android permission.')),
              )
              .toList(),
    ),
    ios: IosConfig(
      entitlements: objectMap(ios['entitlements'], 'ios.entitlements'),
      associatedDomains: stringList(
        ios['associatedDomains'],
        'ios.associatedDomains',
      ),
      privacyManifests: objectMap(
        ios['privacyManifests'],
        'ios.privacyManifests',
      ),
      googleServicesFile: stringValue(
        ios['googleServicesFile'],
        'ios.googleServicesFile',
      ),
      supportsTablet: boolValue(ios['supportsTablet'], 'ios.supportsTablet'),
      requireFullScreen: boolValue(
        ios['requireFullScreen'],
        'ios.requireFullScreen',
      ),
      usesNonExemptEncryption: boolValue(
        ios['usesNonExemptEncryption'] ??
            iosPrivateConfig['usesNonExemptEncryption'],
        'ios.usesNonExemptEncryption',
      ),
      deploymentTarget: stringValue(
        ios['deploymentTarget'],
        'ios.deploymentTarget',
      ),
      icon: iosIcon is Map ? null : stringValue(iosIcon, 'ios.icon'),
      iconAppearances:
          iosIcon is Map ? stringMap(iosIcon, 'ios.icon') : const {},
      isTabletOnly: boolValue(ios['isTabletOnly'], 'ios.isTabletOnly'),
      version: stringValue(ios['version'], 'ios.version'),
      userInterfaceStyle: stringValue(
        ios['userInterfaceStyle'],
        'ios.userInterfaceStyle',
      ),
      splash: readSplash(ios['splash'], 'ios.splash'),
      target: stringValue(ios['target'], 'ios.target'),
      schemes: schemeValues(ios['scheme'], 'ios.scheme'),
      bundleIdentifier: stringValue(
        ios['bundleIdentifier'],
        'ios.bundleIdentifier',
      ),
      appleTeamId: stringValue(ios['appleTeamId'], 'ios.appleTeamId'),
      buildNumber: stringValue(ios['buildNumber'], 'ios.buildNumber'),
      infoPlist: objectMap(ios['infoPlist'], 'ios.infoPlist'),
      iconSet: stringValue(ios['iconSet'], 'ios.iconSet'),
    ),
    platforms:
        platforms.isEmpty
            ? FusePlatform.values
            : platforms
                .map((value) {
                  for (final platform in FusePlatform.values) {
                    if (platform.name == value) return platform;
                  }
                  throw FormatException('Unknown platform: $value.');
                })
                .toSet()
                .toList(),
    plugins: plugins.map(readPlugin).toList(),
    extra: objectMap(map['extra'], 'extra'),
  );
}

Object? _parseYaml(String source, Uri sourceUri) {
  try {
    return loadYaml(source, sourceUrl: sourceUri);
  } on YamlException catch (error) {
    throw FormatException(
      error.span?.message(error.message) ??
          '${sourceUri.toFilePath()}: ${error.message}',
    );
  }
}

PluginRegistration readPlugin(Object? value) {
  if (value is String) return PluginRegistration(value);
  if (value is List<Object?> && value.length == 2 && value.first is String) {
    return PluginRegistration(
      value.first as String,
      options: objectMap(value.last, 'plugin options'),
    );
  }
  if (value is Map<Object?, Object?>) {
    final map = objectMap(value, 'plugin');
    final reference = stringValue(
      map['path'] ?? map['name'],
      'plugin reference',
    );
    if (reference != null) {
      return PluginRegistration(
        reference,
        options: objectMap(map['options'], 'plugin options'),
      );
    }
  }
  throw FormatException(
    'Expected a plugin name or [name, options], received $value.',
  );
}

Map<String, Object?> objectMap(Object? value, String label) {
  if (value == null) return {};
  if (value is! Map<Object?, Object?> ||
      value.keys.any((key) => key is! String)) {
    throw FormatException('$label must be an object with string keys.');
  }
  return value.map((key, child) => MapEntry(key as String, normalize(child)));
}

Object? normalize(Object? value) => switch (value) {
  Map<Object?, Object?>() => objectMap(value, 'nested configuration'),
  List<Object?>() => value.map(normalize).toList(),
  null || String() || num() || bool() => value,
  _ =>
    throw FormatException(
      'Unsupported configuration value: $value. Use a string instead.',
    ),
};

List<Object?> listValue(Object? value, String label) {
  if (value == null) return const [];
  if (value is List<Object?>) return value;
  throw FormatException('$label must be a list.');
}

List<String> schemeValues(Object? value, String label) {
  final values = value is String ? <Object?>[value] : listValue(value, label);
  return values.map((value) {
    if (value is! String ||
        !RegExp(r'^[A-Za-z][A-Za-z0-9+.-]*$').hasMatch(value)) {
      throw FormatException('$label must contain valid URL schemes.');
    }
    return value;
  }).toList();
}

String? stringValue(Object? value, String label) {
  if (value == null) return null;
  if (value is String && value.trim().isNotEmpty) return value;
  throw FormatException('$label must be a nonempty string.');
}

List<String> stringList(Object? value, String label) =>
    listValue(value, label)
        .map(
          (child) =>
              stringValue(child, label) ??
              (throw FormatException('$label must contain nonempty strings.')),
        )
        .toList();

Map<String, String> stringMap(Object? value, String label) =>
    objectMap(value, label).map(
      (key, child) => MapEntry(
        key,
        stringValue(child, '$label.$key') ??
            (throw FormatException('$label.$key must be a string.')),
      ),
    );

bool? boolValue(Object? value, String label) => switch (value) {
  null => null,
  bool() => value,
  _ => throw FormatException('$label must be a boolean.'),
};

List<Map<String, Object?>> readIntentFilters(Object? value, String label) =>
    listValue(value, label).map((filter) => objectMap(filter, label)).toList();

SplashConfig? readSplash(Object? value, String label) {
  if (value == null) return null;
  final map = objectMap(value, label);
  final width = map['imageWidth'];
  if (width != null && (width is! int || width < 1 || width > 4096)) {
    throw FormatException(
      '$label.imageWidth must be an integer between 1 and 4096.',
    );
  }
  final mode = stringValue(map['resizeMode'], '$label.resizeMode');
  final resizeMode =
      mode == null
          ? null
          : SplashResizeMode.values
              .where((candidate) => candidate.name == mode)
              .firstOrNull;
  if (mode != null && resizeMode == null) {
    throw FormatException(
      '$label.resizeMode must be contain, cover or native.',
    );
  }
  return SplashConfig(
    image: stringValue(map['image'], '$label.image'),
    backgroundColor: stringValue(
      map['backgroundColor'],
      '$label.backgroundColor',
    ),
    imageWidth: width as int?,
    resizeMode: resizeMode,
    enableFullScreenImageLegacy: boolValue(
      map['enableFullScreenImage_legacy'],
      '$label.enableFullScreenImage_legacy',
    ),
    tabletImage: stringValue(map['tabletImage'], '$label.tabletImage'),
    densityImages: {
      for (final density in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi'])
        if (stringValue(map[density], '$label.$density') case final image?)
          density: image,
    },
    dark: readSplash(map['dark'], '$label.dark'),
  );
}

Map<String, Object?> splashJson(SplashConfig splash) => {
  if (splash.image != null) 'image': splash.image,
  if (splash.backgroundColor != null) 'backgroundColor': splash.backgroundColor,
  if (splash.imageWidth != null) 'imageWidth': splash.imageWidth,
  if (splash.resizeMode case final mode?) 'resizeMode': mode.name,
  if (splash.enableFullScreenImageLegacy != null)
    'enableFullScreenImage_legacy': splash.enableFullScreenImageLegacy,
  if (splash.tabletImage != null) 'tabletImage': splash.tabletImage,
  ...splash.densityImages,
  if (splash.dark case final dark?) 'dark': splashJson(dark),
};

Map<String, Object?> configJson(FuseConfig config, {bool public = false}) => {
  if (config.icon != null) 'icon': config.icon,
  if (config.primaryColor != null) 'primaryColor': config.primaryColor,
  if (_buildPropertiesJson(config.buildProperties) case final properties
      when !public && properties.isNotEmpty)
    'buildProperties': properties,
  if (config.autolinkingExclude.isNotEmpty)
    'autolinking': {'exclude': config.autolinkingExclude},
  if (config.splash case final splash?) 'splash': splashJson(splash),
  if (config.locales.isNotEmpty) 'locales': config.locales,
  'name': config.name,
  'version': config.version,
  if (config.schemes.isNotEmpty) 'scheme': config.schemes,
  if (config.orientation case final orientation?)
    'orientation':
        orientation == FuseOrientation.system ? 'default' : orientation.name,
  'platforms': config.platforms.map((platform) => platform.name).toList(),
  'android': {
    if (config.android.blockedPermissions.isNotEmpty)
      'blockedPermissions': config.android.blockedPermissions,
    if (config.android.intentFilters.isNotEmpty)
      'intentFilters': config.android.intentFilters,
    if (config.android.allowBackup != null)
      'allowBackup': config.android.allowBackup,
    if (config.android.predictiveBackGestureEnabled != null)
      'predictiveBackGestureEnabled':
          config.android.predictiveBackGestureEnabled,
    if (config.android.softwareKeyboardLayoutMode != null)
      'softwareKeyboardLayoutMode': config.android.softwareKeyboardLayoutMode,
    if (!public && config.android.googleServicesFile != null)
      'googleServicesFile': config.android.googleServicesFile,
    if (config.android.icon != null) 'icon': config.android.icon,
    if (config.android.adaptiveIcon.isNotEmpty)
      'adaptiveIcon': config.android.adaptiveIcon,
    if (config.android.splash case final splash?) 'splash': splashJson(splash),
    'package': config.android.package,
    if (config.android.schemes.isNotEmpty) 'scheme': config.android.schemes,
    'versionCode': config.android.versionCode,
    'permissions': config.android.permissions,
    if (config.android.iconResources != null)
      'iconResources': config.android.iconResources,
    if (config.android.iconResource != null)
      'iconResource': config.android.iconResource,
    if (config.android.roundIconResource != null)
      'roundIconResource': config.android.roundIconResource,
  },
  'ios': {
    if (!public && config.ios.entitlements.isNotEmpty)
      'entitlements': config.ios.entitlements,
    if (config.ios.associatedDomains.isNotEmpty)
      'associatedDomains': config.ios.associatedDomains,
    if (!public && config.ios.privacyManifests.isNotEmpty)
      'privacyManifests': config.ios.privacyManifests,
    if (!public && config.ios.googleServicesFile != null)
      'googleServicesFile': config.ios.googleServicesFile,
    if (config.ios.supportsTablet != null)
      'supportsTablet': config.ios.supportsTablet,
    if (config.ios.requireFullScreen != null)
      'requireFullScreen': config.ios.requireFullScreen,
    if (config.ios.usesNonExemptEncryption != null)
      'usesNonExemptEncryption': config.ios.usesNonExemptEncryption,
    if (config.ios.deploymentTarget != null)
      'deploymentTarget': config.ios.deploymentTarget,
    if (config.ios.iconAppearances.isNotEmpty)
      'icon': config.ios.iconAppearances
    else if (config.ios.icon != null)
      'icon': config.ios.icon,
    if (config.ios.isTabletOnly != null)
      'isTabletOnly': config.ios.isTabletOnly,
    if (config.ios.version != null) 'version': config.ios.version,
    if (config.ios.userInterfaceStyle != null)
      'userInterfaceStyle': config.ios.userInterfaceStyle,
    if (config.ios.splash case final splash?) 'splash': splashJson(splash),
    if (config.ios.target != null) 'target': config.ios.target,
    'bundleIdentifier': config.ios.bundleIdentifier,
    if (config.ios.schemes.isNotEmpty) 'scheme': config.ios.schemes,
    'buildNumber': config.ios.buildNumber,
    if (config.ios.appleTeamId != null) 'appleTeamId': config.ios.appleTeamId,
    if (config.ios.iconSet != null) 'iconSet': config.ios.iconSet,
    if (!public) 'infoPlist': config.ios.infoPlist,
  },
  if (!public)
    'plugins':
        config.plugins.map((plugin) {
          final name = plugin.reference ?? '<Dart callback>';
          return plugin.options.isEmpty ? name : [name, plugin.options];
        }).toList(),
  'extra': config.extra,
};
