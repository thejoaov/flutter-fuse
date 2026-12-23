<p>
  <img alt="Fuse" src="https://raw.githubusercontent.com/thejoaov/flutter-fuse/main/assets/icon.png" width="64" height="64">
</p>

# Fuse widgets

Attach home screen widget code to the Android and iOS projects that [Fuse](https://pub.dev/packages/fuse_cli) generates. Keep the SwiftUI and Glance sources in your app and list the folder in the config. The plugin does the Xcode and Gradle setup on every prebuild.

## Quick start

Add the plugin next to [`fuse_cli`](https://pub.dev/packages/fuse_cli):

```sh
flutter pub add dev:fuse_cli dev:fuse_widgets
```

Create one folder per widget:

```text
widgets/streak/
  ios/                 # Swift files, .xcassets, .xcstrings
  android/
    kotlin/            # or java/
    res/xml/           # the appwidget-provider XML
```

Register the plugin in `fuse.yaml`:

```yaml
plugins:
  - name: fuse_widgets
    options:
      appGroup: group.com.example.app
      widgets:
        - ./widgets/streak
```

Generate the native projects:

```sh
dart run fuse_cli prebuild
```

The native projects reference those files in place. Edits made in Xcode or Android Studio change your sources, so a clean prebuild keeps them. New Swift files need another prebuild.

See the [complete example](https://github.com/thejoaov/flutter-fuse/tree/main/examples/widgets).

## What it sets up

**iOS**

- A WidgetKit extension target embedded in the app, with one build configuration for each app configuration.
- The bundle identifier `<app id>.<widget name>`, plus the team, version and deployment target of the app.
- The extension Info.plist, and the App Group on both the app and the extension.

**Android**

- Source sets for the widget code and resources.
- The receiver in the manifest, found in your sources together with its `appwidget-provider` XML.
- The Compose compiler and Glance, when the sources import `androidx.glance`.

A widget folder can hold only one of the platforms.

## Options

| Option | Description |
| --- | --- |
| `appGroup` | App Group shared by the app and its widgets on iOS. Starts with `group.`. |
| `widgets` | Folder paths, or maps with the fields below. |
| `schema` | A [`home_widget_generator`](https://pub.dev/packages/home_widget_generator) schema file or folder. |

| Widget field | Default |
| --- | --- |
| `path` | Required. |
| `name` | The folder name in PascalCase, ending in `Widget`. Names the Xcode target. |
| `displayName` | The app name. |
| `ios.deploymentTarget` | The app's `ios.deploymentTarget`. |
| `ios.buildSettings` | Extra Xcode build settings for the extension. |
| `android.receiver` | The only receiver in the sources. Use a qualified class name to choose one. |
| `android.info` | The only `appwidget-provider` resource. |

An `Info.plist` or `.entitlements` file inside `ios/` replaces the generated one. With your own entitlements file, add the App Group to it.

## Sharing data

The plugin does not move data between the app and the widget. Use [`home_widget`](https://pub.dev/packages/home_widget), or write to the App Group and SharedPreferences from your own platform channel.

## One Dart schema for both platforms

`home_widget_cli` can generate SwiftUI and Glance from a Dart schema. Add `home_widget`, `home_widget_generator` and `home_widget_cli` to your app and point `schema` at the source. The plugin runs the generator after each prebuild.

```yaml
plugins:
  - name: fuse_widgets
    options:
      schema: ./home_widget
```

The schema declares its own App Group.

## Signing for release

Each extension is a separate App ID. Register it with the App Group on your Apple account and provide a provisioning profile for it. Xcode does this for you with automatic signing. A CI job that exports with manual profiles needs one entry per widget.

## Versions

`fuse_widgets` shares its version number with `fuse_cli` and `fuse_plugin_sdk`. Upgrade the three together.
