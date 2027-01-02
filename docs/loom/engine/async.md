# Async and await in Loom

> Mirrored to the engine repo as [docs/async.md](https://github.com/TelegramMessenger/Loom/blob/main/docs/async.md). Edit it there first, then copy the change here.

Loom actions can suspend on host operations with `await` instead of splitting control flow across `call.send("event", ...)` and `on event(...) { }` handlers.

```swift
.onTap(exclusive: true) {
    let ok = await ui.confirm(title, text)
    if ok {
        try {
            let r = await(timeout: 15) wallet.send(amount)
            status = r.ok ? "sent" : r.error
        } catch err {
            status = "failed: \(err)"
        }
    }
}
```

## Language rules

### Where `await` is allowed

`await` is valid **only inside action bodies**:
- view action modifiers (`.onTap`, `.onChange`, `.onMenu`, `.onLink`, `.onDrag`, `.onMove`, `.onReveal`, `.onLongPress`, `.onSwipe`, `.onHover`, `.onRemove`, `.onFocus`, `.onScrub`, `.onPage`, `.onDrop`, `.onDropHover`, `.onDoubleTap`, `.onMagnify`, `.onRotate`, `.onPress`, `.onScroll`, `.accessibilityAction`) and `Button("...") { ... }`;
- `on name(params) { ... }` handlers;
- action functions (`async func name(params) { ... }` and statement-body `func name(params) { ... }`), called from another action body.

Using `await` anywhere outside an action body — in view/layout expressions, modifiers, `state` or `meta` initializers, `source` arguments, view `let` bindings, or pure expression functions (`func f(x) = ...`) — is a **compile error** pointing at the `await` token.

### Calling async functions

```swift
await ui.confirm(title, text)
let ok = await ui.confirm(title, text, button, true)
let r = await(timeout: 5) api.fetch(id)
if await ui.confirm(title, text) { account.logout() }
```

- `await lib.fn(args...)` invokes a declared `.async` library function and suspends until it completes with a value or fails.
- `await(timeout: seconds) lib.fn(args...)` sets a per-call timeout in seconds (any expression evaluated before suspending). Passing `nil` uses the default timeout; a non-positive or non-finite value fails immediately with `"timeout"`.
- `await` may appear directly as a statement, on the right-hand side of `let`/`var`/assignment/compound assignment, or nested inside an expression within an action statement (for example `if await ui.confirm(...)`, `list.append(await api.next())`, `(await a()) + (await b())`, or short-circuiting `cond && await api.check()`, `cond ? await a() : await b()`). Short-circuit operators only evaluate and suspend on the branch that runs.
- Calling a non-async library function with `await`, or calling an async-only function without `await`, is a compile error.

### Locals, state and control flow

- **Locals live across awaits.** Every `let` and `var` in scope (including enclosing view `for` item/index, view `let` bindings, handler parameters, and action locals) is captured in the continuation frame when suspending and restored on resume.
- **State reads see the CURRENT state.** Reading a `state` slot after an `await` reads the runtime's live slot value at the moment the continuation resumes — including changes made by sources, the host, or other actions while suspended. Capture a slot in a `let` before `await` when you need the pre-await value.
- **Control flow:** `await` is allowed inside `if`/`else if`/`else`, nested blocks, `withAnimation(duration) { ... }` (the animation duration is re-applied when resuming inside the block), and `for item in list { ... }` / `for item, i in list { ... }` loops inside actions.
  - Action `for` loops snapshot the iterable expression once on entry and run iterations strictly sequentially, awaiting each iteration before starting the next.
- **Action functions:** `async func name(params) { ... }` (or `func name(params) { statements }` with a statement body) defines a reusable action helper that may contain `await`, mutations and an optional `return expr`. Call it from an action body with `await name(args)` (or `name(args)` when no return value is needed). Action helpers are inlined at compile time (up to depth 32, like `component`); calling one from a pure expression or view is a compile error.

### Error handling: `try { } catch err { }`

Loom uses structured **`try { ... } catch err { ... }`** (or `try { ... } catch { ... }` when the error value is unused) for async failures:

```swift
try {
    await store.flush()
    status = "saved"
} catch err {
    status = "error: \(err)"
}
```

- When an awaited call fails via `call.fail(errorValue)`, times out (`"timeout"`), or hits a runtime limit (`"limit"`, `"rate"`, `"denied"`, `"unimplemented"`), control transfers immediately to the innermost enclosing `catch` block with `err` bound to the failure `Value`.
- After the `catch` block completes, execution continues with the statements following `try`/`catch`.
- `try`/`catch` blocks may nest and may enclose `if`/`else`, `for` loops, and multiple `await` calls.
- An **uncaught** failure aborts that async invocation cleanly (no following statements in that chain run, no crash, and any `exclusive` guard is released).

### Re-entrancy guard: `exclusive`

Any action block or handler can opt into an `exclusive` re-entrancy guard:

```swift
exclusive on primary() {
    if await ui.confirm(l10n("Account.Confirm.Logout"), logoutText) {
        ui.closeModals()
        account.logout()
    }
}

Button("Send", exclusive: true) {
    let ok = await ui.confirm("Send", "Continue?")
    ...
}

Row(title: "Delete").onTap(exclusive: true) {
    ...
}
```

- **Semantics: ignore re-entrant calls.** While an invocation of an `exclusive` action is suspended awaiting a result, any subsequent invocation of the same action on the same element (or the same `on` handler) is **ignored** rather than queued.
- The guard is keyed by `(actionIndex, elementObjectIdentifier?)` without retaining the `Element`.
- The guard remains held across sequential awaits in the same invocation and is always released when the invocation finishes normally, aborts on an uncaught error, times out, or is cancelled.
- Actions without `exclusive` allow overlapping concurrent invocations; each invocation keeps its own isolated continuation frame and locals.

## Library side

### `LoomFunction.Kind.async`

`LoomFunction.Kind` adds `.async`:
- Signature: `([Value], LoomCall) -> Void`, registered with `libraries.implementAsync("lib.fn") { args, call in ... }`.
- Completion: the implementation completes **exactly once** with either `call.reply(value)` (default `.null`) or `call.fail(errorValue)`.
- Both `call.reply` and `call.fail` are thread-safe and may be called from any thread (including synchronously before the implementation returns). Any second call to `reply` or `fail`, or any call arriving after timeout or cancellation, is silently ignored.
- Optional cancellation hook: `call.onCancel { ... }` registers a cleanup closure invoked immediately if the await is cancelled (screen close, document reload, runtime replacement) or times out.
- **Coexistence with legacy event actions:** A library may declare both a legacy `.action` overload (e.g. `ui.confirm(event, title, text, ...)`) and a new `.async` overload (e.g. `ui.confirm(title, text, ...)`) under the same name. The compiler resolves `.async` under `await` and `.action` without `await`, checking arity and access per kind. Existing screens and `call.send("event", [...])` actions continue working unchanged.

### Built-in and app async functions

| Function | Access | Result / failure | Notes |
|---|---|---|---|
| `time.sleep(ms)` | `public` | `true` after `ms` ms | Standard library; timer cancelled immediately on close or timeout |
| `ui.confirm(title, text, button?, destructive?, cancel?)` | `user` | `Bool` (`true` OK, `false` cancel/dismiss) | Legacy `ui.confirm(event, ...)` action kept |
| `ui.choose(text, option, title?)` | `user` | `0` (OK), `1` (option), or `nil` (cancel) | Legacy `ui.choose(event, ...)` action kept |
| `store.flush()` | `public` | `true` when durable; fails `"unavailable"` if revoked | Flushes pending `LoomStore` writes to disk / XPC |
| `affiliateStart.apply(commission, duration)` | `app` | `Bool` (`true` applied, `false` cancelled/delayed) | Legacy `affiliateStart.apply(event, ...)` action kept |
| `business.geocode(lat, lon)` | `app` | `String` address (or `""`) | Legacy `business.geocode(event, ...)` action kept |

## Compiler and bytecode (format version 7)

### Lowering pipeline

Actions without `await`, action `for` loops, or `exclusive` compile through the existing direct path with **zero changes** to generated bytecode or format version.

Actions containing `await` or action `for` loops run through two passes in `LoomCompiler`:
1. **ANF expression lowering:** Any `await` inside an expression is hoisted into sequential temporary locals before the statement. Short-circuiting operators (`&&`, `||`, `??`, `?:`) whose conditional branches contain `await` desugar to `if`/`else` so untaken branches never call the async function.
2. **CPS transformation:** Each action body is lowered into a flat table of continuation `Action` entries in `Document.actions`, tracking:
   - the active success continuation (`nextAction`),
   - the active error continuation (`catchAction`, `catchLocal`) from the innermost enclosing `try`/`catch`,
   - the active `withAnimation` duration (re-wrapped onto resumed continuations),
   - fixed local slot indices (`<= 255`) so loop iterations and jumps never grow `locals`.
   - `if`/`else` branches converge at a shared join continuation via `.jump(joinAction)` without duplicating trailing code.
   - `for item[, i] in list` snapshots `$list` and `$idx = 0`, checks `$idx < count($list)` in a loop-header continuation, runs the body (possibly suspending across awaits), increments `$idx`, and tail-jumps back to the header.

### Bytecode additions (version 7)

`Document.formatVersion` is `7`, shared with the language timers (`timer` = action op `12`, `cancelTimer` = `13`). Documents that do not use v7 features continue writing format version `4`, `5`, or `6` byte-for-byte identically.

Two new `ActionOp` instructions (valid only in `version >= 7`):
- `14`: `awaitHost(function: Int32, args: [Int32], timeout: Int32, resultLocal: Int32, resume: Int32, catchLocal: Int32, onError: Int32)`
  - `timeout`, `resultLocal`, `resume`, `catchLocal`, `onError` encode `-1` (none) as `0` and index `k` as `k + 1`.
- `15`: `jump(action: Int32)`
  - Tail-jumps to another `Action` in `document.actions` with the current `locals` frame.

A trailing v7 section after `vectors` encodes the sorted indices of `Action`s with `exclusive == true`. It is written only when at least one action is exclusive, so timer-only v7 documents keep their bytes, and a v7 document that ends after `vectors` decodes with no exclusive actions.

`await` is not allowed in a timer's delay, key or body; timers inside async and exclusive handlers bind their handle to a fixed local slot.

`Document(data:)` validates every function index, expression index, argument count (`<= 16`), local index (`<= 255`), action index (`< actionCount`), and exclusive action index on decode.

## Runtime

### Execution and zero-cost sync fast path

- Every `Action` computes `isAsync` (`exclusive` or contains `.awaitHost`/`.jump`) at init/decode time.
- Sync actions (`!action.isAsync`) run on the untouched synchronous interpreter path with no continuation allocation or trampoline overhead.
- Async/loop actions run on a non-recursive trampoline loop bounded by `LoomRuntime.actionStepLimit` (100,000 steps per synchronous turn).

### Pending table, ordering and thread safety

- Pending continuations are stored in `pendingAwaits: [UInt64: PendingContinuation]` keyed by monotonic `callId`.
- `LoomCall` captures a lightweight token referencing the runtime **weakly**. Completing a call atomically claims completion (dropping duplicates), appends `(callId, result)` to a lock-protected FIFO completion queue, and schedules `drainCompletions()` on `DispatchQueue.main.async`.
- `drainCompletions()` runs on the main thread in exact completion order, checks that `callId` is still live in `pendingAwaits`, cancels its timeout timer, restores `locals`, writes the result or error local, resumes the continuation trampoline, and triggers `delegate?.loomRuntimeNeedsFlush(self)` if state changed.

### Cancellation and lifetime

All pending continuations are cancelled (timers cancelled, `onCancel` hooks fired, `pendingAwaits` and completion queue cleared, `exclusive` locks released) on:
- **Screen close:** `LoomScreenController.didRemovedFromStack()`, `LoomRuntime.cancelPendingAwaits()`, and `LoomRuntime.deinit`.
- **Live override / document reload:** `LoomView.update(context:document:)` stops sources and cancels pending awaits on the retired runtime.
- **Runtime replacement:** setting `runtime.replacement = next` immediately cancels all pending awaits on the replaced runtime.

A late `call.reply` or `call.fail` arriving after cancellation, timeout, or deallocation is dropped safely with no crash and no write to a dead runtime. Neither `LoomCall` nor timeout timers strongly retain `LoomRuntime` or any `Element`.

### Timeouts and trust limits

| Limit | `.untrusted` (widgets) | `.user` | `.app` |
|---|---|---|---|
| Max pending awaits | 8 | 32 | 256 |
| Rate limit (awaits/s, burst) | 10/s, burst 16 | 30/s, burst 40 | unlimited |
| Default timeout | 60 s | 60 s | 60 s |
| Max configurable timeout | 60 s | 60 s | 3600 s |

- Exceeding the pending cap fails the await with `"limit"`.
- Exceeding the rate bucket fails the await with `"rate"`.
- Calling an async function above the document's trust level fails with `"denied"` (and is already rejected at compile and load time).
- Reaching the timeout fails with `"timeout"` and marks the call completed so any later reply is ignored.
- At `.app` trust a host whose call waits on the user (a write behind a modal progress that Escape cancels) calls `call.waiveTimeout()`; the await then ends only when the call answers, is cancelled or the screen closes. A branch of `all` or `race` waives its whole await's timeout.

## Editor and gallery

- `LoomSyntax.keywords` highlights `async`, `await`, `try`, `catch`, and `exclusive`.
- `LoomCompletion` suggests those keywords and async library functions; after `await lib.`, async overloads of `lib` are ranked directly with their async signatures.
- Using `await` outside an action produces an inline diagnostic underlined at the `await` token in the code editor.
- The [demo pages](../tools/editor.md#demo-gallery) include the **Async & Await** page under Basics demonstrating `await ui.confirm`, a simulated async fetch with a `Spinner` and `try`/`catch` timeout handling, and sequential `for`-loop awaits.

## Await groups (format version 8)

`await all(lib.first(), lib.second())` and `await race(lib.first(), lib.second())`
start between two and eight library calls. The group checks access, pending
capacity, and rate for every branch before it starts any. `all` preserves
argument order. `race` resolves on the first completion, including failure.
A failure of either group, a race winner, timeout, or explicit cancellation
cancels unfinished branches. A group has one timeout, one captured caller
frame, and separate cancellation tokens for its branches. Use
`await(timeout: 2) all(...)` to override the timeout in seconds.

`time.cancelAwaits()` cancels suspended invocations in the current runtime.
Neither the normal continuation nor its error handler runs on explicit
cancellation. Launching the same action afterwards starts fresh. Restricted (user and untrusted) runtimes
also cancel pending work when their view is removed from its window.
