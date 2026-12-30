<p>
  <img alt="Fuse" src="https://raw.githubusercontent.com/thejoaov/flutter-fuse/main/assets/icon.png" width="64" height="64">
</p>

# Fuse Test

An experimental native runner for the tests of a Flutter package. With it in the app, [`fuse test`](https://pub.dev/packages/fuse_cli) is faster than `flutter test`.

```sh
flutter pub add dev:fuse_test
dart run fuse_cli test
```

Pass files or folders to run only those, and `--name` or `--plain-name` to run only some tests. If the app does not have this package, `fuse test` offers to add it. To go back to `flutter test`, remove it.

It keeps the compiler and the compiled code between runs, and starts every test file in a process of its own. A file that fails runs again with the engine of your Flutter SDK, and only that result counts. It needs Flutter 3.47 or later.

| System | Processor |
| --- | --- |
| macOS | ARM64, x64 |
| Linux with glibc 2.31 or later | ARM64, x64 |
| Windows | x64 |

On other systems, `fuse test` runs `flutter test`.

## Configure it

It works without a config file. To change how it runs, create `fuse_test.yaml` next to `pubspec.yaml`:

```yaml
# Folders with tests, and names of the test files. These are the defaults.
paths: test
filename: '*_test.dart'
# How many test files run at the same time, from 1 to 15. One for each processor by default.
concurrency: 4
# Files and folders that always run with the engine of Flutter.
flutter_tester:
  - test/goldens
```

In an app with a Fuse config file, its `tests` key can hold the same settings, with `flutterTester` in place of `flutter_tester`.

Tags, timeouts and skipped tests stay in `dart_test.yaml`. See the [documentation](https://thejoaov.github.io/flutter-fuse/en/docs/testing/).

## Build it

The [Test runner workflow](https://github.com/thejoaov/flutter-fuse/blob/main/.github/workflows/test_runner.yml) builds every system on GitHub Actions. To change the runner, `tool/build.sh` builds the one of your computer into `native/`, which git ignores.

`tool/edits.py` edits a small app in 28 ways and checks the result of the runner after each one.
