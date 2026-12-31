/// The Fuse plugin that adds home screen widgets to the native projects.
///
/// Register it as `fuse_widgets` in the app config. Each widget names one
/// source per platform, and the file extension says how it is built:
///
/// ```yaml
/// plugins:
///   - name: fuse_widgets
///     options:
///       appGroup: group.com.example.app
///       widgets:
///         - name: Streak
///           ios: lib/features/streak/streak_widget.dart
///           android: lib/features/streak/StreakWidget.kt
/// ```
library;

import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';

import 'src/android_widget.dart';
import 'src/ios_widget.dart';
import 'src/schema.dart';
import 'src/widget_options.dart';

/// Creates the plugin that adds home screen widgets to the native projects.
///
/// Fuse calls this function when the app config registers `fuse_widgets`. The
/// plugin accepts these options:
///
/// - `widgets`: maps with a `name` and an `ios` source, an `android` source or
///   both. A platform without a source gets no widget.
///   Native widgets list in `data` the names of the `FuseWidgetData` they read.
/// - `iosBundle`: the name of one iOS extension for all the widgets, instead of
///   one per widget.
/// - `appGroup`: the App Group shared by the iOS app and its widgets.
/// - `schema`: a `home_widget_generator` schema to generate on each prebuild.
///
/// Invalid options and sources throw a [FormatException] that names the
/// problem.
///
/// A Dart config can register the plugin by name too:
///
/// ```dart
/// PluginRegistration(
///   'fuse_widgets',
///   options: {
///     'appGroup': 'group.com.example.app',
///     'widgets': [
///       {'name': 'Streak', 'ios': 'lib/streak_widget.dart'},
///     ],
///   },
/// )
/// ```
ConfigPlugin createPlugin() => createRunOncePlugin((config, mods, options) {
  final bundle = config.ios.bundleIdentifier;
  final widgets = options['widgets'];
  final settings = WidgetsOptions.parse({
    if (mods.profile != null &&
        bundle != null &&
        widgets is List<Object?> &&
        widgets.any((w) => w is Map<Object?, Object?> && w['ios'] != null))
      'appGroup': 'group.$bundle',
    ...options,
  });
  mods.fingerprint(
    cacheSafe: true,
    inputs: [
      if (settings.schema case final path?) path,
      for (final widget in settings.widgets)
        for (final preview in widget.previews.values) ...[
          preview.light,
          if (preview.dark case final dark?) dark,
        ],
    ],
    iosInputs: [for (final widget in settings.widgets) ...?widget.ios?.sources],
    androidInputs: [
      for (final widget in settings.widgets) ...[
        ...?widget.android?.sources,
        if (widget.android?.resources case final path?) path,
      ],
    ],
  );

  mods.withXcodeProject((project, context) {
    attachIosWidgets(
      project,
      settings.resolve(context.projectRoot),
      context.config,
      bundle: settings.iosBundle,
    );
    return project;
  });
  mods.withInfoPlist((infoPlist, context) {
    describeIosWidgets(infoPlist, settings);
    return infoPlist;
  });
  if (settings.appGroup case final group?) {
    mods.withEntitlements((entitlements, context) {
      const key = 'com.apple.security.application-groups';
      entitlements[key] =
          {
            ...(entitlements[key] as List<Object?>? ?? const []),
            group,
          }.toList();
      return entitlements;
    });
  }
  mods.withFinalizedMod(
    FusePlatform.ios,
    (context) => writeIosSupportFiles(
      context.platformRoot,
      settings.resolve(context.projectRoot),
      settings.appGroup,
      groupFromPlist: mods.generatedPlatforms.contains(FusePlatform.ios),
      bundle: settings.iosBundle,
    ),
  );

  mods.withAndroidManifest((manifest, context) {
    attachAndroidReceivers(manifest, settings.resolve(context.projectRoot));
    return manifest;
  });
  mods.withAppBuildGradle(
    (gradle, context) => attachAndroidSources(
      gradle,
      androidWidgetSources(settings.resolve(context.projectRoot)),
      owner: 'fuse_widgets',
      root: context.projectRoot,
      native: context.platformRoot,
    ),
  );
  mods.withFinalizedMod(
    FusePlatform.android,
    (context) => writeAndroidSupportFiles(
      context.platformRoot,
      settings.resolve(context.projectRoot),
    ),
  );

  if (settings.schema case final schema?) {
    for (final platform in FusePlatform.values) {
      mods.withFinalizedMod(
        platform,
        (context) => generateFromSchema(context.projectRoot, schema),
      );
    }
  }
  return config;
}, 'fuse_widgets');
