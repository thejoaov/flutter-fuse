import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import 'build_properties.dart';
import 'config_io.dart';
import 'gradle.dart';
import 'fingerprint.dart';
import 'native_cache.dart';
import 'ios_project.dart';
import 'launcher_assets.dart';
import 'native_artwork.dart';
import 'native_providers.dart';
import 'native_settings.dart';
import 'plists.dart';
import 'prebuild_setup.dart';
import 'template.dart';
import 'profiles.dart';

part 'variants.dart';

const testedFlutterSeries = {'3.50', '3.47'};
const _androidNamespace = 'http://schemas.android.com/apk/res/android';

Future<void> executeCommand(
  Directory root,
  FuseConfig config,
  ModRegistry registry,
  Map<String, Object?> request, {
  VariantRenderer? renderSibling,
}) async {
  final introspect =
      request['command'] == 'config' && request['type'] == 'introspect';
  registry.validateProviders(warn: introspect ? stderr.writeln : null);
  final targets = selectPlatforms(
    config.platforms,
    requested: request['platform'] as String? ?? 'all',
    windows: Platform.isWindows && request['command'] == 'prebuild',
  );
  if (request['command'] == 'render') {
    await _render(
      root,
      config,
      registry,
      targets.single,
      Directory(request['destination'] as String),
      request,
    );
    return;
  }
  if (request['command'] == 'config') {
    final type = request['type'];
    final result = configJson(config, public: type == 'public');
    if (request['profile'] != null) {
      result['profile'] = request['profile'];
      result['environment'] = request['envMode'];
    }
    if (type == 'prebuild' || type == 'introspect') {
      result['mods'] = {
        'androidManifest': registry.androidManifest.length,
        'infoPlist': registry.infoPlist.length,
        'entitlements': registry.entitlements.length,
        'runOnce': registry.runOnce,
        'registrations': registry.registrations,
      };
    }
    if (type == 'introspect') {
      final results = await _introspect(root, config, registry, targets);
      result['modResults'] = results;
      if (results['ios'] case final Map<String, Object?> ios) {
        final reported = result['ios'] as Map<String, Object?>;
        if (ios.containsKey('infoPlist')) {
          reported['infoPlist'] = ios['infoPlist'];
        }
        if (ios.containsKey('entitlements')) {
          reported['entitlements'] = ios['entitlements'];
        }
      }
    }
    final output =
        request['full'] == true
            ? {
              'exp': result,
              'pkg': readPubspec(root),
              'projectRoot': root.path,
              'staticConfigPath': staticConfigFile(root)?.path,
              'dynamicConfigPath':
                  File(p.join(root.path, 'fuse.config.dart')).existsSync()
                      ? p.join(root.path, 'fuse.config.dart')
                      : null,
            }
            : result;
    if (request['json'] == true) {
      stdout.writeln(jsonEncode(output));
    } else {
      _writeConfig(output);
    }
    return;
  }
  requireFlutterApp(root);
  validateIdentifiers(config, targets);
  final name = stringValue(readPubspec(root)['name'], 'pubspec name');
  if (name == null || !RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(name)) {
    throw const FormatException(
      'The app pubspec must have a valid Dart package name.',
    );
  }
  final clean = request['clean'] != false;
  final existing =
      targets.where((target) => _native(root, target).existsSync()).toList();
  if (clean &&
      request['states'] == null &&
      existing.isNotEmpty &&
      !await confirmClean(
        root,
        gitClean: request['initialGitClean'] as bool?,
      )) {
    stderr.writeln('Prebuild cancelled before changing native files.');
    return;
  }

  if (targets.isEmpty) {
    throw const FormatException(
      'At least one platform must be supported on this host.',
    );
  }
  final resolved = ensureApplicationIds(
    root,
    config,
    targets,
    name,
    interactive:
        interactive &&
        request['automatic'] != true &&
        request['profile'] == null,
  );
  if (resolved == null) {
    stderr.writeln('Prebuild cancelled before changing native files.');
    return;
  }
  validateIdentifiers(resolved, targets);
  final template = request['template'] as String?;
  final scratch = Directory.systemTemp.createTempSync('fuse-template-');
  Directory? recovery;
  try {
    final states = request['states'] as Map<String, NativeState>? ?? {};
    final staged = <FusePlatform, Directory>{};
    final variants = request['variants'] as Map<String, List<Values>>? ?? {};
    if (clean && request['explicitClean'] != true) {
      for (final platform in targets) {
        final state = states[platform.name];
        if (state == null) continue;
        final references = <String>{
          if (platform == FusePlatform.android &&
              resolved.android.googleServicesFile != null)
            resolved.android.googleServicesFile!,
          if (platform == FusePlatform.ios &&
              resolved.ios.googleServicesFile != null)
            resolved.ios.googleServicesFile!,
          for (final item in variants[platform.name] ?? <Values>[])
            if (objectMap(
                  objectMap(item['config'], 'config')[platform.name],
                  'platform',
                )['googleServicesFile']
                case final String reference)
              reference,
        };
        final restored = restoreNative(state, scratch, references);
        if (restored != null && _validNative(restored, platform)) {
          staged[platform] = restored;
          stderr.writeln('Restored ${platform.name} from native cache.');
        }
      }
    }
    final missing = targets.where((os) => !staged.containsKey(os)).toList();
    final prepared = request['preparedTemplate'] as String?;
    if (prepared == null && missing.isNotEmpty) {
      stderr.writeln('Preparing native template…');
    }
    final base =
        missing.isEmpty
            ? scratch
            : prepared == null
            ? await prepareTemplate(root, scratch, missing, template, name)
            : Directory(prepared);
    for (final platform in missing) {
      if ((clean || !_validNative(_native(root, platform), platform)) &&
          !_native(base, platform).existsSync()) {
        throw FormatException('Template is missing ${platform.name}/.');
      }
      final group = variants[platform.name];
      if (group == null) continue;
      if (!clean) {
        throw const FormatException(
          'Generated variants require a clean prebuild.',
        );
      }
      final dest = Directory(p.join(scratch.path, 'variants', platform.name));
      await _generateVariants(
        root,
        _native(base, platform),
        dest,
        platform,
        group,
        registry,
        request,
        renderSibling,
      );
      staged[platform] = dest;
    }
    for (final platform in targets) {
      final native = _native(root, platform);
      if (clean) {
        states[platform.name]?.protect(
          explicit: request['explicitClean'] == true,
        );
      }
      if (FileSystemEntity.typeSync(native.path, followLinks: false) ==
          FileSystemEntityType.link) {
        throw FormatException(
          'Native directory is a symbolic link: ${native.path}.',
        );
      }
      final malformed = native.existsSync() && !_validNative(native, platform);
      if (malformed &&
          !clean &&
          (states.isNotEmpty || !confirmMalformed(platform))) {
        throw FormatException(
          'Cannot apply mods to malformed ${platform.name}/.',
        );
      }
      if (request['nativeChanges'] case final String marker) {
        File(marker).createSync();
      }
      if (native.existsSync() && (clean || malformed)) {
        final backup =
            recovery ??= (Directory(p.join(root.path, '.dart_tool', 'fuse'))
              ..createSync(recursive: true)).createTempSync('recovery-');
        native.renameSync(p.join(backup.path, platform.name));
      }
      if (native.existsSync()) {
        stderr.writeln('Reusing ${platform.name}/');
      } else {
        await copyNativeTree(
          staged[platform] ?? _native(base, platform),
          native,
        );
        stderr.writeln('Prepared ${platform.name}/');
      }
    }
    if (template != null && prepared == null) {
      final additions = mergeTemplateDependencies(
        root,
        base,
        listValue(
          request['skipDependencyUpdate'],
          'skipDependencyUpdate',
        ).cast<String>().toSet(),
      );
      if (additions.isNotEmpty) {
        stderr.writeln('Template dependencies added: ${additions.join(', ')}.');
      }
    }
    if (request['install'] != false &&
        (staged.isNotEmpty || request['pubPrepared'] != true)) {
      stderr.writeln('Resolving Flutter dependencies…');
      await runTool(flutterExecutable, ['pub', 'get'], root);
    }
    final includesIos = targets.contains(FusePlatform.ios);
    final editsPodfile =
        includesIos &&
        (registry.hasMod(NativeMods.podfile) ||
            resolved.buildProperties.ios.needsPodfile);
    if (editsPodfile) {
      ensurePodfile(
        _native(root, FusePlatform.ios),
        request['flutterRoot'] as String?,
      );
    }
    for (final platform in targets) {
      if (staged.containsKey(platform)) continue;
      await _applyPlatform(
        root,
        resolved,
        registry,
        platform,
        namespace: request['namespace'] as String?,
      );
    }
    if (request['install'] != false && includesIos) {
      await prepareIosDependencies(
        root,
        installExplicitPods: editsPodfile,
        flavor: objectMap(request['ios'], 'ios')['flavor'] as String?,
      );
    }
    if (request['states'] case final Map<String, NativeState> states) {
      for (final state in states.values) {
        if (clean) {
          if (request['automatic'] == true &&
              request['profile'] == null &&
              !state.reference.existsSync()) {
            continue;
          }
          managedMarker(root, state.platform).writeAsStringSync(
            'Generated by Fuse. Run fuse prebuild --clean to replace.\n',
          );
          state.promote();
          saveNative(state);
        } else if (state.reference.existsSync()) {
          state.reference.deleteSync();
        }
      }
    }
    recovery?.deleteSync(recursive: true);
    stdout.writeln(
      'Prebuild complete for ${targets.map((platform) => platform.name).join(' and ')}.',
    );
  } on Object {
    if (recovery != null && recovery.existsSync()) {
      stderr.writeln(
        'Previous native folders are available at ${recovery.path}',
      );
    }
    rethrow;
  } finally {
    scratch.deleteSync(recursive: true);
  }
}

/// Selects configured platforms and falls back to the explicit request if they do not overlap.
List<FusePlatform> selectPlatforms(
  List<FusePlatform> configured, {
  required String requested,
  required bool windows,
  void Function(String)? warn,
}) {
  final report = warn ?? stderr.writeln;
  var selected = switch (requested) {
    'android' => [FusePlatform.android],
    'ios' => [FusePlatform.ios],
    _ => windows ? [FusePlatform.android] : FusePlatform.values.toList(),
  };
  final intersection = selected.where(configured.contains).toList();
  if (intersection.isNotEmpty) {
    selected = intersection;
  } else if (configured.isNotEmpty) {
    report(
      'Requested $requested is absent from the app config. Continuing with the requested platforms.',
    );
  }
  if (windows && selected.remove(FusePlatform.ios)) {
    report(
      'Skipping iOS generation on Windows. Run prebuild on macOS or Linux.',
    );
  }
  return selected;
}

/// Checks that a prebuild target is a Flutter application package.
void requireFlutterApp(Directory root) {
  final pubspec = readPubspec(root);
  final flutter = objectMap(pubspec['flutter'], 'flutter');
  final dependencies = objectMap(pubspec['dependencies'], 'dependencies');
  if (flutter.containsKey('plugin')) {
    throw const FormatException(
      'This package is a Flutter plugin. Run Fuse in the consuming Flutter application.',
    );
  }
  if (flutter.containsKey('module')) {
    throw const FormatException(
      'This package is a Flutter add-to-app module. Run Fuse in a standalone Flutter application.',
    );
  }
  final flutterDependency = dependencies['flutter'];
  if (flutterDependency is! Map<String, Object?> ||
      flutterDependency['sdk'] != 'flutter') {
    throw const FormatException(
      'Prebuild requires a Flutter application with a Flutter SDK dependency.',
    );
  }
}

void _writeConfig(Map<String, Object?> values, [String indent = '']) {
  for (final entry in values.entries) {
    final value = entry.value;
    if (value is Map<String, Object?> && value.isNotEmpty) {
      stdout.writeln('$indent${entry.key}:');
      _writeConfig(value, '$indent  ');
    } else {
      stdout.writeln('$indent${entry.key}: ${jsonEncode(value)}');
    }
  }
}

Directory _native(Directory root, FusePlatform platform) =>
    Directory(p.join(root.path, platform.name));

bool _validNative(
  Directory directory,
  FusePlatform platform,
) => switch (platform) {
  FusePlatform.android =>
    _gradle(directory).existsSync() &&
        File(
          p.join(directory.path, 'app', 'src', 'main', 'AndroidManifest.xml'),
        ).existsSync(),
  FusePlatform.ios => IosProject.findProject(directory) != null,
};

void validateIdentifiers(FuseConfig config, List<FusePlatform> targets) {
  final android = config.android.package;
  final ios = config.ios.bundleIdentifier;
  final team = config.ios.appleTeamId;
  if (targets.contains(FusePlatform.ios) &&
      team != null &&
      !RegExp(r'^[A-Z0-9]{10}$').hasMatch(team)) {
    throw FormatException('Invalid iOS Apple team identifier "$team".');
  }
  if (targets.contains(FusePlatform.android) &&
      android != null &&
      !androidIdPattern.hasMatch(android)) {
    throw FormatException('Invalid Android package "$android".');
  }
  if (targets.contains(FusePlatform.ios) &&
      ios != null &&
      !iosIdPattern.hasMatch(ios)) {
    throw FormatException('Invalid iOS bundle identifier "$ios".');
  }
}

Future<bool> confirmClean(Directory root, {bool? gitClean}) async {
  if (const {
    '1',
    'true',
  }.contains(Platform.environment['FUSE_NO_GIT_STATUS']?.toLowerCase())) {
    return true;
  }
  if (gitClean ?? await gitWorktreeIsClean(root)) return true;
  if (!interactive) {
    stderr.writeln(
      'Git status is dirty or unavailable. Recreating the selected native folders in a non-interactive terminal.',
    );
    return true;
  }
  stderr.write(
    'Prebuild will recreate existing native folders. Continue with uncommitted changes? [y/N] ',
  );
  return stdin.readLineSync()?.toLowerCase() == 'y';
}

/// Reads the worktree status before Fuse modifies dependency metadata.
Future<bool> gitWorktreeIsClean(Directory root) async {
  try {
    final status = await Process.run('git', [
      'status',
      '--porcelain',
    ], workingDirectory: root.path);
    return status.exitCode == 0 && status.stdout.toString().trim().isEmpty;
  } on ProcessException {
    return false;
  }
}

/// Whether a person can answer a question.
bool get interactive =>
    stdin.hasTerminal &&
    stdioType(stdout) == StdioType.terminal &&
    !const {'1', 'true'}.contains(Platform.environment['CI']?.toLowerCase());

bool confirmMalformed(FusePlatform platform) {
  if (!interactive) {
    stderr.writeln('Recreating malformed ${platform.name}/.');
    return true;
  }
  stderr.write('${platform.name}/ is malformed. Recreate it? [y/N] ');
  return stdin.readLineSync()?.toLowerCase() == 'y';
}

Future<Map<String, Object?>> _introspect(
  Directory root,
  FuseConfig config,
  ModRegistry registry,
  List<FusePlatform> platforms,
) async {
  final scratch = Directory.systemTemp.createTempSync('fuse-introspect-');
  try {
    final name = readPubspec(root)['name'] as String;
    final missing =
        platforms
            .where((target) => !_validNative(_native(root, target), target))
            .toList();
    final base =
        missing.isEmpty
            ? null
            : await prepareTemplate(root, scratch, missing, null, name);
    final results = <String, Object?>{};
    for (final platform in platforms) {
      results[platform.name] = await _applyPlatform(
        root,
        config,
        registry,
        platform,
        introspect: true,
        directory: missing.contains(platform) ? _native(base!, platform) : null,
      );
    }
    return results;
  } finally {
    scratch.deleteSync(recursive: true);
  }
}

Future<T> _chain<T>(
  List<ModAction<T>> handlers,
  T value,
  ModContext context,
) async {
  for (final action in handlers.reversed) {
    value = await action(value, context);
  }
  return value;
}

/// Configures the launcher activity while preserving other intent filters.
void applyAndroidLinksAndOrientation(
  XmlElement application,
  FuseConfig config,
) {
  final schemes = {...config.schemes, ...config.android.schemes};
  final orientation = config.orientation;
  if (schemes.isEmpty && orientation == null) return;

  bool hasIntentEntry(XmlElement filter, String element, String name) => filter
      .findElements(element)
      .any(
        (entry) =>
            namespacedAttribute(entry, 'name', _androidNamespace) == name,
      );

  final activity = androidLauncher(application);
  if (activity == null) {
    throw const FormatException(
      'Cannot configure scheme or orientation without an Android launcher activity.',
    );
  }
  if (orientation != null) {
    activity.setAttribute(
      'android:screenOrientation',
      orientation == FuseOrientation.system ? 'unspecified' : orientation.name,
    );
  }
  for (final filter in activity.findElements('intent-filter')) {
    final canOpenLinks =
        hasIntentEntry(filter, 'action', 'android.intent.action.VIEW') &&
        hasIntentEntry(filter, 'category', 'android.intent.category.DEFAULT') &&
        hasIntentEntry(filter, 'category', 'android.intent.category.BROWSABLE');
    if (!canOpenLinks) continue;
    final data = filter.findElements('data');
    final existing =
        data
            .map(
              (entry) =>
                  namespacedAttribute(entry, 'scheme', _androidNamespace),
            )
            .toList();
    if (data.every((entry) => entry.attributes.length == 1) &&
        existing.every((scheme) => scheme != null)) {
      schemes.removeAll(existing);
    }
  }
  if (schemes.isEmpty) return;
  final builder = XmlBuilder();
  builder.element(
    'intent-filter',
    nest: () {
      builder.element(
        'action',
        attributes: {'android:name': 'android.intent.action.VIEW'},
      );
      builder.element(
        'category',
        attributes: {'android:name': 'android.intent.category.DEFAULT'},
      );
      builder.element(
        'category',
        attributes: {'android:name': 'android.intent.category.BROWSABLE'},
      );
      for (final scheme in schemes) {
        builder.element('data', attributes: {'android:scheme': scheme});
      }
    },
  );
  activity.children.add(builder.buildFragment().childElements.single.copy());
}

/// Configures URL types and supported orientations before user plist overrides.
void applyIosLinksAndOrientation(
  Map<String, Object?> plist,
  FuseConfig config,
) {
  final schemes = {
    ...config.schemes,
    ...config.ios.schemes,
    if (config.ios.bundleIdentifier case final identifier?) identifier,
  };
  if (schemes.isNotEmpty &&
      !config.ios.infoPlist.containsKey('CFBundleURLTypes')) {
    plist['CFBundleURLTypes'] = [
      {'CFBundleURLSchemes': schemes.toList()},
    ];
  }
  final orientations = [
    if (config.orientation != FuseOrientation.landscape) ...[
      'UIInterfaceOrientationPortrait',
      'UIInterfaceOrientationPortraitUpsideDown',
    ],
    if (config.orientation != FuseOrientation.portrait) ...[
      'UIInterfaceOrientationLandscapeLeft',
      'UIInterfaceOrientationLandscapeRight',
    ],
  ];
  if (config.orientation != null &&
      !config.ios.infoPlist.containsKey('UISupportedInterfaceOrientations')) {
    plist['UISupportedInterfaceOrientations'] = orientations;
  }
  if (config.orientation != null &&
      plist.containsKey('UISupportedInterfaceOrientations~ipad')) {
    plist['UISupportedInterfaceOrientations~ipad'] = orientations;
  }
}

Future<Map<String, Object?>> _applyPlatform(
  Directory root,
  FuseConfig config,
  ModRegistry registry,
  FusePlatform platform, {
  bool introspect = false,
  Directory? directory,
  String? namespace,
}) async {
  final native = directory ?? _native(root, platform);
  final results = <String, Object?>{};
  final context = ModContext(
    projectRoot: root,
    platform: platform,
    config: config,
    introspect: introspect,
    platformRoot: native,
    results: UnmodifiableMapView(results),
  );
  final locales = readLocales(root, config);
  final androidStrings =
      platform == FusePlatform.android
          ? androidLocalizedStrings(locales)
          : const <String, Map<String, String>>{};
  if (!introspect) {
    for (final action
        in (registry.dangerous[platform] ?? const <NativeAction>[]).reversed) {
      await action(context);
    }
  }
  if (platform == FusePlatform.android) {
    final file = File(
      p.join(native.path, 'app', 'src', 'main', 'AndroidManifest.xml'),
    );
    var manifest = XmlDocument.parse(file.readAsStringSync());
    final application =
        manifest.rootElement.getElement('application') ??
        (throw const FormatException(
          'AndroidManifest.xml has no application.',
        ));
    if (config.name != null) {
      application.setAttribute('android:label', config.name);
    }
    if (config.android.iconResource != null) {
      application.setAttribute('android:icon', config.android.iconResource);
    }
    if (config.android.roundIconResource != null) {
      application.setAttribute(
        'android:roundIcon',
        config.android.roundIconResource,
      );
    }
    if (config.android.icon != null ||
        config.icon != null ||
        config.android.adaptiveIcon.isNotEmpty) {
      application.setAttribute('android:icon', '@mipmap/ic_launcher');
      application.setAttribute(
        'android:roundIcon',
        '@mipmap/ic_launcher_round',
      );
    }
    final strings = androidStrings;
    final localizedLabel = strings.values.any(
      (values) => values.containsKey('app_name'),
    );
    if (localizedLabel) {
      strings['values'] = {'app_name': config.name ?? 'Flutter app'};
      application.setAttribute('android:label', '@string/app_name');
    }
    if (!introspect) {
      await restoreLauncherAssets(
        root,
        config.android.iconResources,
        Directory(p.join(native.path, 'app/src/main/res')),
      );
      await writeAndroidIcons(root, native, config);
      writeAndroidLocales(native, strings);
    }
    for (final permission in config.android.permissions) {
      ensureAndroidPermission(manifest, permission);
    }
    applyAndroidSettings(manifest, config.android);
    applyAndroidLinksAndOrientation(application, config);
    manifest = await registry.apply(
      NativeMods.androidManifest,
      manifest,
      context.withFile(file),
    );
    results['manifest'] = manifest.toXmlString(pretty: true);
    if (!introspect) {
      file.writeAsStringSync("${results['manifest']}\n");
      _setAndroidBuild(native, config, namespace);
      applyAndroidBuildProperties(native, config.buildProperties.android);
      if (config.android.googleServicesFile case final reference?) {
        applyAndroidGoogleServices(root, native, reference);
      }
    }
    await applyAndroidProviders(
      registry,
      context,
      results,
      label: strings['values']?['app_name'],
    );
    if (!introspect) await writeAndroidSplash(root, native, config);
  } else {
    await _applyIos(root, config, registry, context, results, locales);
  }
  await registry.applyProviders(context, results);
  for (final entry in (registry.text[platform] ?? const {}).entries) {
    // Text providers can contain arbitrary native code and lack introspection.
    if (introspect) continue;
    final file = nativeFile(native, entry.key);
    final value = await _chain(
      entry.value,
      file.readAsStringSync(),
      context.withFile(file),
    );
    file.writeAsStringSync(value);
  }
  if (!introspect) {
    for (final action
        in (registry.finalized[platform] ?? const <NativeAction>[]).reversed) {
      await action(context);
    }
    if (platform == FusePlatform.android) {
      writeAndroidLocaleFallbacks(native, androidStrings);
    }
  }
  return results;
}

/// Ensures the main manifest includes [permission] without adding a duplicate.
void ensureAndroidPermission(XmlDocument manifest, String permission) {
  permission = androidPermission(permission);
  final root = manifest.rootElement;
  if (root
      .findElements('uses-permission')
      .any(
        (element) =>
            namespacedAttribute(element, 'name', _androidNamespace) ==
            permission,
      )) {
    return;
  }
  final element = usesPermissionElement(permission);
  final index = root.children.indexWhere(
    (node) => node is XmlElement && node.name.local == 'application',
  );
  root.children.insert(index < 0 ? root.children.length : index, element);
}

File _gradle(Directory native) {
  final kotlin = File(p.join(native.path, 'app', 'build.gradle.kts'));
  return kotlin.existsSync()
      ? kotlin
      : File(p.join(native.path, 'app', 'build.gradle'));
}

void _setAndroidBuild(
  Directory native,
  FuseConfig config,
  String? namespaceOverride,
) {
  final file = _gradle(native);
  var source = file.readAsStringSync();
  final package = config.android.package;
  final version = config.version;
  final code = config.android.versionCode;
  if (version != null && !RegExp(r'^[0-9A-Za-z.+_-]+$').hasMatch(version)) {
    throw FormatException('Invalid app version "$version".');
  }
  var android = gradleBlock(source, 'android');
  if (android == null) return;
  final defaults = gradleBlock(
    source,
    'defaultConfig',
    start: android.start,
    end: android.end,
  );
  if (defaults != null) {
    source = rewriteGradleProperties(source, defaults, {
      if (package != null) 'applicationId': '"$package"',
      if (version != null) 'versionName': '"$version"',
      if (code != null) 'versionCode': '$code',
    });
  }
  final stable = namespaceOverride ?? package;
  if (stable != null) {
    if (!androidIdPattern.hasMatch(stable)) {
      throw const FormatException('Invalid Android namespace.');
    }
    android = gradleBlock(source, 'android')!;
    final namespace =
        RegExp(
          r"""\bnamespace\s*(?:=\s*)?["']([^"']+)["']""",
        ).firstMatch(source.substring(android.start, android.end))?[1];
    source = rewriteGradleProperties(source, android, {
      'namespace': '"$stable"',
    });
    if (namespace != null && namespace != stable) {
      _refactorAndroidSources(native, namespace, stable);
    }
  }
  file.writeAsStringSync(source);
}

void _refactorAndroidSources(
  Directory native,
  String previous,
  String package,
) {
  final sourceSets = Directory(p.join(native.path, 'app', 'src'));
  if (!sourceSets.existsSync()) return;
  final oldName = RegExp.escape(previous);
  final previousName = RegExp(
    r'(?<![\w.$])'
    '$oldName'
    r'(?![\w$])',
  );
  for (final sourceSet
      in sourceSets.listSync(followLinks: false).whereType<Directory>()) {
    for (final language in ['java', 'kotlin']) {
      final sourceRoot = Directory(p.join(sourceSet.path, language));
      if (FileSystemEntity.typeSync(sourceRoot.path, followLinks: false) !=
          FileSystemEntityType.directory) {
        continue;
      }
      final oldPath = p.joinAll([sourceRoot.path, ...previous.split('.')]);
      final newPath = p.joinAll([sourceRoot.path, ...package.split('.')]);
      final files =
          sourceRoot
              .listSync(recursive: true, followLinks: false)
              .whereType<File>()
              .where(
                (file) => ['.kt', '.java'].contains(p.extension(file.path)),
              )
              .toList();
      final moves = {
        for (final file in files.where(
          (file) => p.isWithin(oldPath, file.path),
        ))
          file.path: p.join(newPath, p.relative(file.path, from: oldPath)),
      };
      for (final destination in moves.values) {
        if (FileSystemEntity.typeSync(destination, followLinks: false) !=
            FileSystemEntityType.notFound) {
          throw FormatException(
            'Cannot move Android source to an existing path: $destination.',
          );
        }
      }
      for (var file in files) {
        final contents = file.readAsStringSync();
        final updated = _rewriteAndroidSource(
          contents,
          previousName,
          previous,
          package,
          kotlin: p.extension(file.path) == '.kt',
        );
        final destination = moves[file.path];
        if (destination != null) {
          File(destination).parent.createSync(recursive: true);
          file = file.renameSync(destination);
        }
        if (contents != updated) file.writeAsStringSync(updated);
      }
      for (final path in moves.keys) {
        var directory = File(path).parent;
        while (p.isWithin(sourceRoot.path, directory.path) &&
            directory.existsSync() &&
            directory.listSync().isEmpty) {
          directory.deleteSync();
          directory = directory.parent;
        }
      }
    }
  }
}

final _sourceToken = RegExp(r'''//[^\r\n]*|/\*|"{3}|["'{}]''');
final _commentToken = RegExp(r'/\*|\*/');

String _rewriteAndroidSource(
  String source,
  RegExp previousName,
  String previous,
  String package, {
  required bool kotlin,
}) {
  final output = StringBuffer();
  late int Function(int, bool) readCode;

  int readComment(int start) {
    var depth = 1;
    for (final token in _commentToken.allMatches(source, start)) {
      if (token[0] == '*/') {
        if (--depth == 0) return token.end;
      } else if (kotlin) {
        depth++;
      }
    }
    return source.length;
  }

  int readLiteral(int start, String delimiter) {
    final raw = delimiter == '"""' && kotlin;
    var textStart = start + delimiter.length;
    for (var index = textStart; index < source.length; index++) {
      if (source.startsWith(delimiter, index)) {
        final body = source.substring(textStart, index);
        output.write(
          textStart == start + 1 && delimiter == '"' && body == previous
              ? package
              : body,
        );
        output.write(delimiter);
        return index + delimiter.length;
      }
      if (!raw && source[index] == r'\') {
        index++;
      } else if (kotlin &&
          delimiter != "'" &&
          source.startsWith(r'${', index)) {
        output.write(source.substring(textStart, index + 2));
        textStart = readCode(index + 2, true);
        index = textStart - 1;
      }
    }
    output.write(source.substring(textStart));
    return source.length;
  }

  readCode = (start, interpolation) {
    var depth = interpolation ? 1 : 0;
    while (start < source.length) {
      final token = _sourceToken.allMatches(source, start).firstOrNull;
      output.write(
        source.substring(start, token?.start).replaceAll(previousName, package),
      );
      if (token == null) return source.length;
      final marker = token[0]!;
      output.write(marker);
      start = token.end;
      if (marker == '/*') {
        start = readComment(token.end);
        output.write(source.substring(token.end, start));
      } else if (marker == '"' || marker == '"""' || marker == "'") {
        start = readLiteral(token.start, marker);
      } else if (interpolation && marker == '{') {
        depth++;
      } else if (interpolation && marker == '}' && --depth == 0) {
        return start;
      }
    }
    return start;
  };
  readCode(0, false);
  return output.toString();
}

Future<void> _applyIos(
  Directory root,
  FuseConfig config,
  ModRegistry registry,
  ModContext context,
  Map<String, Object?> results,
  Map<String, Map<String, Object?>> locales,
) async {
  final native = context.platformRoot;
  final file =
      IosProject.findProject(native) ??
      (throw const FormatException('An iOS Xcode project is required.'));
  var project = Pbxproj.parse(file.readAsStringSync(), path: file.path);
  final original = project.toString();
  IosProject ios = IosProject(project, targetName: config.ios.target);
  Set<String> plistPaths() {
    final paths = {
      for (final setting in ios.settings)
        if (IosProject.value(setting, 'INFOPLIST_FILE') case final path?) path,
    };
    return paths.isEmpty ? {'Runner/Info.plist'} : paths;
  }

  if (!context.introspect) {
    ios.applySettings(config.ios, deploymentTarget: config.iosDeploymentTarget);
    final appFolder = p.dirname(
      p.relative(ios.path(native, plistPaths().first).path, from: native.path),
    );
    await restoreLauncherAssets(
      root,
      config.ios.iconSet,
      Directory(
        p.join(native.path, appFolder, 'Assets.xcassets', 'AppIcon.appiconset'),
      ),
    );
    await writeIosArtwork(root, native, appFolder, config, ios);
    applyIosResources(root, native, ios, config, locales, appFolder: appFolder);
    project = await registry.apply(
      NativeMods.xcodeProject,
      project,
      context.withFile(file),
    );
    ios = IosProject(project, targetName: config.ios.target);
    final rendered = project.toString();
    if (rendered != original) file.writeAsStringSync(rendered);
    results[NativeMods.xcodeProject.name] = project;
  }
  final settings = ios.settings.toList();
  final plists = plistPaths();
  final plistResults = <String, Map<String, Object?>>{};
  for (final relative in plists) {
    final file = ios.path(native, relative);
    final original =
        nativeFile(
          native,
          p.relative(file.path, from: native.path),
        ).readAsStringSync();
    var plist = decodePlist(original);
    if (config.name != null) plist['CFBundleDisplayName'] = config.name;
    if ((config.ios.version ?? config.version) case final version?) {
      plist['CFBundleShortVersionString'] = version;
    }
    if (config.ios.userInterfaceStyle case final style?) {
      plist['UIUserInterfaceStyle'] = switch (style) {
        'automatic' => 'Automatic',
        'light' => 'Light',
        'dark' => 'Dark',
        _ =>
          throw const FormatException(
            'ios.userInterfaceStyle must be automatic, light or dark.',
          ),
      };
    }
    if (config.ios.buildNumber != null) {
      plist['CFBundleVersion'] = config.ios.buildNumber;
    }
    if (config.ios.requireFullScreen case final value?) {
      plist['UIRequiresFullScreen'] = value;
    }
    if (config.ios.usesNonExemptEncryption case final value?) {
      plist['ITSAppUsesNonExemptEncryption'] = value;
    }
    // The explicit plist may already contain a scheme or other provider data.
    plist.addAll(config.ios.infoPlist);
    applyIosLinksAndOrientation(plist, config);
    if (config.ios.googleServicesFile case final source?) {
      final google = decodePlist(appFile(root, source).readAsStringSync());
      if (google['REVERSED_CLIENT_ID'] case final String reversedId) {
        final urlTypes = listValue(
          plist['CFBundleURLTypes'],
          'CFBundleURLTypes',
        );
        if (!urlTypes.any(
          (value) => listValue(
            objectMap(value, 'URL type')['CFBundleURLSchemes'],
            'CFBundleURLSchemes',
          ).contains(reversedId),
        )) {
          plist['CFBundleURLTypes'] = [
            ...urlTypes,
            {
              'CFBundleURLSchemes': [reversedId],
            },
          ];
        }
      }
    }
    plist = await registry.apply(
      NativeMods.infoPlist,
      plist,
      context.withFile(file),
    );
    plistResults[relative] = plist;
    if (!context.introspect) file.writeAsStringSync(encodePlist(plist));
  }
  results['infoPlist'] = plistResults.values.first;
  if (plistResults.length > 1) results['infoPlistByPath'] = plistResults;

  final needsEntitlements =
      config.ios.entitlements.isNotEmpty ||
      config.ios.associatedDomains.isNotEmpty ||
      registry.hasMod(NativeMods.entitlements);
  final paths = <String>{};
  var updatedEntitlementsPath = false;
  for (final setting in settings) {
    var path = IosProject.value(setting, 'CODE_SIGN_ENTITLEMENTS');
    if (path == null && needsEntitlements) {
      final info = IosProject.value(setting, 'INFOPLIST_FILE') ?? plists.first;
      final appFolder = p.dirname(
        p.relative(ios.path(native, info).path, from: native.path),
      );
      path = p.posix.join(
        appFolder,
        '${IosProject.value(ios.target, 'name') ?? 'Runner'}.entitlements',
      );
      if (!context.introspect) {
        IosProject.set(setting, 'CODE_SIGN_ENTITLEMENTS', path);
        updatedEntitlementsPath = true;
      }
    }
    if (path != null) paths.add(path);
  }
  if (updatedEntitlementsPath) file.writeAsStringSync(project.toString());
  final entitlementResults = <String, Map<String, Object?>>{};
  for (final relative in paths) {
    final target = ios.path(native, relative);
    final file = nativeFile(
      native,
      p.relative(target.path, from: native.path),
      create: true,
    );
    final values =
        file.existsSync()
            ? decodePlist(file.readAsStringSync())
            : <String, Object?>{};
    values.addAll(config.ios.entitlements);
    if (config.ios.associatedDomains.isNotEmpty) {
      values['com.apple.developer.associated-domains'] =
          config.ios.associatedDomains;
    }
    final updated = await registry.apply(
      NativeMods.entitlements,
      values,
      context.withFile(file),
    );
    entitlementResults[relative] = updated;
    if (!context.introspect && needsEntitlements) {
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(encodePlist(updated));
    }
  }
  if (entitlementResults.isNotEmpty) {
    results['entitlements'] = entitlementResults.values.first;
  }
  if (entitlementResults.length > 1) {
    results['entitlementsByPath'] = entitlementResults;
  }

  await applyIosProviders(registry, context, results);
}
