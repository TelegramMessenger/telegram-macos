Run `python3 tools/tests/avatar-clip-cache/run.py --scratch-path <directory>` on macOS.

The standalone Swift harness compiles the actual `ScopedImageCache` and extracts the clipped-avatar helper from `AvatarContentView.swift`. A small 32-bit CoreGraphics renderer supplies the `generateImage` dependency with the same 32-byte row alignment as `DrawingContext`; no Telegram packages or app build are required.

It checks repeated delivery, rendering-parameter separation, stale source and clip identity rejection, weak source ownership, the 2 MiB pixel budget, oversized image delivery without retention, idle expiry with renewed access, timer teardown, pressure purging, re-rendering after purge, and 1,600 concurrent clip requests interspersed with purges. The pressure test calls `purgeAvatarClipImageCache()`, which `MemoryPressureMonitor` calls, rather than creating operating-system memory pressure; the run script checks that the monitor still calls it.
