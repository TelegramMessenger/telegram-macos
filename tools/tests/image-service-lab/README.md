# Signed image service lab

Run from the repository root on the original lab Mac, with the original fixtures and a usable signing identity:

```bash
set -o pipefail
IMAGE_LAB_SIGN_IDENTITY=9697B79D3A77B93A9C7FAE5F364454EFBB0A7DBB \
bash tools/tests/image-service-lab/run.sh \
  /private/tmp/claude-501/-Users-renoir-projects-Telegram-telegrammacos/ff02c90a-7a68-46ae-a102-16ee5142d074/scratchpad/imgsvc-lab-after9 \
  /private/tmp/claude-501/-Users-renoir-projects-Telegram-telegrammacos/ff02c90a-7a68-46ae-a102-16ee5142d074/scratchpad/imgsvc-lab/fixtures \
  --samples 50 --assert-budgets \
  --profile-main /private/tmp/claude-501/-Users-renoir-projects-Telegram-telegrammacos/ff02c90a-7a68-46ae-a102-16ee5142d074/scratchpad/imgsvc-lab-after9 \
  2>&1 | tee \
  /private/tmp/claude-501/-Users-renoir-projects-Telegram-telegrammacos/ff02c90a-7a68-46ae-a102-16ee5142d074/scratchpad/imgsvc-lab-after9.log
```

The identity above is from the original lab's `build.sh`. Set it to the available identity if that signing certificate changes. The script builds two SwiftPM executables, signs the service with its production sandbox entitlements and hardened runtime, and signs the host. It never builds the Telegram app. The host is an AppKit measurement app; the service executable contains only the production service graph.

`summary.txt` compares the historical signed M5 Pro observations with the new run. `summary.json` contains machine-readable results, including every warm class, publication counts, memory snapshots and completion checks. `python3 tools/tests/image-service-lab/test_summary.py` verifies the summary gates against synthetic passing, incomplete and failing logs. Separate `cold.txt`, `prewarm.txt`, `local-cold.txt`, `service.txt`, and `local.txt` retain the raw measurements. Framework linkage, signing flags, and service entitlements are saved beside them. `local-head/` saves the pinned production source snapshots, generated adapter, source hashes, and workload manifest; `lab-sources/` saves the measured host and runner sources.

The screen workload uses 30 distinct 320-pixel thumbnails plus 30 distinct circular 64-pixel avatars, issues requests on main, validates every returned dimension, and publishes to layers on main. Every JPEG receives a unique encoded identity per screen, so the result cache cannot reuse a previous screen's decode. `local-head` runs the unchanged pinned rendering path for complete, upright, aspect-matched JPEG photos with zero corner radii/insets and ordinary circular avatars, using its actual two-worker/0.3-priority thumbnail and five-worker/1.0-priority avatar ThreadPools.

`service-stream` and `service-default` both exercise the current production adapter. They are two independent repetitions of the same production workload; `service-default` no longer substitutes 4096 maximums or a requested display profile. `prepare_production.py` snapshots the current sources and compiles their full chat-photo preparation/execution closure, renderer preparation/cancellation/scheduling, DrawingContext/display conversion, and roundImage code. The adapter injects a cache-enabled lab client into the one-shot remote source wrapper. Each image makes one asynchronous preparation request with the current production size and transform options, then uses those cached pixels on the current two-worker thumbnail or five-worker avatar pool. Host drawing and vImage display conversion finish before readiness is recorded. The wrapper calls the client's public synchronous cache API, preserving the same first-lookup behavior for these one-shot sources. The fixture excludes media fetching, placeholders, nonzero corners, protected content, and view animation. Source snapshots, generated code and hashes are saved in `production/`.

`local-app`, `local-coalesced`, `local-4w`, `service-aggregate`, and `service-perimage` retain the direct-display experiments as informational controls. The production variants publish through ImageDecodeMainDelivery, while local-head retains its unchanged main queue. Screen wall time includes all layer publications; `decodeReady` ends after the last worker finishes host rendering. `mainBlockMax` is the greater of wake-to-pre-sleep activity and run-loop-exit observer maxima, measured identically for every variant and including CoreAnimation flushes. `MAINPATH`, `PUBLICATION`, `DELIVERY`, and `TRANSPORT` retain the layer timing, callback thread, publication grouping, paired delivery delay, and actual XPC transport counters. Profiling repetitions run after budget measurements and do not contribute to those timings. `--prepare-display` remains an extra diagnostic redraw, cannot assert production budgets, and is rejected as production evidence.

Budget checks compare streaming/default screen p50 and p95 with `local-head` in the same process, requiring both ratios to be at most 1.10 and the longest observed main block to be at most `max(local-head main block, 0.5 ms)`. Missing `local-head`, mismatched pinned revisions, or missing circular-workload markers invalidate production budget evidence; the summary never substitutes `local-app`. `LOCALCOMPARISON` reports direct-display local wall/decodeReady ratios and both main maxima separately, without affecting the service budget. A failed budget does not discard the remaining measurements. The final command exits nonzero when a required check or requested budget fails.

The production requests omit a display profile, as the app does. Its current DrawingContext uses DeviceRGB storage and converts to the configured screen profile through the current vImage functions on the rendering workers. `local-head` independently configures and executes the pinned implementation. Warmup validates profile, dimensions, bitmap layout and transparent avatar corners outside measured samples. The old direct-display diagnostic variants still capture `ImageDecodeColorSpace` on main and request/render that profile directly. Their output alignment and opacity checks do not replace the production adapter checks.

The summary requires the production marker from both runs to match the recorded current-source fingerprint, verifies every source snapshot and the generated adapter digest, and requires exactly one off-main IOSurface reply per measured production image. Missing or mismatched provenance, direct service-pixel publication, warm-cache shortcuts, or a second decode per image invalidate budget evidence. The pinned local-head generator and source remain unchanged.

Additional checks cover all default-size/malformed batch callbacks, mixed large/small completion times, crash recovery including a probe submitted immediately after `SIGKILL`, cold and 300-ms-prewarmed launch, real IOSurface transport, sandbox acceptance, and absence of dyld-loaded AppKit at startup, after each warm image class and at completion. The lab service records the first AppKit image-add backtrace and returns it over a diagnostic RPC. A load fails the gate after printing its phase and stack. The framework gate uses only the service’s dyld image list, never `vmmap` shared-cache mappings. The memory phase samples current physical footprint and `vmmap` regions while retaining pixels and after releasing them. The idle phase retains 12 photo IOSurfaces, keeps the helper alive with a visible-consumer lease for 35 seconds, releases the lease, and requires exit at approximately 30 seconds. Pixel checksums and fresh drawing checksums must remain identical after creator exit. It then releases those surfaces, samples memory again, and verifies uncached decoding restarts the helper.

For compilation only, append `--build-only` immediately after the two paths. For an unsigned smoke run, append `--anonymous --screen-only --samples 3` instead. Anonymous transport may return copied BGRA bytes and shares the host process; its timing and memory figures do not establish the signed-service goals. `--skip-idle` omits the roughly 70-second idle/lifetime phase. `--screen-only` omits format latency, throughput, crash, mixed-size, and idle phases.

Client connection errors include their phase. Errors between the deliberate `SIGKILL` and successful crash recovery are labelled `expected=yes reason=deliberate-SIGKILL`; any connection error outside that window fails the lab. The 16 errors in `imgsvc-lab-after2.log` were all in that window: killing the helper failed its 16 outstanding XPC requests, each triggering the proxy error handler. They were followed by successful recovery in 61.7 ms with zero nil results.

## Anonymous validation of the after3 candidate

The November 16 run used the original fixtures, 50 samples per variant, and the production delivery path with diagnostics enabled. Results are in `/private/tmp/imgsvc-anon-after3/anonymous.txt`; `/private/tmp/imgsvc-anon-after3/comparison.json` also records the preceding anonymous control. Both streaming and default-size variants passed their same-run budgets.

| Variant | Wall p50 / p95 ms | First-ready p50 ms | Main-block maximum ms |
| --- | --- | --- | --- |
| local-app | 10.361 / 10.986 | 0.436 | 0.247 |
| service-stream | 9.965 / 10.437 | 1.288 | 0.166 |
| service-default | 10.214 / 10.870 | 1.323 | 0.110 |

Before the changes, streaming/default first-ready medians were 1.463/1.586 ms. Their final wall-time ratios are 0.962/0.950 and 0.986/0.989 for p50/p95 against the final run's local-app control. Each service variant received 3,000 replies off main, all using the copied BGRA transport in this environment. Streaming/default client queue maxima were 0.117/0.126 ms and validation maxima 0.203/0.158 ms. Their observer-tail maxima were 0.009/0.014 ms. The anonymous run does not reproduce the signed rendering stall or prove signed IOSurface performance. `/usr/bin/sample` could not inspect the host in this execution environment; no stack attribution was obtained. The signed command above retains that profiler so it can run outside these restrictions.

Validation: 81 Release ImageDecodeXPC tests, 17 summary tests, the lab Release build, and image-decode routing checks pass. New tests cover batch ordering and callback identity, duplicate errors from a lost generation, callback-count limits across run-loop boundaries, mapping-only AppKit diagnostics, crash-window classification, and rejection of diagnostic redraw runs as production budget evidence.

## After4 publication follow-up

The signed after3 samples locate 1,114 of 1,321 service main-thread samples inside the delivery observer's explicit `CATransaction.commit`; 967 prepare images and 672 perform color conversion. Native samples perform the same conversion through CoreAnimation's normal run-loop flush. Service publication averages 1.70 callbacks per turn versus native's 5.98. Reply queueing and validation are already included in `decodeReady`, and their signed maxima are below 0.2 ms. The evidence points to eager commits of small publication groups, rather than XPC reply delivery or a demonstrated IOSurface defect.

After4 replaces the publication observer with a common-mode run-loop source and removes the explicit transaction. Each invocation retains the eight-callback/1-ms work limits, re-signals for overflow, and permits handled-source returns and normal CoreAnimation flushes. Tests cover actual source-handled returns, common-mode delivery, worker arrivals while draining, FIFO ordering, and source invalidation. The new exit-observer timing participates in the main-block gate for both native and service; `wakeIntervalMax` preserves the preceding measurement for comparison. Queue delays and per-screen tails are recorded directly.

The final November 16 anonymous run used the original fixtures and 50 samples per variant, without concurrent builds or tests. Raw output is `/private/tmp/imgsvc-after4-anonymous/anonymous.txt` and the build/run log is `/private/tmp/imgsvc-after4-anonymous-final.log`. The preceding implementation's anonymous control is `/private/tmp/imgsvc-after4-anonymous-before.log`.

| Variant | Wall p50 / p95 ms | Main-block maximum ms | Paired publication-tail p50 / p95 ms |
| --- | --- | --- | --- |
| local-app | 10.538 / 11.159 | 0.206 | 0.010 / 0.013 |
| service-stream | 10.046 / 10.448 | 0.110 | 0.011 / 0.013 |
| service-default | 9.978 / 10.671 | 0.125 | 0.011 / 0.013 |

Streaming p50/p95 ratios are 0.953/0.936; default-size ratios are 0.947/0.956. Both pass. All 3,000 replies per service variant arrived off main through copied BGRA transport, with no unexpected connection errors. This environment does not reproduce signed rendering cost. The signed after4 results below show that this anonymous pass did not establish the signed targets.

Validation: 84 Release ImageDecodeXPC tests, 21 summary tests, the lab Release build, and image-decode routing checks pass. Summary regressions reject an exit stall hidden behind a smaller reported main block and apply the exit measurement symmetrically to the original native control and service.

## After5 display format and cleanup follow-up

The signed after4 run measured local-app at 11.008/12.076 ms p50/p95 with a 3.103-ms maximum main block, and service-stream at 12.817/13.863 ms with a 10.632-ms maximum main block. Streaming decode-ready remained faster at 0.90× native. The main-block maxima above are wake intervals; exit-observer maxima were 3.091 ms native and 3.196 ms streaming, with totals of 595.524 and 603.963 ms across 3,000 images. Sampling and these aggregate timings identify commit work but do not assign the longest wake interval entirely to one CoreAnimation operation.

Both signed paths enter `CA::Render::prepare_image → copy_image → create_image_by_rendering` on main. Native has 991 samples in preparation and rendering, while service has 997 in preparation and 994 in rendering. `CGColorTransformConvertUsingCMSConverter` accounts for 718 native and 745 service samples. Source inspection confirms that both previous lab outputs were sRGB, regardless of window color space. The service sample also has 106 samples in provider finalization: 94 in IOSurface deallocation, including 92 through `IOSurfaceClientRelease` into `iokit_user_client_trap`, and 12 through `IOSurfaceClientUnlock`. That cleanup is specific to the service's surface-backed provider. The counts come from separate profiling repetitions and are not milliseconds from the budget measurements.

After5 sends the display profile with the request and renders directly into it off main. `ImageDecodeColorSpace` serializes a bounded RGB ICC profile once, with a 1-MiB maximum; the service caches parsed profiles for 120 seconds with eight-entry/4-MiB limits. The profile participates in request/cache identity and input/cache byte budgets. The host checks the echoed profile against the requested bytes and wraps pixels with the captured original CGColorSpace, without parsing profile bytes returned by the helper. Ordinary intermediate decode requests keep their sRGB default. Both transports and the local redraw use a shared row calculation with at least 64-byte alignment plus the platform's IOSurface alignment, and premultiplied BGRA with 8-bit components and 32-bit little-endian storage.

Provider destruction on main now transfers the surface's retained ownership and read lock to a serial worker for unlock and release. Worker-side destruction cleans up directly. This retains creator-independent pixel lifetime while moving the observed surface cleanup away from CoreAnimation's main-thread release path. The signed after5 command at the top captures the new measurements and stacks; anonymous byte-buffer measurements cannot establish either this IOSurface cleanup improvement or the signed latency targets.

The November 16 after5 anonymous run used the original fixtures and 50 samples per variant, with no concurrent builds or tests. Raw output is `/private/tmp/imgsvc-after5-anonymous/anonymous.txt`, machine-readable comparisons are in `/private/tmp/imgsvc-after5-anonymous/comparison.json`, and the build/run log is `/private/tmp/imgsvc-after5-anonymous.log`.

| Variant | Wall p50 / p95 ms | p50 / p95 ratio to local-app | Main-block maximum ms |
| --- | --- | --- | --- |
| local-app | 10.121 / 10.669 | 1.000 / 1.000 | 0.230 |
| service-stream | 9.791 / 10.281 | 0.967 / 0.964 | 0.157 |
| service-default | 8.945 / 9.803 | 0.884 / 0.919 | 0.121 |

Both variants passed the unchanged wall-time and main-block gates. All 3,000 replies per service variant arrived off main through copied BGRA transport, with zero unexpected connection errors. The captured window profile in this environment was sRGB (3,144 bytes); the real monitor-profile conversion and IOSurface cleanup improvements remain for the signed run to establish.

Validation: the full Release suite completed 91 tests with zero failures and one IOSurface-only skip. The final eight-case color-space suite also passed, including an additional large-profile cache regression, bringing coverage to 92 distinct package tests. Four display-preparation integration tests, 21 summary tests, routing checks, and the lab Release build passed. The service's linked frameworks exclude AppKit/Cocoa. Color-space tests verify exact sRGB/P3 pixel parity, alpha/layout/stride, cache separation, malformed and mismatched profile rejection, bounded main-thread lookup, and aligned output limits in both orientations.


## After6 baseline correction

The control is pinned to `30547037db95d5b069d75793957cd1807e11a0c6`. `prepare_local_head.py` reads source through `git show`, requires the pinned revision to be an ancestor of the candidate HEAD, records both revisions, and verifies the SwiftSignalKit scheduling/atomic sources against HEAD's submodule revision. It compiles the copied HEAD drawing, color-conversion and round-image functions into the standalone lab, without importing the modified TGUIKit or building Telegram. The thumbnail adapter specializes `chatMessagePhoto` to the fixture conditions above; its pixels, profile, bitmap layout and interpolation are verified against the full HEAD rendering closure by `test_local_head.py`. Production sources are not edited.

HEAD's thumbnail branch uses `.copy`/`.low` drawing into DrawingContext and `generateDisplayImage()` (in-place vImage). Avatars use `roundImage()` followed by `makeDisplayImage()` (copying vImage). Main publication uses SwiftSignalKit's main queue and `layer.contents`, with implicit CoreAnimation commits and no forced commit/flush. This is a rendering benchmark: media fetching, caches, signal bookkeeping, animation, and protected-content paths are outside the workload. Wall measures publication completion, not compositor presentation.

After5 changed the approximate local control as well as service rendering. The preserved original host and after5 host differ in the final redraw:

```diff
- bytesPerRow: width * 4, space: colorSpace
+ bytesPerRow: ImageDecodeLimits.bytesPerRow(width: width), space: displayColorSpace.colorSpace
```

`colorSpace` was sRGB; bitmapInfo was already premultiplied BGRA. At the screen widths of 320 and 64, the previous strides were already 64-byte aligned, so this workload gained no row-padding bytes. No separate after3/after4 host-source snapshot was preserved; their sRGB rendering is corroborated by the prior source audit and signed profiles.

| Signed same-process local-app | Wall p50 / p95 ms | decodeReady p50 / p95 ms | Main maximum ms |
|---|---|---|---|
| after3 | 9.024 / 10.201 | 8.215 / 9.111 | 2.537 |
| after4 | 11.008 / 12.076 | 9.744 / 9.999 | 3.103 |
| after5 | 12.479 / 13.120 | 12.469 / 13.109 | 0.078 |

The after5 standalone local process measured decodeReady p50 12.440 ms and main maximum 2.303 ms; those must not be mixed with the service process's 0.078-ms local maximum. After4 to after5, local wall p50 increased 13.36%, p95 increased 8.65%, and decodeReady p50 increased 27.97%. Main-thread preparation samples fell from 991/1144 to 5/1046; CMS conversion samples fell from 718 to zero. These separate historical runs establish lower measured main-thread work, not a wall-time improvement or a causal percentage attributable solely to the profile change. They do not establish a win over HEAD, which already converts via vImage. Any direct-display in-process proposal remains separate and requires the after6 signed comparison.

Validation commands after the lab build:

```bash
python3 tools/tests/image-service-lab/test_summary.py
python3 tools/tests/image-service-lab/test_local_head.py \
  /private/tmp/imgsvc-local-head-parity \
  /private/tmp/claude-501/-Users-renoir-projects-Telegram-telegrammacos/ff02c90a-7a68-46ae-a102-16ee5142d074/scratchpad/imgsvc-lab/fixtures \
  /private/tmp/imgsvc-after6-validation/build/out/Products/Release
```

## After7 final review fixes and validation

The candidate remains an uncommitted change on `sec/isolate-parsers`, based on `618d34bf6`; the native rendering control remains pinned to `30547037db95d5b069d75793957cd1807e11a0c6`. Terminal content-hash attribution now survives good frames, canceled requests, cache hits, late replies, and repeated share-service installation. Recovery has a shared rolling-minute cap and backoff. Both players stop terminal payloads, and the share completion path reads published frame state without waiting on its renderer queue.

Editor export converts selection coordinates into the actual bounded decode size, retains wide-gamut RGB through composition, and emits a fallback on decode/crop/encoding failure. Source-profile-preserving downsampling and wallpaper/editor callers request trusted Display-P3; chat thumbnails retain the measured 8-bit BGRA path. Share input requests raw image data. Retained WebP sessions decode a 2048-square 100-frame animation with one source and exactly 100 native frame decodes. Working-set admission covers decoder intermediates before allocation. Service-owned libwebp allocation entry points enforce actual heap limits, including hostile lossless Huffman tables; SVG allocation, partial-curve, and XML encoding/entity checks cover their corresponding amplification paths.

Validation passed 114 Release ImageDecodeXPC tests (one IOSurface-only skip), seven editor export tests, nine editor lifecycle tests, four player/share-state tests, eight Lottie policy/late-reply/lifetime tests, four display-preparation tests, six share fallback tests, 16 cache/renderer tests (one CoreVideo allocation skip), 31 lab-summary tests, and routing checks. Cached paint published all 3,000 rows in the same pass. The pinned control matched 273 outputs across three profiles. The SVG allocation regression passed ASAN and UBSAN; removing the partial-curve guard in a temporary control reproduced the heap overflow. Native allocator linkage passed on arm64 and x86_64, and the lab service's linked frameworks exclude AppKit/Cocoa. No Telegram app build or deployment edits were made.

The anonymous lab used the original fixtures and 50 samples, with no concurrent agent builds/tests during measurements. The first quiet run passed the lab's 1.10 ratio budget but missed the requested stricter streaming p50 target by 1.7%. The candidate was then optimized to remove per-request reservation objects/locks and redundant client callback/poison bookkeeping, preserving all limits and terminal checks. The complete package suite passed again. Subsequent measurements passed the relative gates but had severe timing variation:

| Run | local-head p50 / p95 ms | service-stream p50 / p95 ms | service-default p50 / p95 ms | Strict streaming p50 ≤ HEAD |
|---|---:|---:|---:|---|
| Before bookkeeping optimization | 7.753 / 7.952 | 7.885 / 8.520 | 7.812 / 7.998 | Fail |
| Optimized full anonymous lab | 49.558 / 102.307 | 13.597 / 25.528 | 14.427 / 32.065 | Pass |
| Optimized screen repeat | 32.023 / 178.697 | 15.029 / 32.394 | 15.433 / 30.332 | Pass |
| Optimized second screen repeat | 62.704 / 153.598 | 15.515 / 37.822 | 15.115 / 34.684 | Pass |

These variable optimized runs do not establish a clean no-regression performance claim or quantify the optimization's benefit. They are retained rather than presented as a speedup. All runs had zero unexpected connection errors; the optimized full lab completed 500 mixed requests with zero failures and all 67 mixed/default callbacks, including the expected invalid input. Each streaming/default screen variant received 3,000 off-main copied-BGRA replies. Anonymous transport remains same-process and does not validate signed IOSurface/process performance.

Raw evidence is in `/private/tmp/imgsvc-after7-anonymous/`: `anonymous-before-bookkeeping.txt`, `anonymous.txt`, `anonymous-high-variance.txt`, `screen-repeat.txt`, `screen-repeat2.txt`, and `comparison.json`. Package output is `/private/tmp/imgsvc-after7-tests.log`. The signed command at the top writes to the requested `scratchpad/imgsvc-lab-after7` destination; run it on a quiet host to establish the final performance result.


## After8 re-review fixes

The five image re-review findings are addressed: editor export failures remain distinct and retryable without publishing original pixels; ImageIO downsampling admission uses the bounded thumbnail path; WebP initialization is asynchronous, cancellable and bounded with caller-visible busy and idle/static LRU session eviction; recovery throttling counts actual losses only; wallpaper/editor output preserves the source RGB profile, including Adobe RGB and Rec.2020.

The November 16 after8 anonymous lab used the original fixtures and 50 samples, with no concurrent agent builds or tests during measurement. Both unchanged budget gates passed:

| Variant | Wall p50 / p95 ms | Main-block maximum ms |
| --- | --- | --- |
| local-head | 10.207 / 10.790 | 0.296 |
| service-stream | 9.825 / 10.432 | 0.079 |
| service-default | 9.855 / 10.511 | 0.079 |

All 500 mixed requests completed with zero failures, all 67 mixed/default callbacks arrived including the expected invalid input, and unexpected connection errors were zero. Each streaming/default screen variant received 3,000 off-main copied-BGRA replies. Raw evidence is `/private/tmp/imgsvc-after8-anonymous/anonymous.txt`, comparisons are in `comparison.json` beside it, and the build/run log is `/private/tmp/imgsvc-after8-anonymous.log`. These are same-process anonymous measurements; signed IOSurface/process performance and idle lifetime remain for the signed command above, which writes to `scratchpad/imgsvc-lab-after8`.

Validation passed 125 Release ImageDecodeXPC tests (one IOSurface-only skip), 21 TGUIKit image/cache/renderer tests (one CoreVideo allocation skip), 15 editor export tests, 10 editor lifecycle tests, 24 preview editor identity tests, 42 pending-action tests, six player/share tests, eight focused Lottie policy/lifetime tests, four display-preparation tests, four preview-preparation tests, six share-fallback tests and 31 summary tests. GIF conversion passed nine cases with four encoder-dependent skips. The pinned local-head control matched 273 outputs across three profiles. Changed production/package-test Swift files parsed successfully and routing checks passed. An attempted full unchanged Lottie suite failed in its IOSurface-dependent stalled-connection test in this sandbox (no render calls reached its fake service); it is not counted as passing. No app xcodebuild, commits or deployment edits were made.

## After9 decoder and recovery review

This candidate is an uncommitted change on `347cd0cfb`. Reproductions were added and failed before their corresponding fixes. GIF/PNG/APNG/TIFF/BMP and unknown decoders now reserve the full canvas; JPEG/HEIF reserve the explicit subsampled decoder canvas; without subsampling they reserve the full canvas. When that full plan cannot fit the per-request budget, the native thumbnail maximum moves to the half-canvas boundary. Real 8064×6048 8/10-bit JPEGs remain admitted: the padded regression returns 4032×3024 for a 4096-pixel request and 64×48 for a tiny request. A 6144×4608 control retains 4096×3072, and transient shared pressure returns busy without shrinking it. A 10000-square GIF is rejected before decoding. Canceled WebP probes retain their attribution owner until reply/loss; shared recovery dedupes service PID/process-start identities. App/share players retry admission pressure with capped backoff and stop only on terminal results.

Source-preserving replies use a named-space enum, never helper-returned ICC parsing in the host. Known wide spaces use 16-bit RGBA; other RGB profiles convert to extended-linear sRGB half-float, retaining out-of-range components. Eight-byte output storage participates in working-set, output and cache accounting, including SVG rendering. Adjacent editor composition, rotation, blur, export and sticker-archive paths retain float pixels; ordinary eight-bit formats keep their previous behavior. Wallpaper migration/dark creation preserve gamut. Migration leaves float originals intact, and float dark variants use TIFF: native probes and regressions established that ImageIO PNG/JPEG encoding otherwise silently clamps them to P3.

Adjacent checks cover ordinary non-subsampling thumbnails, high-resolution JPEG depths, cancellation release and slot reuse, unrelated payload poison isolation, distinct/reused process IDs and recovery expiry, cancellation during player backoff, real terminal failures, display-profile/cache separation, malformed enum/ICC/row replies, aligned wide output limits, SVG admission, wallpaper transparency and saved pixel round trips.

The anonymous run used the original fixtures and 50 samples with no concurrent agent builds/tests. The pinned local-head control matched 273 outputs across three profiles.

| Variant | Wall p50 / p95 ms | Ratio to local-head p50 / p95 | Main-block maximum ms |
| --- | --- | --- | --- |
| local-head | 10.043 / 10.515 | 1.000 / 1.000 | 0.184 |
| service-stream | 9.755 / 10.306 | 0.971 / 0.980 | 0.091 |
| service-default | 9.780 / 10.576 | 0.974 / 1.006 | 1.116 |

Streaming passed both unchanged budget gates. Default-size wall times passed, but its 1.116-ms main-block maximum exceeded the 0.5-ms gate, so the full run exited 3. Its slowest turn recorded 0.020 ms of layer assignment and 1.095 ms elsewhere; the exit-observer maximum was 0.982 ms. These aggregate counters do not establish a cause. All 500 mixed requests completed without failure and all 67 mixed/default callbacks arrived. Unexpected connection errors were zero; streaming/default each received 3,000 off-main copied-buffer replies. Raw output and machine-readable comparisons are `/private/tmp/imgsvc-after9-anonymous/anonymous.txt` and `comparison.json`; the final build/run log is `/private/tmp/imgsvc-after9-anonymous-final.log`. These same-process measurements do not establish signed IOSurface/process performance. The signed command above writes to the requested `scratchpad/imgsvc-lab-after9` destination.

Validation: 139 Release ImageDecodeXPC tests with one IOSurface-only skip and zero failures; five wallpaper tests; nine player/share tests; 18 editor-export tests; seven editor-gamut tests; 23 focused TGUIKit image/cache tests with one CoreVideo-only skip; four display-preparation tests; 31 lab-summary tests; 273 local-head pixel/profile/layout/interpolation comparisons; and all 14 routing checks plus both embeddings. No commits, Telegram app builds or deployment edits were made.

The Lottie finding was a fixture mismatch: `LottieRenderService` closes instances on connection invalidation and releases its session, while `ScriptedLottieService` omitted that cleanup. The fixture now models it and asserts invalidation cleanup. The original test passes three consecutive runs, and 11 focused tests include actual service-instance release and a queued open after session teardown. Production `LottieRemoteRenderer.swift` is unchanged from HEAD. The broader failure-class run aborts in `testABroadResetNeedsTwoConnectionsThatAreStillStalled` because this sandbox cannot allocate its required surfaces; pristine HEAD reproduces the same zero-request assertion and empty-array trap. The full suite remains for the user's external run.

CoreImage rendering is unavailable in this execution sandbox even for the ordinary eight-bit blur control. The editor-gamut harness tests the real preprocessing pixels and final CI format with a CPU constant-patch renderer; archive round trips use real AppKit/ImageIO. Run `IMAGE_EDITOR_GAMUT_NATIVE_CI=1 python3 tools/tests/image-editor-gamut/run.py` outside the sandbox to exercise the real blur backend.

The focused TGUIKit run uses `tools/tests/image-cache-paint/run.py`; a direct all-tests package build encountered unrelated existing required-initializer errors in accessibility/scroll tests. New orientation coverage checks all eight rotations/mirrors, float channels and non-RGB fallback; cached painting remained in the same pass for all 3,000 rows. HEIF coverage is the format whitelist and working-set arithmetic; native format tests cover JPEG, GIF, PNG/APNG, TIFF and BMP.

A separate native probe found that forcing factor 2 with a 4096 maximum still allocates the full decoder canvas for the 8064×6048 8-bit JPEG (344.2 MB peak RSS); reducing the maximum to 4032 measured 159.8 MB. This is why factor-1 accounting stays full-canvas and budget-driven resizing uses the actual subsample boundary. Probe evidence is `/private/tmp/imgsvc-after9-jpeg-native-results.txt` and `imgsvc-after9-jpeg-native-boundaries.txt`; the first anonymous run is retained as `anonymous-before-jpeg-boundary.txt`.

One screen-only repeat used the same final binary without code changes and passed both gates:

| Variant | Wall p50 / p95 ms | Ratio to local-head p50 / p95 | Main-block maximum ms |
| --- | --- | --- | --- |
| local-head | 10.304 / 10.797 | 1.000 / 1.000 | 0.221 |
| service-stream | 10.129 / 10.613 | 0.983 / 0.983 | 0.078 |
| service-default | 10.055 / 10.801 | 0.976 / 1.000 | 0.090 |

The repeat is `/private/tmp/imgsvc-after9-anonymous/screen-repeat.txt`. The failed full-run gate is retained and is not replaced by this pass; signed measurement remains necessary to resolve the main-thread result.


## Images round 4 candidate

The current service uses up to eight decode workers, bounded by half the active processor count with a two-worker minimum. Input, output, working-set, per-connection admission and watchdog limits are unchanged. After failing four- and six-worker measurements, the 50-screen anonymous run passed against the unchanged local-head path: streaming p50/p95 0.917×/0.793× with 0.188-ms maximum main block; default 0.930×/0.788× with 0.135 ms. The native main maximum was 0.250 ms, so the existing 0.500-ms limit applied. All 500 mixed requests succeeded, all 67 default/malformed callbacks arrived, and unexpected connection errors were zero.

These are anonymous copied-buffer measurements. The signed gate is still required. The driver entry point is `IMAGE_LAB_SIGN_IDENTITY=... bash tools/tests/images-lab/signed-run.sh OUTPUT_DIRECTORY`; it retains the pinned control and `--assert-budgets` and propagates failure. The wrapper's argument/identity/budget/failure contract was verified without signing.


## Images-b round 2 rendering gate correction

The preceding signed pass omitted the shipped thumbnail host draw and display conversion. The new production adapter includes both stages and their real worker-pool scheduling in each required service variant. A regression first reproduced the false acceptance of the old direct-pixel log; summary checks now reject it. Release adapter integration covers 120 images across sRGB and Display P3, one request per image, unprofiled production request options, off-main completion, output layout/profile, and circular avatar alpha. The signed wrapper retains its one-output-directory contract, `$IMAGE_LAB_SIGN_IDENTITY`, the unchanged same-run local-head control, and `--assert-budgets`. New signed results are required; earlier passes do not establish the corrected gate.
