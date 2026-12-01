# Recognition integration checks

Run `python3 tools/tests/docs-recognition/run.py /tmp/docs-recognition-results` from the worktree. The output directory contains the generated package and `tests.log`.

The harness extracts the current production `TextRecognizing` class on every run, uses the repository's real SwiftSignalKit and DocumentXPC value types, and substitutes the transport plus Postbox/cache/language dependencies. It does not build the app or sign code.

Nine checks cover text/QR geometry and language mapping, progress, cache hits, legacy cache refresh, uncached placeholders with subsequent healthy recovery, the explicit (assistant) error when the service is unavailable, cancellation of transport and late callbacks, cancellation during language mapping, asynchronous caching after successful completion, and successful recognition without Postbox. These are integration correctness checks, not performance measurements or evidence that a signed XPC service can run Vision. Use `tools/tests/docs-lab/signed-run.sh` for the latter.
