# Changelog

## 0.2.0

- Add an experimental native runner that makes `fuse test` faster than `flutter test`. It has binaries for macOS and Linux on ARM64 and x64, and for Windows on x64.
- Run only some files or folders of `test/`, with a cache of their own.
- Read `fuse_test.yaml`, or the `tests` key of the Fuse config, which sets how many files run at the same time and which ones always use the engine of Flutter.
