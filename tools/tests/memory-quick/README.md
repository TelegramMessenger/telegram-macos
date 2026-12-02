# Memory regression tests

Run the storage tests against the real FlatBuffers sources, generated serialization schema, media accessor and sticker item:

```sh
python3 tools/tests/memory-quick/run-sticker-storage.py --scratch /private/tmp/memory-sticker-tests
```

The fixtures replace unrelated Postbox and media-model dependencies. The harness extracts the accessor declaration unchanged and compiles the complete sticker item source. This avoids requiring the checkout's missing SwiftPM-generated TelegramCore dependencies.

Run the TelegramMediaUtils package test files with their production photo-loading and wallpaper ownership code:

```sh
```

The media runner uses real SwiftSignalKit and image-decode modules. UI shell types and drawing output are fixtures; the wallpaper lifetime, preparation and invalidation code comes from WallpaperImages.swift. The full package graph currently requires the absent `submodules/telegram-ios/submodules/RingBuffer/Package.swift`.

The package test targets remain the primary entry points in a complete build checkout:

```sh
swift test --package-path submodules/telegram-ios/submodules/TelegramCore/FlatBuffers
swift test --package-path submodules/telegram-ios/submodules/TelegramCore
swift test --package-path packages/WidgetRenderXPC
swift test --package-path packages/TelegramMediaUtils
```

In a restricted environment, set `CLANG_MODULE_CACHE_PATH` and `SWIFTPM_MODULECACHE_OVERRIDE` to a writable directory, pass a writable `--cache-path`, and use `--disable-sandbox` if nested SwiftPM sandboxing is unavailable. Widget integration tests require the generated Nova framework and GPU-backed IOSurfaces. The widget destruction regressions use CPU-backed surface subclasses to exercise the real renderer, receiver and content layer without those allocations.
