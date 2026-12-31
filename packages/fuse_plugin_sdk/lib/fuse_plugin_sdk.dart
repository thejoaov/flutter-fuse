/// Configuration and native mods for Flutter prebuild.
library;

import 'dart:async';
import 'dart:io';

import 'package:xcode_parser/xcode_parser.dart';
import 'package:xml/xml.dart';

export 'package:xcode_parser/xcode_parser.dart';

export 'src/android_sources.dart';
export 'src/native_sources.dart';
export 'src/xcode.dart';

part 'src/mods.dart';
part 'src/build_properties.dart';

/// The platform projects Fuse can generate.
enum FusePlatform { android, ios }

/// The app's allowed interface orientations.
enum FuseOrientation { system, portrait, landscape }

/// Normalized app configuration shared by all input formats.
final class FuseConfig {
  /// Creates an app configuration.
  const FuseConfig({
    this.name,
    this.version,
    this.schemes = const [],
    this.orientation,
    this.android = const AndroidConfig(),
    this.ios = const IosConfig(),
    this.platforms = const [FusePlatform.android, FusePlatform.ios],
    this.plugins = const [],
    this.extra = const {},
    this.icon,
    this.splash,
    this.locales = const {},
    this.primaryColor,
    this.autolinkingExclude = const [],
    this.buildProperties = const FuseBuildProperties(),
  });

  /// The launcher display name.
  final String? name;

  /// The user-facing release version.
  final String? version;

  /// URL schemes shared by the selected mobile platforms.
  final List<String> schemes;

  /// The interface orientation requested by the app.
  final FuseOrientation? orientation;

  /// The Android app settings.
  final AndroidConfig android;

  /// The iOS app settings.
  final IosConfig ios;

  /// The enabled native projects.
  final List<FusePlatform> platforms;

  /// The ordered plugin registrations.
  final List<PluginRegistration> plugins;

  /// Additional data available to config plugins.
  final Map<String, Object?> extra;

  /// App-relative launcher artwork shared by both platforms.
  final String? icon;

  /// Native launch screen settings.
  final SplashConfig? splash;

  /// Locale names mapped to settings objects or JSON file paths.
  final Map<String, Object?> locales;

  /// Primary color for the Android host application theme.
  final String? primaryColor;

  /// Native plugin packages excluded from automatic Fuse discovery.
  final List<String> autolinkingExclude;

  /// Declarative Android and iOS toolchain settings.
  final FuseBuildProperties buildProperties;

  /// The effective deployment target used for Xcode and CocoaPods.
  String? get iosDeploymentTarget =>
      ios.deploymentTarget ?? buildProperties.ios.deploymentTarget;

  /// Returns a copy with the supplied settings replaced.
  FuseConfig copyWith({
    String? name,
    String? version,
    List<String>? schemes,
    FuseOrientation? orientation,
    AndroidConfig? android,
    IosConfig? ios,
    List<FusePlatform>? platforms,
    List<PluginRegistration>? plugins,
    Map<String, Object?>? extra,
    String? icon,
    SplashConfig? splash,
    Map<String, Object?>? locales,
    String? primaryColor,
    List<String>? autolinkingExclude,
    FuseBuildProperties? buildProperties,
  }) => FuseConfig(
    name: name ?? this.name,
    version: version ?? this.version,
    schemes: schemes ?? this.schemes,
    orientation: orientation ?? this.orientation,
    android: android ?? this.android,
    ios: ios ?? this.ios,
    platforms: platforms ?? this.platforms,
    plugins: plugins ?? this.plugins,
    extra: extra ?? this.extra,
    icon: icon ?? this.icon,
    splash: splash ?? this.splash,
    locales: locales ?? this.locales,
    primaryColor: primaryColor ?? this.primaryColor,
    autolinkingExclude: autolinkingExclude ?? this.autolinkingExclude,
    buildProperties: buildProperties ?? this.buildProperties,
  );
}

/// Android application settings.
final class AndroidConfig {
  /// Creates Android application settings.
  const AndroidConfig({
    this.package,
    this.schemes = const [],
    this.versionCode,
    this.permissions = const [],
    this.iconResources,
    this.iconResource,
    this.roundIconResource,
    this.blockedPermissions = const [],
    this.intentFilters = const [],
    this.allowBackup,
    this.predictiveBackGestureEnabled,
    this.softwareKeyboardLayoutMode,
    this.googleServicesFile,
    this.icon,
    this.adaptiveIcon = const {},
    this.splash,
  });

  /// The Android application ID and namespace.
  final String? package;

  /// Additional Android URL schemes.
  final List<String> schemes;

  /// The Android build number.
  final int? versionCode;

  /// Permissions to declare in the main manifest.
  final List<String> permissions;

  /// The app-relative directory containing imported Android icon resources.
  final String? iconResources;

  /// The imported Android icon resource reference.
  final String? iconResource;

  /// The imported Android round icon resource reference.
  final String? roundIconResource;

  /// Permissions to remove during Android manifest merging.
  final List<String> blockedPermissions;

  /// Additional Android activity intent filters.
  final List<Map<String, Object?>> intentFilters;

  /// Whether Android may back up application data.
  final bool? allowBackup;

  /// Whether Android may use predictive back callbacks.
  final bool? predictiveBackGestureEnabled;

  /// Keyboard adjustment mode, pan or resize.
  final String? softwareKeyboardLayoutMode;

  /// App-relative Google Services JSON file.
  final String? googleServicesFile;

  /// App-relative Android icon artwork.
  final String? icon;

  /// Android adaptive foreground, background and monochrome artwork.
  final Map<String, String> adaptiveIcon;

  /// Platform-specific Android launch screen settings.
  final SplashConfig? splash;

  /// Returns these platform settings with an explicit application identifier.
  AndroidConfig withIdentifier(String identifier) => AndroidConfig(
    package: identifier,
    schemes: schemes,
    versionCode: versionCode,
    permissions: permissions,
    iconResources: iconResources,
    iconResource: iconResource,
    roundIconResource: roundIconResource,
    blockedPermissions: blockedPermissions,
    intentFilters: intentFilters,
    allowBackup: allowBackup,
    predictiveBackGestureEnabled: predictiveBackGestureEnabled,
    softwareKeyboardLayoutMode: softwareKeyboardLayoutMode,
    googleServicesFile: googleServicesFile,
    icon: icon,
    adaptiveIcon: adaptiveIcon,
    splash: splash,
  );
}

/// iOS application settings.
final class IosConfig {
  /// Creates iOS application settings.
  const IosConfig({
    this.bundleIdentifier,
    this.target,
    this.schemes = const [],
    this.buildNumber,
    this.appleTeamId,
    this.infoPlist = const {},
    this.iconSet,
    this.entitlements = const {},
    this.associatedDomains = const [],
    this.privacyManifests = const {},
    this.googleServicesFile,
    this.supportsTablet,
    this.requireFullScreen,
    this.usesNonExemptEncryption,
    this.deploymentTarget,
    this.icon,
    this.splash,
    this.iconAppearances = const {},
    this.isTabletOnly,
    this.version,
    this.userInterfaceStyle,
  });

  /// The bundle identifier of the main application target.
  final String? bundleIdentifier;

  /// The application target in a custom Xcode project.
  final String? target;

  /// Additional iOS URL schemes.
  final List<String> schemes;

  /// The value for CFBundleVersion.
  final String? buildNumber;

  /// The Apple development team used for signing the native project.
  final String? appleTeamId;

  /// Values to insert into the app's Info.plist dictionary.
  final Map<String, Object?> infoPlist;

  /// The app-relative directory containing an imported AppIcon asset set.
  final String? iconSet;

  /// Entitlement values applied before plugin mods.
  final Map<String, Object?> entitlements;

  /// Domains supported by Universal Links.
  final List<String> associatedDomains;

  /// Privacy declarations to include in the application target.
  final Map<String, Object?> privacyManifests;

  /// App-relative Google Services property list.
  final String? googleServicesFile;

  /// Whether the app supports iPad.
  final bool? supportsTablet;

  /// Whether the app requires an entire iPad screen.
  final bool? requireFullScreen;

  /// The declared export compliance setting.
  final bool? usesNonExemptEncryption;

  /// Minimum iOS deployment version.
  final String? deploymentTarget;

  /// App-relative iOS icon artwork.
  final String? icon;

  /// Platform-specific iOS launch screen settings.
  final SplashConfig? splash;

  /// iOS 18 icon artwork by appearance (light, dark and tinted).
  final Map<String, String> iconAppearances;

  /// Whether the app is available exclusively on iPad.
  final bool? isTabletOnly;

  /// iOS release version override.
  final String? version;

  /// Native appearance override for iOS.
  final String? userInterfaceStyle;

  /// Returns these platform settings with an explicit application identifier.
  IosConfig withIdentifier(String identifier) => IosConfig(
    bundleIdentifier: identifier,
    target: target,
    schemes: schemes,
    buildNumber: buildNumber,
    appleTeamId: appleTeamId,
    infoPlist: infoPlist,
    iconSet: iconSet,
    entitlements: entitlements,
    associatedDomains: associatedDomains,
    privacyManifests: privacyManifests,
    googleServicesFile: googleServicesFile,
    supportsTablet: supportsTablet,
    requireFullScreen: requireFullScreen,
    usesNonExemptEncryption: usesNonExemptEncryption,
    deploymentTarget: deploymentTarget,
    icon: icon,
    splash: splash,
    iconAppearances: iconAppearances,
    isTabletOnly: isTabletOnly,
    version: version,
    userInterfaceStyle: userInterfaceStyle,
  );
}

/// Scaling modes accepted by native splash configuration.
enum SplashResizeMode { contain, cover, native }

/// Appearance of the native launch screen.
final class SplashConfig {
  const SplashConfig({
    this.image,
    this.backgroundColor,
    this.imageWidth,
    this.resizeMode,
    this.enableFullScreenImageLegacy,
    this.tabletImage,
    this.densityImages = const {},
    this.dark,
  });

  final String? image;
  final String? backgroundColor;
  final int? imageWidth;
  final SplashResizeMode? resizeMode;
  final bool? enableFullScreenImageLegacy;
  final String? tabletImage;
  final Map<String, String> densityImages;
  final SplashConfig? dark;
}

/// Declares the profile catalog before dotenv is loaded. [resolve] runs after it.
final class FuseProject {
  const FuseProject({
    this.config,
    this.profiles = const {},
    this.resolve,
    this.androidStrategy,
    this.iosStrategy,
    this.flavorDimensions = const [],
  });
  final FuseConfig? config;
  final Map<String, FuseProfile> profiles;
  final FuseConfig Function(FuseConfigContext)? resolve;
  final String? androidStrategy;
  final String? iosStrategy;
  final List<String> flavorDimensions;
}

/// Profile overrides follow the same merge rules as the static configuration.
final class FuseProfile {
  const FuseProfile({
    this.name,
    this.extendsProfile,
    this.isAbstract = false,
    this.environment,
    this.identifierSuffix,
    this.devtools,
    this.target,
    this.dartDefines = const {},
    this.android = const {},
    this.ios = const {},
    this.overrides = const {},
  });
  final String? name, extendsProfile, environment, identifierSuffix, target;
  final bool isAbstract;
  final bool? devtools;
  final Map<String, Object?> dartDefines, android, ios, overrides;

  Map<String, Object?> toJson() => {
    ...overrides,
    if (name != null) 'name': name,
    if (extendsProfile != null) 'extends': extendsProfile,
    if (isAbstract) 'abstract': true,
    if (environment != null) 'environment': environment,
    if (identifierSuffix != null) 'identifierSuffix': identifierSuffix,
    if (devtools != null) 'devtools': devtools,
    if (target != null) 'target': target,
    if (dartDefines.isNotEmpty) 'dartDefines': dartDefines,
    if (android.isNotEmpty) 'android': android,
    if (ios.isNotEmpty) 'ios': ios,
  };
}

/// Inputs to the app's synchronous configuration function.
final class FuseConfigContext {
  /// Creates a context from static configuration and the app root.
  const FuseConfigContext({
    required this.config,
    required this.projectRoot,
    this.profile,
    this.environment,
  });

  final String? profile;
  final String? environment;

  /// The normalized static config with defaults applied.
  final FuseConfig config;

  /// The absolute path to the consuming app.
  final String projectRoot;
}

/// An app configuration transform that can register native mods.
typedef ConfigPlugin =
    FuseConfig Function(
      FuseConfig config,
      ModRegistry mods,
      Map<String, Object?> options,
    );

/// A plugin, supplied by reference or by a direct Dart function.
final class PluginRegistration {
  /// Resolves a package or local Dart library from the app.
  const PluginRegistration(this.reference, {this.options = const {}})
    : callback = null;

  /// Registers a Dart function directly.
  const PluginRegistration.direct(this.callback, {this.options = const {}})
    : reference = null;

  /// The package name, package URI or relative Dart file.
  final String? reference;

  /// The function supplied by Dart configuration.
  final ConfigPlugin? callback;

  /// The options passed to this registration.
  final Map<String, Object?> options;
}

/// Information available while a mod runs.
final class ModContext {
  /// Creates the context for a native mod.
  const ModContext({
    required this.projectRoot,
    required this.platform,
    required this.config,
    required this.introspect,
    Directory? platformRoot,
    this.file,
    this.results = const {},
  }) : _platformRoot = platformRoot;

  final Directory? _platformRoot;

  /// The native directory being read or generated.
  Directory get platformRoot =>
      _platformRoot ??
      Directory.fromUri(projectRoot.absolute.uri.resolve('${platform.name}/'));

  /// The native file exposed by the current provider, if it has one.
  final File? file;

  /// Results from providers that have already run on this platform.
  final Map<String, Object?> results;

  /// Supplies the current provider's file to its callbacks.
  ModContext withFile(File file) => ModContext(
    projectRoot: projectRoot,
    platform: platform,
    config: config,
    introspect: introspect,
    platformRoot: platformRoot,
    file: file,
    results: results,
  );

  /// The app directory.
  final Directory projectRoot;

  /// The current target platform.
  final FusePlatform platform;

  /// The final app configuration.
  final FuseConfig config;

  /// Whether results will be reported without writing files.
  final bool introspect;
}

/// Edits a native project outside structured file providers.
typedef NativeAction = FutureOr<void> Function(ModContext context);

/// Transforms a mod provider's result.
typedef ModAction<T> = FutureOr<T> Function(T value, ModContext context);

/// Applies the first registration of [name] during each config evaluation.
ConfigPlugin createRunOncePlugin(
  ConfigPlugin plugin,
  String name, {
  String? version,
}) => (config, mods, options) {
  if (mods.runOnce.containsKey(name)) return config;
  mods.runOnce[name] = version;
  return plugin(config, mods, options);
};
