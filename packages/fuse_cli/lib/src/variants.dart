part of 'prebuild.dart';

typedef VariantRenderer =
    Future<void> Function(Values, FusePlatform, Directory);

Future<void> _render(
  Directory root,
  FuseConfig config,
  ModRegistry mods,
  FusePlatform platform,
  Directory dir,
  Values request,
) async {
  if (platform == FusePlatform.ios &&
      (mods.hasMod(NativeMods.podfile) ||
          config.buildProperties.ios.needsPodfile)) {
    ensurePodfile(dir, request['flutterRoot'] as String?);
  }
  await _applyPlatform(
    root,
    config,
    mods,
    platform,
    directory: dir,
    namespace: request['namespace'] as String?,
  );
}

/// Render from the same template for every flavor. Reusing the first rendered
/// tree would leak permissions, links and artwork into subsequent variants.
Future<void> _generateVariants(
  Directory root,
  Directory template,
  Directory destination,
  FusePlatform platform,
  List<Values> variants,
  ModRegistry mods,
  Values request,
  VariantRenderer? renderSibling,
) async {
  final rendered = <String, Directory>{};
  final configs = <String, FuseConfig>{};
  final staging = <Directory>[];
  try {
    for (final item in variants) {
      final name = item['flavor'] as String;
      final config = readStaticConfig(
        root,
        values: objectMap(item['config'], 'variant'),
      );
      validateIdentifiers(config, [platform]);
      final dir = root.createTempSync('.fuse-${platform.name}-');
      staging.add(dir);
      await copyNativeTree(template, dir);
      if (item.containsKey('selection')) {
        await renderSibling!(item, platform, dir);
      } else {
        await _render(root, config, mods, platform, dir, request);
      }
      rendered[name] = dir;
      configs[name] = config;
    }
    _checkShared(platform, rendered, configs, variants);
    await copyNativeTree(rendered.values.first, destination);
    if (platform == FusePlatform.android) {
      await _androidVariants(destination, variants, rendered, configs, request);
    } else {
      await _iosVariants(destination, rendered, configs);
    }
  } finally {
    for (final dir in staging) {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    }
  }
}

Future<void> _androidVariants(
  Directory dir,
  List<Values> variants,
  Map<String, Directory> rendered,
  Map<String, FuseConfig> configs,
  Values request,
) async {
  final android = objectMap(
    objectMap(request['base'], 'base')['android'],
    'android',
  );
  final dims = stringList(android['flavorDimensions'], 'flavorDimensions');
  final dimensions = dims.isEmpty ? ['profileGroup'] : dims;
  final flavors = <String, String>{};
  for (final item in variants) {
    final name = item['flavor'] as String;
    final selected =
        dims.isEmpty
            ? {'profileGroup': name}
            : stringMap(item['flavors'], 'flavors');
    for (final entry in selected.entries) {
      final previous = flavors[entry.value];
      if (previous != null && previous != entry.key) {
        throw FormatException(
          'Flavor ${entry.value} belongs to two dimensions.',
        );
      }
      if (!RegExp(r'^[a-z][A-Za-z0-9_]*$').hasMatch(entry.value) ||
          const {
            'main',
            'debug',
            'release',
            'profile',
            'test',
            'androidTest',
          }.contains(entry.value)) {
        throw FormatException('Invalid or reserved flavor ${entry.value}.');
      }
      flavors[entry.value] = entry.key;
    }
  }
  final gradle = _gradle(dir);
  final kotlin = gradle.path.endsWith('.kts');
  final source = gradle.readAsStringSync();
  final block =
      gradleBlock(source, 'android') ??
      (throw const FormatException('Missing android block.'));
  if (gradleBlock(
        source,
        'productFlavors',
        start: block.start,
        end: block.end,
      ) !=
      null) {
    throw const FormatException(
      'The template already defines flavors. Use existing.',
    );
  }
  final declarations = StringBuffer(
    '\n    flavorDimensions += ${kotlin ? 'listOf(' : '['}${dimensions.map(jsonEncode).join(', ')}${kotlin ? ')' : ']'}\n    productFlavors {\n',
  );
  for (final entry in flavors.entries) {
    declarations.writeln(
      '        create("${entry.key}") { dimension = "${entry.value}" }',
    );
  }
  declarations.writeln('    }');
  final ids = configs.map(
    (key, config) => MapEntry(
      key,
      config.android.package ??
          (throw FormatException('Missing Android ID for $key.')),
    ),
  );
  final mapping = ids.entries
      .map((e) => '"${e.key}" ${kotlin ? 'to' : ':'} "${e.value}"')
      .join(', ');
  final code =
      kotlin
          ? '''
androidComponents {
    val fuseIds = mapOf($mapping)
    beforeVariants { variant ->
        if (variant.flavorName !in fuseIds.keys) variant.enable = false
    }
    onVariants { variant ->
        variant.applicationId.set(fuseIds.getValue(variant.flavorName!!))
    }
}
'''
          : '''
androidComponents {
    def fuseIds = [$mapping]
    beforeVariants { variant -> if (!fuseIds.containsKey(variant.flavorName)) variant.enable = false }
    onVariants { variant -> variant.applicationId.set(fuseIds[variant.flavorName]) }
}
''';
  gradle.writeAsStringSync(
    '${source.replaceRange(block.start, block.start, declarations.toString())}\n$code',
  );
  final main = p.join(dir.path, 'app/src/main');
  final manifest = File(p.join(main, 'AndroidManifest.xml'));
  manifest.writeAsStringSync(
    '<manifest xmlns:android="http://schemas.android.com/apk/res/android"><application><meta-data android:name="flutterEmbedding" android:value="2"/></application></manifest>\n',
  );
  for (final entry in rendered.entries) {
    final dest = Directory(p.join(dir.path, 'app/src', entry.key))
      ..createSync(recursive: true);
    final from = p.join(entry.value.path, 'app/src/main');
    File(
      p.join(from, 'AndroidManifest.xml'),
    ).copySync(p.join(dest.path, 'AndroidManifest.xml'));
    await copyNativeTree(
      Directory(p.join(from, 'res')),
      Directory(p.join(dest.path, 'res')),
    );
    final firebase = File(p.join(entry.value.path, 'app/google-services.json'));
    if (firebase.existsSync()) {
      firebase.copySync(p.join(dest.path, 'google-services.json'));
    }
  }
  final shared = File(p.join(dir.path, 'app/google-services.json'));
  if (shared.existsSync()) shared.deleteSync();
  Directory(p.join(main, 'res')).deleteSync(recursive: true);
}

Future<void> _iosVariants(
  Directory dir,
  Map<String, Directory> rendered,
  Map<String, FuseConfig> configs,
) async {
  final file = IosProject.findProject(dir)!;
  final project = Pbxproj.parse(file.readAsStringSync(), path: file.path);
  final ios = IosProject(project, targetName: configs.values.first.ios.target);
  final target = IosProject.value(ios.target, 'name')!;
  final schemes = Directory(
    p.join(file.parent.path, 'xcshareddata', 'xcschemes'),
  );
  final template =
      File(p.join(schemes.path, '$target.xcscheme')).readAsStringSync();
  final podfile = File(p.join(dir.path, 'Podfile'));
  final modes = StringBuffer();
  for (final entry in rendered.entries) {
    final flavor = entry.key;
    final variant = entry.value;
    final config = configs[flavor]!;
    final src = IosProject.findProject(variant)!;
    final other = IosProject(
      Pbxproj.parse(src.readAsStringSync(), path: src.path),
      targetName: config.ios.target,
    );
    final folder = Directory(p.join(dir.path, 'Fuse', 'Variants', flavor))
      ..createSync(recursive: true);
    final scheme = template.replaceAllMapped(
      RegExp(r'buildConfiguration\s*=\s*"(Debug|Release|Profile)"'),
      (m) => 'buildConfiguration = "${m[1]}-$flavor"',
    );
    File(p.join(schemes.path, '$flavor.xcscheme')).writeAsStringSync(scheme);
    for (final mode in ['Debug', 'Release', 'Profile']) {
      modes.writeln(
        "  '$mode-$flavor' => :${mode == 'Debug' ? 'debug' : 'release'},",
      );
    }
    final assets = Directory(
      p.join(variant.path, target, 'Assets.xcassets', 'AppIcon.appiconset'),
    );
    if (assets.existsSync()) {
      await copyNativeTree(
        assets,
        Directory(
          p.join(
            dir.path,
            target,
            'Assets.xcassets',
            'AppIcon-$flavor.appiconset',
          ),
        ),
      );
    }
    final storyboard = File(
      p.join(variant.path, target, 'Base.lproj', 'LaunchScreen.storyboard'),
    );
    final separateLaunch = configs.values.any(
      (c) => c.ios.splash != null || c.splash != null,
    );
    if (separateLaunch && storyboard.existsSync()) {
      var xml = storyboard.readAsStringSync();
      for (final (asset, kind) in [
        ('LaunchImage', 'imageset'),
        ('FuseSplashBackground', 'colorset'),
      ]) {
        final catalog = p.join(target, 'Assets.xcassets');
        final folder = Directory(p.join(variant.path, catalog, '$asset.$kind'));
        if (!folder.existsSync()) continue;
        await copyNativeTree(
          folder,
          Directory(p.join(dir.path, catalog, '$asset-$flavor.$kind')),
        );
        xml = xml.replaceAll('"$asset"', '"$asset-$flavor"');
      }
      final relative = 'Fuse/Variants/$flavor/LaunchScreen-$flavor.storyboard';
      File(p.join(dir.path, relative)).writeAsStringSync(xml);
      ios.addResource(relative, 'file.storyboard');
    }
    final firebase = File(
      p.join(variant.path, 'Fuse/GoogleService-Info.plist'),
    );
    if (firebase.existsSync()) {
      firebase.copySync(p.join(folder.path, 'GoogleService-Info.plist'));
    }
    final lists =
        ios.allObjects
            .where((o) => IosProject.value(o, 'isa') == 'XCConfigurationList')
            .toList();
    for (final list in lists) {
      final items = list.find<ListPbx>('buildConfigurations')!;
      final owner =
          ios.allObjects
              .where(
                (o) =>
                    IosProject.value(o, 'buildConfigurationList') == list.uuid,
              )
              .firstOrNull;
      if (owner == null) continue;
      final match = other.allObjects.firstWhere(
        (o) =>
            IosProject.value(o, 'isa') == IosProject.value(owner, 'isa') &&
            IosProject.value(o, 'name') == IosProject.value(owner, 'name'),
      );
      final source =
          other
              .object(IosProject.value(match, 'buildConfigurationList'))
              .find<ListPbx>('buildConfigurations')!;
      for (var i = 0; i < source.length; i++) {
        final ref = source[i];
        final original = other.object(ref.value);
        final mode = IosProject.value(original, 'name')!;
        if (!const {'Debug', 'Release', 'Profile'}.contains(mode)) continue;
        final name = '$mode-$flavor';
        final settings = original.find<MapPbx>('buildSettings')!;
        final copy = original.copyWith(
          uuid: project.generateUuid(),
          comment: name,
        );
        IosProject.set(copy, 'name', name);
        for (final key in ['INFOPLIST_FILE', 'CODE_SIGN_ENTITLEMENTS']) {
          final path = IosProject.value(settings, key);
          if (path == null) continue;
          final input = other.path(variant, path);
          if (!input.existsSync()) continue;
          final relative =
              'Fuse/Variants/$flavor/${p.relative(input.path, from: variant.path)}';
          final dest = nativeFile(dir, relative, create: true);
          dest.parent.createSync(recursive: true);
          input.copySync(dest.path);
          if (separateLaunch &&
              key == 'INFOPLIST_FILE' &&
              owner.uuid == ios.target.uuid) {
            dest.writeAsStringSync(
              dest.readAsStringSync().replaceAll(
                '<string>LaunchScreen</string>',
                '<string>LaunchScreen-$flavor</string>',
              ),
            );
          }
          IosProject.set(settings, key, relative);
        }
        if (owner.uuid == ios.target.uuid) {
          if (assets.existsSync()) {
            IosProject.set(
              settings,
              'ASSETCATALOG_COMPILER_APPICON_NAME',
              'AppIcon-$flavor',
            );
          }
          IosProject.set(settings, 'FUSE_VARIANT', flavor);
        }
        (ios.objects.find<SectionPbx>('XCBuildConfiguration') ?? ios.objects)
            .add(copy);
        items.add(ElementOfListPbx(copy.uuid, comment: name));
      }
    }
  }
  if (podfile.existsSync()) {
    final text = podfile.readAsStringSync();
    podfile.writeAsStringSync(
      text.replaceFirstMapped(
        RegExp(r"project\s+'Runner'\s*,\s*\{"),
        (m) => '${m[0]}\n$modes',
      ),
    );
  }
  for (final obj in ios.allObjects) {
    if (IosProject.value(obj, 'path') == 'Fuse/GoogleService-Info.plist') {
      IosProject.set(
        obj,
        'path',
        r'Fuse/Variants/$(FUSE_VARIANT)/GoogleService-Info.plist',
      );
    }
  }
  file.writeAsStringSync(project.toString());
}

/// A plugin may change a variant resource, but a shared file must have a
/// single meaning. Compare the actual rendered files before replacing the app.
void _checkShared(
  FusePlatform platform,
  Map<String, Directory> trees,
  Map<String, FuseConfig> configs,
  List<Values> variants,
) {
  Map<String, String>? first;
  final ios = platform == FusePlatform.ios;
  for (final entry in trees.entries) {
    final files = fileInventory(entry.value);
    if (ios) {
      final file = IosProject.findProject(entry.value)!;
      final project = IosProject(
        Pbxproj.parse(file.readAsStringSync(), path: file.path),
        targetName: configs[entry.key]!.ios.target,
      );
      final target = IosProject.value(project.target, 'name')!;
      files.removeWhere(
        (path, _) =>
            path.startsWith('$target/Assets.xcassets/AppIcon.appiconset/') ||
            path.startsWith('$target/Assets.xcassets/LaunchImage.imageset/') ||
            path.startsWith(
              '$target/Assets.xcassets/FuseSplashBackground.colorset/',
            ) ||
            path == '$target/Base.lproj/LaunchScreen.storyboard' ||
            path == 'Fuse/GoogleService-Info.plist' ||
            path.endsWith('.xcodeproj/project.pbxproj'),
      );
      for (final object in project.allObjects) {
        final settings = object.find<MapPbx>('buildSettings');
        if (settings == null) continue;
        for (final key in ['INFOPLIST_FILE', 'CODE_SIGN_ENTITLEMENTS']) {
          final path = IosProject.value(settings, key);
          if (path != null) {
            files.remove(
              p.relative(
                project.path(entry.value, path).path,
                from: entry.value.path,
              ),
            );
          }
        }
      }
      final targets =
          project.allObjects
              .where((o) => IosProject.value(o, 'isa') == 'PBXNativeTarget')
              .map((o) => IosProject.value(o, 'name'))
              .toList();
      files['Xcode targets'] = digest(targets);
      files['Firebase integration'] = digest(
        configs[entry.key]!.ios.googleServicesFile != null,
      );
    } else {
      files.removeWhere(
        (path, _) =>
            path.startsWith('app/src/main/res/') ||
            path == 'app/src/main/AndroidManifest.xml' ||
            path == 'app/google-services.json',
      );
      final gradle = _gradle(entry.value);
      files['app/${p.basename(gradle.path)}'] = digest(
        gradle.readAsStringSync().replaceAll(
          RegExp(r'applicationId\s*(?:=\s*)?"[^"]+"'),
          'applicationId',
        ),
      );
    }
    first ??= files;
    for (final path in {...first.keys, ...files.keys}) {
      if (first[path] != files[path]) {
        final profile =
            variants.firstWhere((v) => v['flavor'] == entry.key)['profile'];
        throw FormatException(
          '${variants.first['profile']} and $profile conflict in shared ${platform.name}/$path. Use single.',
        );
      }
    }
  }
}
