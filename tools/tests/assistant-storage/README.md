# Assistant storage regression tests

Run the isolated suite against the current production storage sources:

```sh
python3 tools/tests/assistant-storage/run.py --repeat 3
```

For incremental development, add `--scratch /tmp/assistant-storage-validation`.
Only synthetic data in temporary directories is used. No real accounts, Keychain
entries, app preferences, or production databases are opened.

The suite exercises authenticated encryption, legacy migration, ciphertext and
header corruption, unavailable/wrong keys, locked writes, retry, interrupted
staging, private permissions, account namespaces, profile relocation, encrypted
recovery copies, attachments, widget state, audit minimization, hook outbox
migration, and database key rotation (reads with the previous key, resealing
mixed-key profiles, interrupted passes, writes and kept-aside copies during a
pass, restored files, and when completion may be reported). Existing history, conversation, damaged-storage, widget, and outbox
regressions run alongside those cases.

Storage implementations are read from their production files. The isolated
module supplies lightweight substitutes for Telegram logging, peer groups, the
unchanged Markdown renderer, MediaBox, and its signal interface. Media cache tests
therefore verify resource ownership and authorization with real temporary files,
not the full Postbox rendering pipeline.

Two existing tests are excluded from this isolated runner:

- `testPreviewDescribesVoiceAndStripsMarkdown` requires the full Markdown renderer.
- `testLocalStorageSurvivesAReloadOnAnOpaqueOrigin` requires WebKit subprocesses
  unavailable in the restricted test environment.

Those tests remain in the normal LocalAgent test target. A full application build
and the normal integration suite are still needed to validate app wiring and
Postbox rendering behavior.
