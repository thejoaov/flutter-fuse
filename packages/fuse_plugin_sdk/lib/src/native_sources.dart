import '../fuse_plugin_sdk.dart';

/// Compiles native files of the app into the generated projects.
///
/// Files stay where the app has them. Each call replaces what the same owner
/// added in the last prebuild, so a plugin should call each method once.
extension NativeSourceMods on ModRegistry {
  /// Adds the result of [sources] to the iOS application target.
  ///
  /// ```dart
  /// mods.withIosSources(
  ///   'my_plugin',
  ///   (context) => IosSources.collect(context.projectRoot, [
  ///     Directory('${context.projectRoot.path}/native/ios'),
  ///   ], owner: 'my_plugin'),
  /// );
  /// ```
  void withIosSources(
    String owner,
    IosSources Function(ModContext context) sources, {
    String? group,
  }) => withXcodeProject((project, context) {
    XcodeEditor(
      project,
      owner: owner,
      target: context.config.ios.target,
    ).replaceAppSources(sources(context), group: group ?? owner);
    return project;
  });

  /// Adds the result of [sources] to the Android application.
  void withAndroidSources(
    String owner,
    List<AndroidSources> Function(ModContext context) sources,
  ) {
    withAppBuildGradle(
      (gradle, context) => attachAndroidSources(
        gradle,
        sources(context),
        owner: owner,
        root: context.projectRoot,
        native: context.platformRoot,
      ),
    );
    withFinalizedMod(
      FusePlatform.android,
      (context) => linkAndroidSources(
        sources(context),
        owner: owner,
        root: context.projectRoot,
        native: context.platformRoot,
      ),
    );
  }
}
