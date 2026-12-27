import 'package:flutter_test/flutter_test.dart';
import 'package:fuse_live_activities/src/extension.dart';
import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';

void main() {
  String attach(String input, {String? bundle, String? custom}) {
    final project = Pbxproj.parse(input, path: 'project.pbxproj');
    attachExtension(project, const FuseConfig(), bundle, custom);
    return project.toString();
  }

  test('replaces standalone sources without changing host or flavors', () {
    final first = attach(_project);
    final second = attach(first);
    expect(
      RegExp('path = FuseLive/HostIntent.swift;').allMatches(second),
      hasLength(1),
    );
    expect(RegExp('name = FuseLive;').allMatches(second), hasLength(2));
    expect(second, contains('dev.example.beta.FuseLive'));
    expect(second, contains('IPHONEOS_DEPLOYMENT_TARGET = 16.1'));
    final custom = attach(second, custom: '../lib/Tea.swift');
    expect(custom, contains('../lib/Tea.swift'));
    expect(custom, isNot(contains('Presentation.swift')));
    expect(
      () => attach(_project, bundle: 'HomeWidgets'),
      throwsFormatException,
    );
  });

  test('adds shared sources to the existing extension exactly once', () {
    final shared = _project
        .replaceFirst(
          'RUNNER /* Runner */,',
          'RUNNER /* Runner */, F05EF05E1234 /* HomeWidgets */,',
        )
        .replaceFirst('ROOT = {', '''
      F05EF05E1234 = {
        isa = PBXNativeTarget;
        name = HomeWidgets;
        productType = "com.apple.product-type.app-extension";
        buildPhases = (WIDGETS /* Sources */,);
      };
      WIDGETS = { isa = PBXSourcesBuildPhase; files = (); };
      ROOT = {''');
    final first = attach(shared, bundle: 'HomeWidgets');
    final second = attach(first, bundle: 'HomeWidgets');
    expect(
      RegExp('path = FuseLive/Model.swift;').allMatches(second),
      hasLength(1),
    );
    expect(second, isNot(contains('FuseLive.appex')));
    expect(second, contains('HomeWidgets'));
  });
}

const _project = r'''
// !$*UTF8*$!
{
	archiveVersion = 1;
	objects = {
		GENERATED /* Generated.xcconfig */ = {
			isa = PBXFileReference;
			path = Flutter/Generated.xcconfig;
		};
		MAIN = {
			isa = PBXGroup;
			children = (
				PRODUCTS /* Products */,
			);
		};
		PRODUCTS /* Products */ = {
			isa = PBXGroup;
			children = (
			);
		};
		RUNNER = {
			isa = PBXNativeTarget;
			buildConfigurationList = LIST;
			buildPhases = (
				SOURCES /* Sources */,
                THIN /* Thin Binary */,
			);
			dependencies = (
			);
			name = Runner;
			productType = "com.apple.product-type.application";
		};
		SOURCES /* Sources */ = { isa = PBXSourcesBuildPhase; files = (); };
        THIN /* Thin Binary */ = {
			isa = PBXShellScriptBuildPhase;
			name = "Thin Binary";
		};
		LIST = {
			isa = XCConfigurationList;
			buildConfigurations = (
				RELEASE /* Release */,
				BETA /* Release-beta */,
			);
		};
		RELEASE /* Release */ = {
			isa = XCBuildConfiguration;
			buildSettings = {
				PRODUCT_BUNDLE_IDENTIFIER = dev.example;
			};
			name = Release;
		};
		BETA /* Release-beta */ = {
			isa = XCBuildConfiguration;
			buildSettings = {
				PRODUCT_BUNDLE_IDENTIFIER = dev.example.beta;
			};
			name = "Release-beta";
		};
		ROOT = {
			isa = PBXProject;
			mainGroup = MAIN;
			productRefGroup = PRODUCTS;
			targets = (
				RUNNER /* Runner */,
			);
		};
	};
	rootObject = ROOT;
}
''';
