part of '../fuse_plugin_sdk.dart';

/// Native toolchain settings applied to the generated application.
final class FuseBuildProperties {
  const FuseBuildProperties({
    this.android = const AndroidBuildProperties(),
    this.ios = const IosBuildProperties(),
  });

  final AndroidBuildProperties android;
  final IosBuildProperties ios;
}

/// Gradle and Android SDK settings for the app module.
final class AndroidBuildProperties {
  const AndroidBuildProperties({
    this.minSdkVersion,
    this.targetSdkVersion,
    this.compileSdkVersion,
    this.buildToolsVersion,
    this.enableMinifyInReleaseBuilds,
    this.enableShrinkResourcesInReleaseBuilds,
    this.extraProguardRules,
    this.extraMavenRepos = const [],
  });

  final int? minSdkVersion;
  final int? targetSdkVersion;
  final int? compileSdkVersion;
  final String? buildToolsVersion;
  final bool? enableMinifyInReleaseBuilds;
  final bool? enableShrinkResourcesInReleaseBuilds;
  final String? extraProguardRules;
  final List<String> extraMavenRepos;
}

/// CocoaPods and iOS deployment settings.
final class IosBuildProperties {
  const IosBuildProperties({
    this.deploymentTarget,
    this.useFrameworks,
    this.extraPods = const [],
  });

  final String? deploymentTarget;
  final String? useFrameworks;
  final List<IosPodDependency> extraPods;

  /// Whether a Podfile is required for these settings.
  bool get needsPodfile => useFrameworks != null || extraPods.isNotEmpty;
}

/// An explicit dependency in the app target's Podfile.
final class IosPodDependency {
  const IosPodDependency(
    this.name, {
    this.version,
    this.path,
    this.podspec,
    this.source,
    this.git,
    this.branch,
    this.tag,
    this.commit,
    this.configurations = const [],
    this.modularHeaders,
  });

  final String name;
  final String? version;
  final String? path;
  final String? podspec;
  final String? source;
  final String? git;
  final String? branch;
  final String? tag;
  final String? commit;
  final List<String> configurations;
  final bool? modularHeaders;
}
