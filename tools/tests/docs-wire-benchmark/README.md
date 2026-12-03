# Local document wire benchmark

Run `python3 tools/tests/docs-wire-benchmark/run.py OUTPUT_DIRECTORY`. This builds only a standalone unsigned SwiftPM executable in release mode with `-O` and reflection metadata disabled. It uses the current `DocumentXPC` and `DocumentServer` packages.

Two comparisons use the same generated 10 MiB PDF attachment:

- The former JSON/base64 encode and decode path versus current `DocumentWire`.
- Unchanged `NSAttributedString` RTFD import versus `DocumentParser.importText`, current wire round trip, and safe attributed-string reconstruction.

Each comparison records one first-use pair and 30 warm pairs, alternating execution order. Every pair verifies text, attachment filename, and exact attachment bytes outside the timed sections. `metrics.json` contains all raw nanosecond samples, medians, nearest-rank p95 values, ratios, fixture sizes, and parity results. `build.log` and `run.log` retain command output. Parse or parity failures exit nonzero; timing has no assertion.

This is a local serialization diagnostic, not the signed acceptance gate. It excludes XPC, sandbox enforcement, service startup, IPC scheduling, and client hashing. The signed same-run baseline and 1.10× budgets remain in `tools/tests/docs-lab/signed-run.sh`.
