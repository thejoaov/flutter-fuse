import 'dart:convert';
import 'dart:io';

import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import 'config_io.dart';
import 'gradle.dart';
import 'ios_project.dart';
import 'native_providers.dart';
import 'plists.dart';

const androidNamespace = 'http://schemas.android.com/apk/res/android';
String androidPermission(String value) =>
    value.contains('.') ? value : 'android.permission.$value';

const _toolsNamespace = 'http://schemas.android.com/tools';

String? namespacedAttribute(
  XmlElement element,
  String local,
  String namespaceUri,
) {
  String? resolvePrefix(XmlElement node, String prefix) {
    final attr = 'xmlns:$prefix';
    for (XmlNode? current = node; current != null; current = current.parent) {
      if (current is XmlElement) {
        for (final attribute in current.attributes) {
          if (attribute.name.qualified == attr) return attribute.value;
        }
      }
    }
    return null;
  }

  for (final attribute in element.attributes) {
    if (attribute.name.local != local) continue;
    final prefix = attribute.name.prefix;
    final uri =
        attribute.namespaceUri ??
        (prefix == null ? null : resolvePrefix(element, prefix));
    if (uri == namespaceUri) return attribute.value;
  }
  return null;
}

XmlElement usesPermissionElement(
  String permission, {
  String? toolsNode,
  String toolsPrefix = 'tools',
}) {
  final builder = XmlBuilder();
  builder.element(
    'uses-permission',
    attributes: {
      'android:name': permission,
      if (toolsNode != null) '$toolsPrefix:node': toolsNode,
    },
  );
  return builder.buildFragment().childElements.single.copy();
}

XmlElement? androidLauncher(XmlElement application) {
  for (final activity in application.findElements('activity')) {
    for (final filter in activity.findElements('intent-filter')) {
      final actions = filter.findElements('action');
      final categories = filter.findElements('category');
      String? name(XmlElement node) =>
          namespacedAttribute(node, 'name', androidNamespace);
      if (actions.any((node) => name(node) == 'android.intent.action.MAIN') &&
          categories.any(
            (node) => name(node) == 'android.intent.category.LAUNCHER',
          )) {
        return activity;
      }
    }
  }
  return null;
}

void applyAndroidSettings(XmlDocument manifest, AndroidConfig config) {
  final root = manifest.rootElement;
  final application =
      root.getElement('application') ??
      (throw const FormatException('AndroidManifest.xml has no application.'));
  if (config.allowBackup case final allow?) {
    application.setAttribute('android:allowBackup', '$allow');
  }
  if (config.predictiveBackGestureEnabled case final enabled?) {
    application.setAttribute('android:enableOnBackInvokedCallback', '$enabled');
  }
  if (config.blockedPermissions.isNotEmpty) {
    final tools =
        root.attributes
            .where(
              (attribute) =>
                  attribute.name.prefix == 'xmlns' &&
                  attribute.value == _toolsNamespace,
            )
            .map((attribute) => attribute.name.local)
            .firstOrNull ??
        'tools';
    root.setAttribute('xmlns:$tools', _toolsNamespace);
    for (final permission
        in config.blockedPermissions.map(androidPermission).toSet()) {
      root.children.removeWhere(
        (node) =>
            node is XmlElement &&
            node.name.local.startsWith('uses-permission') &&
            namespacedAttribute(node, 'name', androidNamespace) == permission,
      );
      root.children.insert(
        root.children.indexOf(application),
        usesPermissionElement(
          permission,
          toolsNode: 'remove',
          toolsPrefix: tools,
        ),
      );
    }
  }
  final activity = androidLauncher(application);
  if (activity == null) {
    if (config.intentFilters.isNotEmpty ||
        config.softwareKeyboardLayoutMode != null) {
      throw const FormatException(
        'Cannot apply intent filters or keyboard layout without an Android launcher activity.',
      );
    }
    return;
  }
  if (config.softwareKeyboardLayoutMode case final mode?) {
    final value = switch (mode) {
      'resize' => 'adjustResize',
      'pan' => 'adjustPan',
      _ =>
        throw const FormatException(
          'android.softwareKeyboardLayoutMode must be pan or resize.',
        ),
    };
    activity.setAttribute('android:windowSoftInputMode', value);
  }
  activity.children.removeWhere(
    (node) =>
        node is XmlElement &&
        node.name.local == 'intent-filter' &&
        node.getAttribute('data-generated') == 'true',
  );
  for (final filter in config.intentFilters) {
    final action = stringValue(
      filter['action'],
      'android.intentFilters.action',
    );
    if (action == null) {
      throw const FormatException('An intent filter requires an action.');
    }
    final rawCategories = filter['category'];
    final categories =
        rawCategories is String
            ? [rawCategories]
            : stringList(rawCategories, 'android.intentFilters.category');
    final rawData = filter['data'];
    final data =
        rawData is Map
            ? [rawData]
            : listValue(rawData, 'android.intentFilters.data');
    final builder = XmlBuilder();
    builder.element(
      'intent-filter',
      attributes: {
        'data-generated': 'true',
        if (boolValue(
              filter['autoVerify'],
              'android.intentFilters.autoVerify',
            ) ==
            true)
          'android:autoVerify': 'true',
      },
      nest: () {
        builder.element(
          'action',
          attributes: {
            'android:name':
                action.contains('.') ? action : 'android.intent.action.$action',
          },
        );
        for (final category in categories) {
          builder.element(
            'category',
            attributes: {
              'android:name':
                  category.contains('.')
                      ? category
                      : 'android.intent.category.$category',
            },
          );
        }
        for (final rule in data) {
          final attributes = stringMap(rule, 'android.intentFilters.data');
          for (final key in attributes.keys) {
            if (!RegExp(r'^[A-Za-z][A-Za-z0-9]*$').hasMatch(key)) {
              throw FormatException(
                'Invalid Android intent-filter attribute: $key.',
              );
            }
          }
          builder.element(
            'data',
            attributes: {
              for (final entry in attributes.entries)
                'android:${entry.key}': entry.value,
            },
          );
        }
      },
    );
    activity.children.add(builder.buildFragment().childElements.single.copy());
  }
}

File appFile(Directory root, String reference) {
  final path = p.normalize(
    p.isAbsolute(reference) ? reference : p.join(root.path, reference),
  );
  final file = File(path);
  if (!file.existsSync()) {
    throw FormatException('App file not found: $reference.');
  }
  return file;
}

Map<String, Map<String, Object?>> readLocales(
  Directory app,
  FuseConfig config,
) {
  final locales = <String, Map<String, Object?>>{};
  for (final entry in config.locales.entries) {
    if (!RegExp(
      r'^[A-Za-z]{2,8}(?:[-_][A-Za-z0-9]{1,8})*$',
    ).hasMatch(entry.key)) {
      throw FormatException('Invalid locale identifier: ${entry.key}.');
    }
    final value = entry.value;
    locales[entry.key.replaceAll('_', '-')] = objectMap(
      value is String
          ? jsonDecode(appFile(app, value).readAsStringSync())
          : value,
      'locales.${entry.key}',
    );
  }
  return locales;
}

Map<String, Object?> _platformLocale(
  Map<String, Object?> source,
  String platform,
) => {
  for (final entry in source.entries)
    if (entry.key != 'android' && entry.key != 'ios') entry.key: entry.value,
  ...objectMap(source[platform], 'locales.$platform'),
};

Map<String, Map<String, String>> androidLocalizedStrings(
  Map<String, Map<String, Object?>> locales,
) {
  const languageAliases = {'he': 'iw', 'id': 'in', 'yi': 'ji'};
  final localized = <String, Map<String, String>>{};
  for (final entry in locales.entries) {
    final settings = _platformLocale(entry.value, 'android');
    final title =
        settings['app_name'] ??
        settings['CFBundleDisplayName'] ??
        settings['name'];
    final parts = entry.key.split('-');
    final language = parts.first.toLowerCase();
    final qualifier = [
      languageAliases[language] ?? language,
      ...parts.skip(1),
    ].join('+');
    final strings = {
      for (final value in settings.entries)
        if (_localizedScalar(value.value) &&
            RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(value.key))
          value.key: '${value.value}',
      if (title is String) 'app_name': title,
    };
    if (strings.isNotEmpty) localized['values-b+$qualifier'] = strings;
  }
  return localized;
}

bool _localizedScalar(Object? value) =>
    value is String || value is num || value is bool;

void writeAndroidLocales(
  Directory native,
  Map<String, Map<String, String>> locales,
) {
  for (final entry in locales.entries) {
    final file = nativeFile(
      native,
      'app/src/main/res/${entry.key}/strings.xml',
      create: true,
    );
    final document = XmlDocument.parse(
      file.existsSync() ? file.readAsStringSync() : '<resources/>',
    );
    for (final setting in entry.value.entries) {
      setAndroidString(document, setting.key, setting.value);
    }
    file.parent.createSync(recursive: true);
    file.writeAsStringSync('${document.toXmlString(pretty: true)}\n');
  }
}

/// Adds default resources for translated keys that have no native default.
void writeAndroidLocaleFallbacks(
  Directory native,
  Map<String, Map<String, String>> locales,
) {
  const resources = 'app/src/main/res/values';
  final generated = nativeFile(
    native,
    '$resources/fuse_locale_fallbacks.xml',
    create: true,
  );
  final exists = generated.existsSync();
  if (locales.isEmpty && !exists) return;
  final defaults = <String>{...?locales['values']?.keys};
  final directory = generated.parent;
  if (directory.existsSync()) {
    for (final file
        in directory.listSync(followLinks: false).whereType<File>()) {
      if (file.path == generated.path || !file.path.endsWith('.xml')) continue;
      final xml = XmlDocument.parse(file.readAsStringSync());
      for (final element in xml.rootElement.childElements) {
        if ((element.name.local == 'string' ||
                (element.name.local == 'item' &&
                    element.getAttribute('type') == 'string')) &&
            element.getAttribute('name') != null) {
          defaults.add(element.getAttribute('name')!);
        }
      }
    }
  }
  final translations = [
    if (locales['values-b+en'] case final english?) english,
    for (final entry in locales.entries)
      if (entry.key != 'values' && entry.key != 'values-b+en') entry.value,
  ];
  final fallback = <String, String>{};
  for (final translated in translations) {
    for (final entry in translated.entries) {
      if (!defaults.contains(entry.key)) {
        fallback.putIfAbsent(entry.key, () => entry.value);
      }
    }
  }
  final xml = XmlDocument.parse(
    '<resources xmlns:tools="http://schemas.android.com/tools" tools:ignore="MissingTranslation"/>',
  );
  for (final entry in fallback.entries) {
    setAndroidString(xml, entry.key, entry.value);
  }
  if (exists) {
    final previous = XmlDocument.parse(generated.readAsStringSync());
    for (final string in previous.rootElement.findElements('string')) {
      final name = string.getAttribute('name');
      if (name != null &&
          !fallback.containsKey(name) &&
          !defaults.contains(name)) {
        xml.rootElement.children.add(string.copy());
      }
    }
  }
  if (xml.rootElement.childElements.isEmpty) {
    if (exists) generated.deleteSync();
    return;
  }
  directory.createSync(recursive: true);
  generated.writeAsStringSync('${xml.toXmlString(pretty: true)}\n');
}

void applyIosResources(
  Directory app,
  Directory native,
  IosProject project,
  FuseConfig config,
  Map<String, Map<String, Object?>> locales, {
  required String appFolder,
}) {
  if (config.ios.privacyManifests.isNotEmpty) {
    final appManifest = '$appFolder/PrivacyInfo.xcprivacy';
    const generated = 'Fuse/PrivacyInfo.xcprivacy';
    final relative =
        nativeFile(native, appManifest, create: true).existsSync()
            ? appManifest
            : generated;
    final file = nativeFile(native, relative, create: true);
    final existing =
        file.existsSync()
            ? decodePlist(file.readAsStringSync())
            : <String, Object?>{};
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(
      encodePlist(mergePrivacyManifests(existing, config.ios.privacyManifests)),
    );
    project.addResource(relative, 'text.xml');
  }
  if (config.ios.googleServicesFile case final source?) {
    const relative = 'Fuse/GoogleService-Info.plist';
    final file = nativeFile(native, relative, create: true);
    file.parent.createSync(recursive: true);
    appFile(app, source).copySync(file.path);
    project.addResource(relative, 'text.plist.xml');
  }
  final localizations = <String, Map<String, String>>{};
  for (final entry in locales.entries) {
    final settings = _platformLocale(entry.value, 'ios');
    final localizable = objectMap(
      settings.remove('Localizable.strings'),
      'locales.${entry.key}.ios.Localizable.strings',
    );
    for (final (name, values) in [
      ('InfoPlist.strings', settings),
      ('Localizable.strings', localizable),
    ]) {
      final strings = StringBuffer();
      for (final setting in values.entries.where(
        (e) => _localizedScalar(e.value),
      )) {
        strings.writeln(
          '${jsonEncode(setting.key)} = ${jsonEncode('${setting.value}')};',
        );
      }
      if (strings.isEmpty) continue;
      final relative = 'Fuse/${entry.key}.lproj/$name';
      final file = nativeFile(native, relative, create: true);
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(strings.toString());
      (localizations[name] ??= {})[entry.key] = relative;
    }
  }
  for (final entry in localizations.entries) {
    project.addLocalizations(entry.value, name: entry.key);
  }
}

/// Extends existing declarations while keeping identity keys unique.
Map<String, Object?> mergePrivacyManifests(
  Map<String, Object?> existing,
  Map<String, Object?> additions,
) {
  List<Map<String, Object?>> mergeSection(
    String section,
    String identity,
    String details,
  ) {
    final entries = <String, Map<String, Object?>>{};
    for (final value in [
      ...listValue(existing[section], section),
      ...listValue(additions[section], section),
    ]) {
      final record = objectMap(value, section);
      final name = stringValue(record[identity], identity);
      if (name == null) throw FormatException('$section requires $identity.');
      final previous = entries[name];
      entries[name] =
          previous == null
              ? record
              : {
                ...previous,
                details:
                    {
                      ...stringList(previous[details], details),
                      ...stringList(record[details], details),
                    }.toList(),
              };
    }
    return entries.values.toList();
  }

  const api = 'NSPrivacyAccessedAPITypes';
  const data = 'NSPrivacyCollectedDataTypes';
  const domains = 'NSPrivacyTrackingDomains';
  const tracking = 'NSPrivacyTracking';
  return {
    ...existing,
    ...additions,
    api: mergeSection(
      api,
      'NSPrivacyAccessedAPIType',
      'NSPrivacyAccessedAPITypeReasons',
    ),
    data: mergeSection(
      data,
      'NSPrivacyCollectedDataType',
      'NSPrivacyCollectedDataTypePurposes',
    ),
    domains:
        {
          ...stringList(existing[domains], domains),
          ...stringList(additions[domains], domains),
        }.toList(),
    tracking:
        boolValue(additions[tracking] ?? existing[tracking], tracking) ?? false,
  };
}

void applyAndroidGoogleServices(
  Directory app,
  Directory native,
  String reference,
) {
  const plugin = 'com.google.gms.google-services';
  const version = '4.4.4';
  final source = appFile(app, reference);
  final settings = gradleFile(native, 'settings.gradle');
  final project = gradleFile(native, 'build.gradle');
  final module = gradleFile(native, 'app/build.gradle');
  final moduleText = module.readAsStringSync();
  final settingsText = settings.existsSync() ? settings.readAsStringSync() : '';
  final projectText = project.existsSync() ? project.readAsStringSync() : '';

  String insert(String source, int start, String line) =>
      source.replaceRange(start, start, '\n    $line\n');
  final settingsPlugins = gradleBlock(settingsText, 'plugins');
  final projectPlugins = gradleBlock(projectText, 'plugins');
  final modulePlugins = gradleBlock(moduleText, 'plugins');
  const artifact = 'com.google.gms:google-services';
  if (!settingsText.contains(plugin) &&
      !projectText.contains(plugin) &&
      !projectText.contains(artifact)) {
    final host = settingsPlugins != null ? settings : project;
    final plugins = settingsPlugins ?? projectPlugins;
    final kotlin = host.path.endsWith('.kts');
    if (plugins != null) {
      final line =
          kotlin
              ? 'id("$plugin") version "$version" apply false'
              : "id '$plugin' version '$version' apply false";
      host.writeAsStringSync(
        insert(
          host == settings ? settingsText : projectText,
          plugins.start,
          line,
        ),
      );
    } else {
      final buildscript = gradleBlock(projectText, 'buildscript');
      final dependencies =
          buildscript == null
              ? null
              : gradleBlock(
                projectText,
                'dependencies',
                start: buildscript.start,
                end: buildscript.end,
              );
      if (dependencies == null) {
        throw FormatException(
          'Add the Google Services plugin to ${project.path} or ${settings.path}.',
        );
      }
      final line =
          kotlin
              ? 'classpath("$artifact:$version")'
              : "classpath '$artifact:$version'";
      project.writeAsStringSync(insert(projectText, dependencies.start, line));
    }
  }
  if (!moduleText.contains(plugin)) {
    final kotlin = module.path.endsWith('.kts');
    if (modulePlugins != null) {
      final line = kotlin ? 'id("$plugin")' : "id '$plugin'";
      module.writeAsStringSync(insert(moduleText, modulePlugins.start, line));
    } else {
      final line =
          kotlin ? 'apply(plugin = "$plugin")' : "apply plugin: '$plugin'";
      module.writeAsStringSync('$moduleText\n$line\n');
    }
  }
  source.copySync(
    nativeFile(native, 'app/google-services.json', create: true).path,
  );
}
