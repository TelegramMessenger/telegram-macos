# IsolatedSession scheduler: crate and parity only

This first stage does not change callers, platform backends, process isolation, Swift, existing tests, or any shared manifest. Add the crate’s single package entry to the existing Cargo.lock; the separately provided lock patch does so. The existing `rust/isolated-frame` crate is the only dependency. The root workspace's existing wildcard already includes this crate. The separately reviewed app switch is not part of this patch.

Reference: `1ee88d1038249e8e1a8d07c7df070874350f1fdf`, scheduler Git blob `28f330f1a6cc1260c70d7f62491e28e3b116f708`. The unmodified Swift scheduler was compiled with Swift 6.4.4 `-O -whole-module-optimization`. The TSV fixture contains the canonical, damaged and extreme cases, all 24 orderings of a cancellation/reply/timeout/crash race, and the first two deterministic random traces. It is the first 36 cases of the 290-case, 25,192-record captured Swift output, with empty final columns marked by a dash. The full raw recording has SHA-256 `d6bcee544fa8ee6b8fac60db99fc1e5f71ee49b8685df596fc72a84b386ec335`. The reference driver can be reproduced from the pull request evidence; no Swift test generator has been added to the tree.

```sh
cargo test --manifest-path rust/Cargo.toml -p telegram-isolated-session --release
ISOLATED_SWIFT_TRACES=/path/to/ordered-traces.tsv cargo test \
  --manifest-path rust/Cargo.toml -p telegram-isolated-session --release \
  --test swift_parity -- --ignored --nocapture
```

The parity comparison checks exact encoded bytes and attachment counts, external result IDs, generation, ready state, budget usage, exact floating-point wake and progress bits, and order of all effects at each step. The lifecycle tests additionally exercise host validation concurrent with cancellation/restart, explicit attachment ownership, refused invalid timeouts, and loss-budget recovery. The crate assumes the transport has already resolved and semantically validated an operation and its request, just as the Swift scheduler does. Its ingress independently rejects zero operation IDs and payloads above the framing maximum. The session clamps concurrency/waiting to the same 16-total bound enforced by IsolatedHelper before it supplies those fields to IsolatedTransport. Semantic reply checks remain the caller's responsibility between fetching and settling a candidate.

## Matched release measurement

Linux x86_64 Debian 13, AMD EPYC 9V74 cloud guest, pinned CPU 5, Swift 6.4.4, Rust 1.97.1. Swift and Rust launches alternated on the same core; 21 measured samples per workload, from three fresh processes with one unmeasured warmup and seven measured repetitions each. All benchmark checksums match. Runtime variation includes shared VM load; times are medians, with ranges in the capture artifact.

| Workload | Swift | Rust | Median speedup |
|--|--:|--:|--:|
| 20,000 sequential 512 B exchanges | 66.233 ms | 9.732 ms | 6.81× |
| 1,000 sequential 64 KiB exchanges | 45.606 ms | 8.121 ms | 5.62× |
| 128 saturated cycles, 160 admission attempts and 128 accepted per cycle, 4 KiB | 181.227 ms | 26.299 ms | 6.89× |
| 2,000 cancellation/crash/retry cycles, 512 B | 29.072 ms | 5.296 ms | 5.49× |

Whole benchmark-process peak RSS was 16,032–16,452 KiB for Swift and 1,108–1,392 KiB for Rust, measured by Linux `wait4` from a minimal C launcher, with each workload reported as the median of three processes. This includes runtime and OS allocations, not incremental Telegram memory. These workloads include protocol framing, in-process scheduling, request/reply validation and effect observation. They do not spawn helper processes, exercise the Swift/Rust bridge, or constitute app verification.
