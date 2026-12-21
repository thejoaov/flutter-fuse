import 'dart:convert';
import 'dart:io';

import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';
import 'package:path/path.dart' as p;

import 'gradle.dart';
import 'native_providers.dart' show gradleFile, nativeFile;

/// Applies declarative Android settings before plugin Gradle mods read them.
void applyAndroidBuildProperties(
  Directory native,
  AndroidBuildProperties config,
) {
  final module = gradleFile(native, 'app/build.gradle');
  final kotlin = module.path.endsWith('.kts');
  final androidValues = {
    if (config.compileSdkVersion case final value?)
      kotlin ? 'compileSdk' : 'compileSdkVersion': '$value',
    if (config.buildToolsVersion case final value?)
      'buildToolsVersion': jsonEncode(value),
  };
  final defaultValues = {
    if (config.minSdkVersion case final value?)
      kotlin ? 'minSdk' : 'minSdkVersion': '$value',
    if (config.targetSdkVersion case final value?)
      kotlin ? 'targetSdk' : 'targetSdkVersion': '$value',
  };
  final releaseValues = {
    if (config.enableMinifyInReleaseBuilds case final value?)
      kotlin ? 'isMinifyEnabled' : 'minifyEnabled': '$value',
    if (config.enableShrinkResourcesInReleaseBuilds case final value?)
      kotlin ? 'isShrinkResources' : 'shrinkResources': '$value',
  };
  final rules = config.extraProguardRules;
  if (androidValues.isNotEmpty ||
      defaultValues.isNotEmpty ||
      releaseValues.isNotEmpty ||
      rules != null) {
    final original = module.readAsStringSync();
    var source = original;
    ({int start, int end}) requireBlock(
      String name, {
      ({int start, int end})? inside,
    }) =>
        gradleBlock(
          source,
          name,
          start: inside?.start ?? 0,
          end: inside?.end,
        ) ??
        (throw FormatException(
          '${p.basename(module.path)} needs a $name block for buildProperties.',
        ));
    if (androidValues.isNotEmpty) {
      source = rewriteGradleProperties(
        source,
        requireBlock('android'),
        androidValues,
        insertMissing: true,
        aliases: {
          (kotlin ? 'compileSdkVersion' : 'compileSdk'):
              (kotlin ? 'compileSdk' : 'compileSdkVersion'),
        },
      );
    }
    if (defaultValues.isNotEmpty) {
      final defaults = requireBlock(
        'defaultConfig',
        inside: requireBlock('android'),
      );
      source = rewriteGradleProperties(
        source,
        defaults,
        defaultValues,
        insertMissing: true,
        aliases: {
          (kotlin ? 'minSdkVersion' : 'minSdk'):
              (kotlin ? 'minSdk' : 'minSdkVersion'),
          (kotlin ? 'targetSdkVersion' : 'targetSdk'):
              (kotlin ? 'targetSdk' : 'targetSdkVersion'),
        },
      );
    }
    if (releaseValues.isNotEmpty || rules != null) {
      ({int start, int end}) release() => requireBlock(
        'release',
        inside: requireBlock('buildTypes', inside: requireBlock('android')),
      );
      source = rewriteGradleProperties(
        source,
        release(),
        releaseValues,
        insertMissing: true,
      );
      if (rules != null) {
        const proguard = 'fuse-proguard-rules.pro';
        if (!source
            .substring(release().start, release().end)
            .contains(proguard)) {
          final block = release();
          source = source.replaceRange(
            block.start,
            block.start,
            '\n            proguardFile("$proguard")',
          );
        }
        nativeFile(
          native,
          'app/$proguard',
          create: true,
        ).writeAsStringSync('${rules.trimRight()}\n');
      }
    }
    if (source != original) module.writeAsStringSync(source);
  }
  if (config.extraMavenRepos.isNotEmpty) {
    _applyMavenRepositories(native, config.extraMavenRepos);
  }
}

void _applyMavenRepositories(Directory native, List<String> urls) {
  final settings = gradleFile(native, 'settings.gradle');
  final project = gradleFile(native, 'build.gradle');
  var file = settings;
  var source = settings.existsSync() ? settings.readAsStringSync() : '';
  var container = gradleBlock(source, 'dependencyResolutionManagement');
  if (container == null) {
    file = project;
    source = project.readAsStringSync();
    container = gradleBlock(source, 'allprojects');
  }
  if (container == null) {
    throw FormatException('${file.path} has no dependency repositories block.');
  }
  final repositoryBlock = gradleBlock(
    source,
    'repositories',
    start: container.start,
    end: container.end,
  );
  final existing =
      repositoryBlock == null
          ? ''
          : source.substring(repositoryBlock.start, repositoryBlock.end);
  final lines = <String>[];
  for (final url in urls.toSet()) {
    final parsed = Uri.tryParse(url);
    if (parsed == null ||
        !const {'https', 'http', 'file'}.contains(parsed.scheme) ||
        parsed.userInfo.isNotEmpty ||
        (parsed.scheme != 'file' && parsed.host.isEmpty)) {
      throw const FormatException(
        'extraMavenRepos must contain absolute HTTP(S) or file URLs without credentials.',
      );
    }
    final quoted = jsonEncode(url).replaceAll(r'$', r'\$');
    if (existing.contains(quoted) || existing.contains("'$url'")) continue;
    lines.add(
      '        maven { url = uri($quoted)${parsed.scheme == 'http' ? '; ${file.path.endsWith('.kts') ? 'isAllowInsecureProtocol' : 'allowInsecureProtocol'} = true' : ''} }',
    );
  }
  if (lines.isEmpty) return;
  final offset = repositoryBlock?.end ?? container.end;
  final addition =
      repositoryBlock == null
          ? '    repositories {\n${lines.join('\n')}\n    }'
          : lines.join('\n');
  file.writeAsStringSync(source.replaceRange(offset, offset, '\n$addition\n'));
}

/// Updates the selected target without duplicating a pod on incremental runs.
String applyIosBuildProperties(
  String source,
  IosBuildProperties config,
  String target,
) {
  if (!config.needsPodfile) return source;
  final declaration = RegExp(
    "^( *)target[ \\t]+(['\"])${RegExp.escape(target)}\\2[ \\t]+do[ \\t]*(?:#[^\\n]*)?\$",
    multiLine: true,
  ).firstMatch(source);
  if (declaration == null) {
    throw FormatException(
      'No Podfile target "$target" for buildProperties.ios.',
    );
  }
  final indent = declaration[1]!;
  final end =
      RegExp(
        '^$indent'
        r'end[ \t]*(?:#[^\n]*)?$',
        multiLine: true,
      ).allMatches(source, declaration.end).firstOrNull;
  if (end == null) {
    throw FormatException('Podfile target "$target" is incomplete.');
  }
  var body = source.substring(declaration.end, end.start);
  final padding =
      RegExp(r'^([ \t]+)[^ \t#\r\n]', multiLine: true)
          .allMatches(body)
          .map((match) => match[1]!)
          .fold<String?>(
            null,
            (shortest, candidate) =>
                shortest == null || candidate.length < shortest.length
                    ? candidate
                    : shortest,
          ) ??
      '$indent  ';
  final managed = RegExp(
    '^$padding# Fuse extra pods\\n[\\s\\S]*?^$padding# End Fuse extra pods\\n',
    multiLine: true,
  );
  body = body.replaceFirst(managed, '');
  final injected = <String>[];
  if (config.useFrameworks case final linkage?) {
    if (!const {'static', 'dynamic'}.contains(linkage)) {
      throw const FormatException(
        'buildProperties.ios.useFrameworks must be static or dynamic.',
      );
    }
    final command = "${padding}use_frameworks! :linkage => :$linkage";
    final setting = RegExp(
      '^$padding'
      r'use_frameworks![^\n]*$',
      multiLine: true,
    );
    if (setting.hasMatch(body)) {
      body = body.replaceFirst(setting, command);
    } else {
      injected.add(command);
    }
  }
  final extra = <String>[];
  final names = <String>{};
  for (final pod in config.extraPods) {
    if (!RegExp(r'^[a-zA-Z0-9_.+/-]+$').hasMatch(pod.name) ||
        !names.add(pod.name)) {
      throw FormatException(
        'Invalid or duplicate extra pod name: ${pod.name}.',
      );
    }
    final name = RegExp(
      "^\\s*pod[ \\t]+(['\"])${RegExp.escape(pod.name)}\\1(?:[ \\t]*,|[ \\t]*\$)",
      multiLine: true,
    );
    if (!name.hasMatch(body)) extra.add('$padding${_podDeclaration(pod)}');
  }
  if (extra.isNotEmpty) {
    injected.insertAll(0, [
      '$padding# Fuse extra pods',
      ...extra,
      '$padding# End Fuse extra pods',
    ]);
  }
  if (injected.isNotEmpty) body = '\n${injected.join('\n')}$body';
  return source.replaceRange(declaration.end, end.start, body);
}

String _rubyString(String input) =>
    "'${input.replaceAll(r'\', r'\\').replaceAll("'", r"\'")}'";

String _podDeclaration(IosPodDependency pod) {
  final values = {
    'path': pod.path,
    'podspec': pod.podspec,
    'source': pod.source,
    'git': pod.git,
    'branch': pod.branch,
    'tag': pod.tag,
    'commit': pod.commit,
  };
  final arguments = [
    _rubyString(pod.name),
    if (pod.version case final version?) _rubyString(version),
    for (final entry in values.entries)
      if (entry.value case final value?)
        ':${entry.key} => ${_rubyString(value)}',
    if (pod.configurations.isNotEmpty)
      ':configurations => [${pod.configurations.map(_rubyString).join(', ')}]',
    if (pod.modularHeaders case final value?) ':modular_headers => $value',
  ];
  return 'pod ${arguments.join(', ')}';
}
