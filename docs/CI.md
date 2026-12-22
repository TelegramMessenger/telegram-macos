# CI publication and caches

## Publication and auxiliary work

The `deploy` stage finishes before `dictator` or the symbols jobs in the
`auxiliary` stage can start. Both auxiliary jobs use `when: always`, so a failed
beta deployment does not skip them. Every job retains `telegram-mac-build` as its GitLab
resource group. `internal.sh`, `harness.sh` and `symbols.sh` also hold the same
machine lock, including during symbol uploads and Bot API use. Dictator and
symbols may run in either order after deployment, but never concurrently on
the shared runner. No runner isolation is assumed.

Beta, more-glass and release omit dSYM copies and compression during the build.
They capture the Google service plist and commit before deployment removes the
app, then clone every post-relink archive dSYM into a persistent runner bundle
before deployment starts. Publication requires successful preservation, so a
copy failure or cancellation cannot publish a build without durable symbols.
`cp -cR` uses APFS clones, with a regular copy fallback;
the originals stay in `~/build-<tag>/telegrammacos.xcarchive/dSYMs`. A deployment
failure leaves the preserved bundle available. The
original archive's `SharedCore.framework.dSYM` is required; symbols are never
reconstructed from a thinned app or DerivedData.

Bundles live at
`${TELEGRAM_SYMBOLS_ROOT:-${TELEGRAM_BUILD_ROOT:-$HOME}/telegram-symbols}/<project>/<pipeline>/<channel>/<job>-<unique>`.
They survive checkout cleaning, later builds and job retries. The matching
symbols job reads these bundles locally under the machine lock, compresses them,
uploads to Crashlytics for beta and Telegram, then updates the UUID index.
Channel runner tags must select the same persistent runner or mounted volume;
missing bundles fail visibly. Each collection logs its measured uncompressed
size in KiB and stores `dsyms-size-kib.txt`. No existing runner archive was
available for a representative measurement during this change. Budget for
multi-gigabyte dSYMs; no symbol bytes enter GitLab's 1 GB artifact limit.
Without clone savings, estimate roughly twice the measured dSYM size per
retained attempt for its copied symbols and ZIP, plus the original archive.
The Crashlytics ZIP keeps dSYM bundles at its root, and the index retains the
10-character commit format consumed by crashbot.
Crashlytics, document upload and index updates retry three times; GitLab retries
the auxiliary job twice. Symbol failures remain visible as allowed failures
without withdrawing an already published build. Retry the symbols job, or run
`bash buildbox/symbols.sh /absolute/path/to/preserved/bundle` on its runner.
This entrypoint takes the machine lock. Checkpoints persist with each bundle,
so job retries reuse accepted document uploads and completed service uploads.
A lost upload response can still cause a duplicate document. Keep bundles until
`.telegram-uploaded` exists (and `.crashlytics-uploaded` for beta) and the
operational retention period has elapsed;
review disk usage weekly and remove completed bundles only under the machine
lock. Failed bundles must remain available for recovery.

Roll out in this order: deploy toolbox first, then restart the updated crashbot,
then enable the app pipeline changes. The toolbox must provide
`deploy-symbols.sh` before the pipeline invokes it, and crashbot must support
bounded delayed-symbol handling before publication defers the symbols upload.
All writers of the dSYM channel index,
including harness uploads, must share `DSYM_INDEX_LOCK_DIR` on a filesystem with
working `flock`, or run on one machine (default `~/.telegram-dsym-index-locks`).
Crashbot waits only for missing index UUIDs of Telegram's own binaries. Pending
reports expire after two hours and the queue is capped at 100; expired and
overflow reports post with the symbols available, and processing exceptions
forward the original report. Index checks precede dSYM downloads on replay.
The index lock is local by default; separate hosts require a shared lock
filesystem with working `flock` or a single index writer.

Deployment signs and prepares submission ZIPs with `TELEGRAM_DEPLOY_WORKERS=1`
by default. Higher values explicitly opt into parallel signing against the
keychain. Notarization waits run with `TELEGRAM_NOTARIZE_WORKERS=3`. Stapling,
final compression, archive verification and update signatures run serially.
The DMG is also built and verified before the barrier. No archive or DMG uploads
begin until all of these steps succeed.
`XZ_ARCHIVE_THREADS` defaults to 0 (xz's automatic CPU selection), restoring the
previous throughput setting; serial final compression avoids multiplying that
CPU demand across variants. An explicit thread limit remains available.
Uploads run with `TELEGRAM_UPLOAD_WORKERS=3`; feed creation waits for every
referenced artifact. Feed files and the exact snapshot used for server CAS and channel
posting are unique per deploy; the remote feed lock and immutable archive
checks remain in force.

The locked `internal.sh` pipeline exports `TELEGRAM_VERIFIED_SOURCE_APP` only
after `verify-build.sh` succeeds. `thin-app.sh` skips its repeated input scan
only for that exact unchanged source path; standalone calls still scan input.
Thinned output, relinked SharedCore and final extracted packages remain checked.

## Persistent build caches

CI uses persistent caches below `$HOME/Library/Caches/TelegramCI/<configuration>`.
`buildbox/build-mac.sh` sets the configuration namespace, with a separate suffix
for harness builds. These paths are outside the synchronized checkout and the
build output that is deleted before an archive. Source synchronization still
uses `rsync --delete`; no cache exclusions hide removed source files.
Outside `CI=true`, default paths add `worktrees/<physical-repository-root-hash>/`
before the configuration namespace, including direct framework and Rust wrapper
invocations. Separate local worktrees therefore keep separate Cargo and
FrameworkDerivedData outputs. Symlink aliases of one checkout reuse its cache.
Explicit individual path overrides remain the caller's responsibility.

Before archiving, SharedCore intermediates in the selected DerivedData cache
are removed if their `.link-record` is missing or older than the binary, forcing
a fresh link. The record contains the working directory, linker wrapper and
arguments for incremental replay. When `TELEGRAM_DERIVED_DATA_PATH` is unset,
cleanup checks both the resolved default cache and Xcode's legacy
`~/Library/Developer/Xcode/DerivedData/Telegram-Mac-*` locations.

| Variable | Default within the namespace | Purpose |
|---|---|---|
| `TELEGRAM_DERIVED_DATA_PATH` | `DerivedData` | Release archive intermediates |
| `TELEGRAM_FRAMEWORK_DERIVED_DATA_PATH` | `FrameworkDerivedData` | Framework build intermediates, separated per framework |
| `TELEGRAM_SWIFTPM_CACHE_PATH` | `SourcePackages` | Xcode Swift package checkouts and artifacts |
| `TELEGRAM_CARGO_CACHE_PATH` | `Cargo` | Rust target directories, separated per engine |
| `TELEGRAM_CAS_PATH` | `CompilationCache` | Opt-in Xcode compilation cache |

Set `TELEGRAM_CACHE_ROOT` to a persistent local SSD directory owned by the runner
account. The individual path variables can override the defaults. Paths must be
absolute and outside source/build output trees, including through symlinks.
`TELEGRAM_CACHE_NAMESPACE` can isolate another runner or toolchain experiment;
use letters, digits, dots, underscores or hyphens. All machines sharing a cache
must use the same toolchain and remain serialized; the GitLab resource group and
machine lock are still required. Do not mount one DerivedData directory into
concurrent builds. Cache directories are rebuildable and must never be used as
the source of release symbols or published artifacts.

Rust output stamps continue to hash inputs, dependencies and toolchain versions,
and verify produced libraries and bindings. Rebuilding a changed engine deletes
its packaged output but keeps Cargo's target cache. Nova's upstream builder owns
its target path, so the wrapper links that path to the persistent engine cache.
Cargo still validates its own incremental dependencies on each invocation.

Compilation caching stays disabled unless `TELEGRAM_COMPILATION_CACHE=YES` is
set. `NO` or an unset variable explicitly passes
`COMPILATION_CACHE_ENABLE_CACHING=NO`. The opt-in passes
`COMPILATION_CACHE_CAS_PATH`, enables diagnostic remarks and turns explicitly
built Swift modules back on (Release builds turn them off, see
[BUILD_SPEED.md](BUILD_SPEED.md)), because caching needs them. Use a supported
runner Xcode first; Apple introduced this feature as an opt-in in
[Xcode 26](https://developer.apple.com/documentation/xcode-release-notes/xcode-26-release-notes).
The public [build settings reference](https://developer.apple.com/documentation/xcode/build-settings-reference)
describes the enable/diagnostics switches; the installed Xcode build system must
also support `COMPILATION_CACHE_CAS_PATH`.

## Measuring a trial

1. Keep runner hardware, Xcode, commit, channel and concurrency constant. Record
   the existing warm-cache baseline before moving cache locations. The first
   build at the new location will be cold.
2. Run the same approved pipeline twice with `TELEGRAM_COMPILATION_CACHE=YES`.
   Logs print the resolved cache paths. Verify the archive command contains
   `COMPILATION_CACHE_CAS_PATH` and compiler commands use the expected CAS.
3. Compare `timings.tsv`, the archive's Build Timing Summary, framework stamp
   skips, and compilation cache diagnostics in `.ci-build-logs/`. For example:
   `rg -i 'cache (hit|miss)|cache-(hit|miss)|replay|cas-path' xcodebuild.log.archive`.
   Diagnostic wording depends on Xcode. Count explicit compiler cache hits and
   misses separately; an unchanged incremental build that schedules no compiler
   tasks has no cache-hit denominator.
4. To measure CAS reuse independently of DerivedData, rotate only DerivedData
   between two runs while preserving CAS, sources and SwiftPM caches. Do this
   only with the runner idle and under its normal machine lock. Also test a
   branch switch and restore to exercise real repeated compilation inputs.
5. Retain build timing and hit/miss counts with both configurations before
   deciding whether to enable caching more broadly. Expected savings range from
   zero on existing warm builds to several minutes on repeated compilation;
   cache persistence alone is not evidence of a hit.

Monitor disk usage with `du -sh "$TELEGRAM_CACHE_ROOT"` and provision a runner
disk quota or alert. Review cache usage weekly; remove unused namespace/toolchain
directories after seven idle days under the machine lock. If a live namespace
exceeds the runner's disk budget, remove its rebuildable caches only while the
runner is idle. No automatic deletion runs during builds, so active compiler
databases cannot disappear underneath workers.
