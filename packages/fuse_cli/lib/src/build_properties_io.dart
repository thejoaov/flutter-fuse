part of 'config_io.dart';

FuseBuildProperties _readBuildProperties(Object? value) {
  final map = objectMap(value, 'buildProperties');
  final android = objectMap(map['android'], 'buildProperties.android');
  final ios = objectMap(map['ios'], 'buildProperties.ios');

  int? sdk(String key) {
    final value = android[key];
    if (value == null) return null;
    if (value is int && value > 0) return value;
    throw FormatException(
      'buildProperties.android.$key must be a positive integer.',
    );
  }

  final jars = listValue(
    android['extraMavenRepos'],
    'buildProperties.android.extraMavenRepos',
  );
  return FuseBuildProperties(
    android: AndroidBuildProperties(
      minSdkVersion: sdk('minSdkVersion'),
      targetSdkVersion: sdk('targetSdkVersion'),
      compileSdkVersion: sdk('compileSdkVersion'),
      buildToolsVersion: stringValue(
        android['buildToolsVersion'],
        'buildToolsVersion',
      ),
      enableMinifyInReleaseBuilds: boolValue(
        android['enableMinifyInReleaseBuilds'],
        'enableMinifyInReleaseBuilds',
      ),
      enableShrinkResourcesInReleaseBuilds: boolValue(
        android['enableShrinkResourcesInReleaseBuilds'],
        'enableShrinkResourcesInReleaseBuilds',
      ),
      extraProguardRules: stringValue(
        android['extraProguardRules'],
        'extraProguardRules',
      ),
      extraMavenRepos: [
        for (final repo in jars)
          stringValue(
                repo is Map ? objectMap(repo, 'Maven repository')['url'] : repo,
                'Maven repository URL',
              ) ??
              (throw const FormatException(
                'A Maven repository requires a URL.',
              )),
      ],
    ),
    ios: IosBuildProperties(
      deploymentTarget: stringValue(
        ios['deploymentTarget'],
        'buildProperties.ios.deploymentTarget',
      ),
      useFrameworks: stringValue(
        ios['useFrameworks'],
        'buildProperties.ios.useFrameworks',
      ),
      extraPods:
          listValue(ios['extraPods'], 'buildProperties.ios.extraPods').map((
            value,
          ) {
            final pod = objectMap(value, 'buildProperties.ios.extraPods');
            String? string(String key) =>
                stringValue(pod[key], 'extraPods.$key');
            return IosPodDependency(
              string('name') ??
                  (throw const FormatException(
                    'An extra pod requires a name.',
                  )),
              version: string('version'),
              path: string('path'),
              podspec: string('podspec'),
              source: string('source'),
              git: string('git'),
              branch: string('branch'),
              tag: string('tag'),
              commit: string('commit'),
              configurations: stringList(
                pod['configurations'],
                'extraPods.configurations',
              ),
              modularHeaders: boolValue(
                pod['modularHeaders'],
                'extraPods.modularHeaders',
              ),
            );
          }).toList(),
    ),
  );
}

Map<String, Object?> _buildPropertiesJson(FuseBuildProperties properties) {
  final android = properties.android;
  final ios = properties.ios;
  final androidMap = {
    if (android.minSdkVersion != null) 'minSdkVersion': android.minSdkVersion,
    if (android.targetSdkVersion != null)
      'targetSdkVersion': android.targetSdkVersion,
    if (android.compileSdkVersion != null)
      'compileSdkVersion': android.compileSdkVersion,
    if (android.buildToolsVersion != null)
      'buildToolsVersion': android.buildToolsVersion,
    if (android.enableMinifyInReleaseBuilds != null)
      'enableMinifyInReleaseBuilds': android.enableMinifyInReleaseBuilds,
    if (android.enableShrinkResourcesInReleaseBuilds != null)
      'enableShrinkResourcesInReleaseBuilds':
          android.enableShrinkResourcesInReleaseBuilds,
    if (android.extraProguardRules != null)
      'extraProguardRules': android.extraProguardRules,
    if (android.extraMavenRepos.isNotEmpty)
      'extraMavenRepos': android.extraMavenRepos,
  };
  final iosMap = {
    if (ios.deploymentTarget != null) 'deploymentTarget': ios.deploymentTarget,
    if (ios.useFrameworks != null) 'useFrameworks': ios.useFrameworks,
    if (ios.extraPods.isNotEmpty)
      'extraPods': [
        for (final pod in ios.extraPods)
          {
            'name': pod.name,
            if (pod.version != null) 'version': pod.version,
            if (pod.path != null) 'path': pod.path,
            if (pod.podspec != null) 'podspec': pod.podspec,
            if (pod.source != null) 'source': pod.source,
            if (pod.git != null) 'git': pod.git,
            if (pod.branch != null) 'branch': pod.branch,
            if (pod.tag != null) 'tag': pod.tag,
            if (pod.commit != null) 'commit': pod.commit,
            if (pod.configurations.isNotEmpty)
              'configurations': pod.configurations,
            if (pod.modularHeaders != null)
              'modularHeaders': pod.modularHeaders,
          },
      ],
  };
  return {
    if (androidMap.isNotEmpty) 'android': androidMap,
    if (iosMap.isNotEmpty) 'ios': iosMap,
  };
}
