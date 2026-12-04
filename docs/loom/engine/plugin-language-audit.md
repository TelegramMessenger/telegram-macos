# Plugin language audit

> Mirrored to the engine repo as [docs/plugin-language-audit.md](https://github.com/TelegramMessenger/Loom/blob/main/docs/plugin-language-audit.md). Edit it there first, then copy the change here.

Baseline is origin/loom at `f69414cfa8`.

| Capability | Baseline | Round 2 |
| --- | --- | --- |
| Async errors | Exists. `try/catch` handles library failure, timeout, access denial, rate, and pending limits. | Reused for grouped calls and missing runtime grants. |
| Parallel await and cancellation | Partial. Sequential awaits and owner-driven teardown cancellation already worked. | `await all`, `await race`, branch cancellation, and `time.cancelAwaits()`. |
| Calendar date and time | Partial. Localized formatters accepted Unix timestamps. | A `date` type, ISO timestamp parsing and formatting, explicit time zones, and calendar day intervals. |
| JSON and typed decoding | Missing. Typed records did not validate host or wire data at runtime. | Bounded parse, sorted-key encoding, and runtime validation against a named Loom type. |
| User-defined closures and higher-order functions | Partial. Collection operators accepted inline lambdas. | Lexically scoped `let` closures and pure functions with `fn` parameters. |
| Generics-lite | Missing. Function annotations used concrete types. | Inferred type parameters on pure functions. |
| Optional chaining | Partial. Ordinary field access was nil-safe. | Explicit `?.field` syntax, including typed optional results. |
| Enum payload matching | Partial. Named enum cases were payload-free. | One typed payload per named case and `match` with a bound payload and lazy fallback. |
| Messaging between plugin parts | Partial. `emit` routed within one runtime or to its host. | A bounded, per-instance scope with `events.send` and `on message`. |
| Plugin journal | Partial. The editor traced host calls and writes. | `journal.print` with per-instance storage and quotas. |
| Editor debugger | Partial. The editor inspected source ranges and recorded actions and state. | Named handler breakpoints and stepping at compiled action and continuation boundaries. |

The per-instance runtime is exposed to the plugin host through the XPC source loader. UI and packaging in the plugin worktree are separate integration work. See the [security model](security.md), [async runtime guide](async.md), and [language reference](../../../packages/Loom/Sources/LoomCompiler/Docs/language.md).
