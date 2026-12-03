# Widget caps lab

Audit ranks 11–13: callback admission, checked surface allocation/native lifetime, and ModelPreview admission/recovery.

Run the signed lab outside the agent sandbox:

```sh
IMAGE_LAB_SIGN_IDENTITY='your signing identity' tools/tests/widget-caps-lab/signed-run.sh /absolute/output/directory
```

The script takes exactly one argument. It builds release executables from this worktree, packages the production `WidgetService` and `ModelPreviewService` entry points with their own production entitlements, signs both helpers and the lab app with `IMAGE_LAB_SIGN_IDENTITY`, verifies signatures, and runs all checks. No app Xcode project is built. Initialized pinned submodules and the built `NovaEngineFFI.xcframework` are required.

`results.json`, `run.log` and `build.log` are written to the output directory. A budget or behavior failure makes the command exit nonzero. Both in-process controls and XPC paths execute in the same process/run. The in-process control runs Nova directly and the existing native renderer/importer. The normal fixture, warmups, sample counts and limits are identical for both paths.

| Check | Budget |
|---|---|
| Normal engine and rendered widget median | In-process median × 1.25 + 5 ms |
| USDA, OBJ and USDZ preview median | In-process median × 1.25 + 10 ms |
| Callback flood | 100,000 unique 4-KiB logs; at most 1024 delivered; RSS growth at most 32 MiB |
| Draining host flood | 48 distinct 2-MiB grapheme clusters delivered as logs and diagnostics; peak RSS growth at most 32 MiB; retained logs at most 4 MiB and diagnostic keys/details at most 1 MiB |
| Stalled renderer diagnostics | 48 distinct pairs of 2-MiB graphemes while main delivery is stalled; 32 delivered, kinds/details at most 128/4096 UTF-8 bytes, peak RSS growth at most 32 MiB |
| Draining loaded flood | 16,384 delivered notifications below the rate limit; one unanswered render acknowledgement; peak RSS growth at most 32 MiB |
| Stalled renderer outbound flood | 12,000 distinct 8-KiB operation batches with upstream queues draining below the rate limit; at most 1024 queued batches, admission closes the channel, peak RSS growth at most 32 MiB |
| Concurrent preview consumers | Hold all eight remote tickets, request nine distinct previews, return capacity; all nine remain loading and then complete successfully exactly once |
| Preview consumer median | USDA, OBJ and USDZ through the production store versus unchanged in-process import/model construction × 1.25 + 10 ms |
| IOSurface | Geometry/stride/allocation checks; retained leases stop at 512 MiB and release on teardown |
| Native stall | Separate process exits unsuccessfully within 10 seconds under the production eight-second watchdog |

For limited local measurement, build with `prepare.py` and run `WidgetCapsLab OUTPUT --engine-only`. This uses a real anonymous XPC listener and performs only engine timing/flood checks. Its output explicitly says `unsigned-engine-only`; it cannot pass as a signed full result.

Regression commands:

```sh
python3 tools/tests/widget-caps-lab/run-model-tests.py
python3 tools/tests/widget-caps-lab/typecheck.py
```

The ModelPreview test package uses all production Core/Import files and all existing model tests without pulling unrelated app dependencies into the build. `typecheck.py` invokes `xcrun swiftc -typecheck -target x86_64-apple-macos10.13` on whole changed core/helper modules and the changed standalone ModelPreviewStore file. Its native Clang module maps/resource accessor come from the WidgetRenderXPC test build.

Six existing ModelIO/stage tests fail identically on the unchanged baseline under the agent sandbox. GPU-backed checks require the signed driver run. These environmental failures are not waived by the lab.

| Change | Other behavior affected and validation |
|---|---|
| Shared callback admission | FIFO queries, gestures, wallet replies, logs, storage and loopback parity: 27 engine-XPC tests and 25 existing remote-engine tests. |
| Surface admission/snapshots | Resize conversion, row padding, retained frames and pending/shown teardown: geometry/metadata/aggregate/snapshot regressions and existing destruction tests; signed render smoke covers real GPU surfaces. |
| Watchdog and recovery | Prewarm, validator lifetimes, ordinary restart and silent trusted RPCs: stalled-thread and silent-service regressions, existing service/validator tests, one permitted content retry before quarantine. |
| Model admission/recovery | Multiple preview requests, retryable overload, descriptor cleanup, format/texture/stage behavior: eight new admission tests plus all 41 existing model tests and signed USDA/OBJ/USDZ timing controls. |

To reproduce the unchanged model baseline, run `run-model-tests.py --baseline REV`, with REV `20ed9473c40582c7718a6f03868cb1a2b88cf6e2`. All source and test files for that run come from that commit.

Required WidgetSandbox and Twidget source hashes are recorded in `required-sources.json`. The signed run verifies those exact bytes through the parent's committed gitlinks and records `source-inputs.json`. It still runs the measurements when source capture fails, but marks the result failed and exits nonzero. Both submodule gitlinks must point at commits containing those sources; a parent-only commit cannot capture them.

`verify-source-inputs.py OUTPUT.json --working-tree` checks the local source snapshot; omit the flag to verify clean-checkout inputs. The lab keeps the original render budget and six timed samples per path, adds per-sample readiness/load/render/content timings, and tests actual deferred-layout and raster watchdog execution in separate children.
