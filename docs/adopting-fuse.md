<p>
  <a href="../README.md">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="../assets/monogram-dark.svg">
      <source media="(prefers-color-scheme: light)" srcset="../assets/monogram-light.svg">
      <img alt="Fuse" src="../assets/monogram-light.svg" height="32">
    </picture>
  </a>
</p>

# Adopt Fuse in an existing app

Before your first prebuild, commit or back up the current native projects. Inventory changes that your app depends on, such as build flavors, signing settings, native SDK setup, entitlements and code in `AppDelegate` or `MainActivity`. Keep a copy of generated folders that Git already ignores.

## Import basic native settings

Install the CLI as described in [Getting started](getting-started.md), then run this from the app directory.

```sh
dart run fuse_cli init --import
```

`init --import` reads the standard Flutter app locations and creates `fuse.yaml`. It imports the following values when it recognizes them.

| Platform | Values Fuse can import |
| --- | --- |
| Android | A literal Gradle `applicationId`, a literal manifest label and launcher icon resources referenced by the manifest. |
| iOS | A bundle identifier from the Runner Xcode project, a literal `CFBundleDisplayName` and the Runner app icon set. |

Fuse copies recognized launcher assets to `fuse-assets/` and adds their paths to the config. Review the resulting IDs, especially if Gradle computes them or Xcode uses different IDs per build configuration. Check localized labels and other values referenced indirectly. If a Fuse config already exists, edit it in place. `init --import` requires an app without an existing Fuse config.

Before regenerating, move each native customization into a [configuration field](configuration.md), a [Dart plugin](writing-plugins.md), or a custom template. The import covers the specific values listed above. Flavors, custom Xcode targets, signing settings and native source changes need their own migration.

## Apply changes to one platform

Start with the platform you can verify locally.

```sh
dart run fuse_cli config --type introspect --json
dart run fuse_cli prebuild --platform android --no-clean
git diff -- android/
git status --short -- android/
```

`--no-clean` applies configuration and mods to an existing valid native project. It generates a project when the selected directory is missing. A malformed native project can be replaced during an incremental run, so review any recreation prompt. When you remove a setting or plugin, its earlier edits can remain in an incremental project. Use a clean generation to verify what the current configuration creates from scratch.

Once your configuration, plugins and template account for the customizations you need, run a clean generation and compare the result with your baseline.

```sh
dart run fuse_cli prebuild --platform android
```

`prebuild` replaces the selected native directories by default. Fuse prompts before replacement in an interactive terminal when Git is dirty or unavailable. With a clean Git tree it can proceed directly. In CI and other non-interactive runs the warning can be followed by replacement without a prompt. Keep the baseline backup until the regenerated app builds and works.

Repeat the comparison with `--platform ios` on macOS. If you want to ignore generated projects, first verify that a clean checkout can recreate them with the config, plugin sources, template and assets you commit.

### Use a custom template

If your app needs a different native base, package a compatible Flutter project as a tarball that contains the native directory for each platform you plan to generate. Pass that archive when you run a clean prebuild.

```sh
dart run fuse_cli prebuild --platform android --template ./templates/native.tar.gz
```

Fuse also accepts a GitHub repository or a pub.dev template package. Custom templates can add missing runtime dependencies to the app's `pubspec.yaml`. Existing app dependency declarations take precedence. Use `--skip-dependency-update package_name` to exclude a package from the merge. Keep the template reference in the commands you run locally and in CI.

## Recover from a failed clean generation

A failed run can leave partial output. If Fuse moved existing native directories aside, it prints a recovery location under `.dart_tool/fuse/recovery-*`. Preserve that directory before running any command that clears `.dart_tool/`.

Inspect the printed recovery directory and confirm which platform folders it contains. To recover Android in a POSIX shell, replace the placeholder with the exact path Fuse printed. The command moves any partial `android/` output aside before restoring the previous folder. Choose a fresh name for `android.partial`.

```sh
recovery_dir=".dart_tool/fuse/recovery-REPLACE_WITH_PRINTED_SUFFIX"

test -d "$recovery_dir/android" &&
  { [ ! -e android ] || { [ ! -e android.partial ] && mv android android.partial; }; } &&
  [ ! -e android ] &&
  mv "$recovery_dir/android" android
```

The same steps apply to `ios/` if the backup contains it. Restore dependency files separately from your commit or backup if they also changed. If Fuse reports no recovery directory, use your saved baseline.
