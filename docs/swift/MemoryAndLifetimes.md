# Memory and Lifetimes

Read this before writing or reviewing Swift code that subscribes to signals, polls, caches, observes, installs monitors,
or keeps state for later. Every rule below comes from a leak that was actually found in this codebase. The last two
sections explain how to prove a leak and confirm a fix.

## Subscriptions (SwiftSignalKit)

**A long-lived `DisposableSet` never forgets.** `DisposableSet.add` keeps every disposable until the set itself is
disposed. Use it only for subscriptions that start once and live as long as their owner.

**Anything started repeatedly gets its own `MetaDisposable`.** That covers polls, reloads, retries, per-action requests
and "refresh on change" handlers. `set` disposes the previous run.

```swift
private let tasksDisposable = MetaDisposable()

private func loadTasks() {
    tasksDisposable.set(service.tasks().start(next: { [weak self] tasks in
        self?.apply(tasks)
    }))
}

deinit {
    tasksDisposable.dispose()
}
```

Bug that taught this: the AI sidebar's 3-second poll added three requests per tick to `actionsDisposable`. That kept
about 19 finished subscriptions a minute alive for the sidebar's whole life.

**`MetaDisposable.deinit` does not dispose its inner disposable.** Dispose every `MetaDisposable` in `deinit` (or
`onDeinit`). A forgotten one keeps its signal running and keeps whatever it captured alive.

**`let _ = signal.start(...)` on a signal that never completes is a leak.** Postbox views, promises and pipes never
complete. Keep the disposable and dispose it.

## Loom screens and libraries

- **Per-screen state lives in the closures of `<Feature>LoomLibrary.make(context:…)`,** so it dies with the screen.
  Capture `context` and controllers weakly (`[weak context]`) in those closures: the runtime, the screen and the
  library hold each other.
- **Every `implementSource` returns a cancel closure that disposes everything the source started.** The runtime calls
  it when the screen closes. Returning `{}` for a subscription that keeps running is a leak.
- **Work that must stop with the screen belongs in a source.** An action that starts a request keeps it in a
  `MetaDisposable` captured by `make` and replaces the previous run with `set`; `MetaDisposable` doesn't dispose
  itself on deinit, so anything long-lived goes through a source's cancel closure.
- **No globals, static stores or associated objects** for screen state (`lint-hosts.py` rejects them).
- **Background closures capture weakly, and UI objects are released on main.** A signal on a background queue that
  held the last reference to the chat list made it deinitialise on `PrepareQueue` and crash.
- **Objects whose `init` or `deinit` have side effects are lifetimes, not dead code.** An add-only `DisposableSet`, a
  session or an observer that nothing reads still keeps its subscription alive; removing it ends the feature.

## Closures

- Closures stored on anything that can outlive the screen capture the screen weakly: `[weak self]`, or the specific
  values they need.
  - "Can outlive the screen" includes singletons, cached contents, the window, `AccountContext`, static registries,
    timers and delayed requests.
- **`[weak self]` in an inner closure makes every enclosing closure capture `self` strongly.** Swift needs the
  outer closure to hold `self` so it can form the weak capture later. Inside a long-lived signal chain (`mapToSignal`,
  `beforeNext`, `mapToQueue` stored in the controller's disposables), that's a retain cycle. Build the `[weak self]`
  closure once outside the chain and call it from inside, or give every enclosing closure `[weak self]` too.
  - Bug that taught this: a `DispatchQueue.main.async { [weak self] … }` deep in `ChatController`'s history pipeline
    kept every chat ever opened alive.
  - Same family: a bare `self.property = value` inside such a chain. Store the value in an `Atomic` captured by value
    instead. This also removes the data race, since those closures run off the main thread.
- A delayed or async callback that does cleanup must clean up on every path. A `[weak item]` request that returns
  early when `item` is gone skips the cleanup. Do the cleanup outside the `guard`, or key it by id.
- The leaks tool shows a `[weak self]` capture as a path through a 32-byte block, a Swift weak side table. That block
  is not an owner.

## Static registries and caches

- **No strong views, rows or controllers in static dictionaries.** Use `WeakReference` (LoomNative,
  `Support/WeakReference.swift`) or remove the entry on every exit path.
  - Bug that taught this: a static map of fading chat activity rows kept them, and through them the chat's
    `ChatInteraction`, alive whenever a chat closed mid-fade.
- **Every cache needs a bound,** a count or byte budget plus idle eviction (see `ScopedImageCache` in LoomNative, `Graphics/ScopedImageCache.swift`), or a
  written reason why its size is bounded, such as "one entry per conversation opened this session".
  - A cache of objects that hold live state (streaming turns, drafts, confirmations) must not be evicted while
    something still shows them.
- **Request/response maps keyed by an id clear the id on every exit,** whether success, failure or timeout. Use
  `defer`, and drop replies that arrive late.
  - Bug that taught this: Dictator's MCP client kept every late reply for the life of the connection.

## Observers, monitors, timers

- **Block-based `NotificationCenter.addObserver(forName:object:queue:using:)` returns a token.** Store it and remove
  it by token. `removeObserver(self)` does not remove block observers.
- **Selector-based observers are zeroing** and are not owners, but remove them anyway when the object can be reused.
- **`NSEvent.addLocalMonitorForEvents` / `addGlobalMonitorForEvents`:** keep every token. One `removeMonitor()`
  removes all of them, and teardown calls it.
- **Window handlers** (`Window`, now in `packages/LoomAppKit`): `Window.removeAllHandlers(for:)` in teardown. `Window.remove(object:for:)` with no
  `modifierFlags` removes only flag-less handlers; pass `modifierFlags:` and `forceCheckFlags: true` for ⌘ shortcuts.
- **Timers and display links:** use block-based timers with `[weak self]`, and `invalidate()` in teardown.
  `Foundation.Timer(target:selector:)` and `CADisplayLink` retain their target.
- **Observers that get re-registered** (audio engine configuration, device lists) replace the previous registration
  instead of stacking.

## AppKit, WebKit, Foundation specifics

- **`WKUserContentController` retains its `WKScriptMessageHandler`.** Register a weak proxy and remove the handler when
  the web view is suspended or freed (see `WeakScriptMessageHandler` in LoomNative, `Support/WeakScriptMessageHandler.swift`).
- **A `URLSession` with a delegate retains the delegate until the session is invalidated.** Call
  `finishTasksAndInvalidate()` or `invalidateAndCancel()`, or use a delegate-free shared session.
- **`AVAudioEngine`:** install a tap with the format the input hardware uses now (`inputFormat(forBus: 0)` sample
  rate), not a cached one. Make the resampler follow the buffers that actually arrive.
- **`AXUIElement` calls on your own process run in-process, on the calling thread,** and go straight into AppKit.
  - Off the main thread, setting `kAXSelectedTextAttribute` on one of our own text views crashed Dictator
    (`dispatch_assert_queue_fail` in HIToolbox).
  - When the focused element's pid is `getpid()`, use AX only on the main thread, or fall back to posting key
    events.

## Proving a leak

1. **Count instances on the running Debug app.** `heap -s <pid>` takes about 6 s and pauses the app.
   - Take two snapshots a few minutes apart and diff the counts per class.
   - A type that grows at a steady rate while the app is idle (or in step with a timer) is a leak.
   - Compare against what should exist: one `AccountContext` per account plus open windows, one `ChatController`
     per open chat plus the floating assistant's chat and its spare.
2. **Save the whole graph once,** with `leaks <pid> --outputGraph=x.memgraph` (about 10 s pause), and analyse it
   offline. `heap x.memgraph`, `heap --addresses='<Type>' x.memgraph` and `leaks --traceTree=<addr> x.memgraph` all
   work on the file.
3. **Read `--traceTree` output for owners, not references.** Ignore paths through:
   - 32-byte weak side tables;
   - `ObjectIdentifier` sets;
   - `NSNotificationCenter` registrars (zeroing);
   - stack and register roots of worker threads (transient).

   An owner is a chain of `__strong` fields or closure captures that ends in a global, a static, or a singleton.
4. **Don't run `heap` or `leaks` against Dictator while someone is chatting.** The pause makes Telegram show
   "Dictator isn't running".

## Confirming a fix

- **In a test,** where the type can be built in isolation: hold a weak reference, drop the strong one inside an
  `autoreleasepool`, drain the run loop, then assert the weak reference is `nil`.
  - Add a control test that cuts the suspected edge, so the test proves the edge.
  - Dictator: XCTest in `tools/agent-harness/Tests/HarnessCoreTests`.
  - A Loom screen: a `LoomUITests` or flow test that builds the `LoomView`/runtime with the screen's libraries, closes
    it, and asserts the library's captured objects are freed.
  - AppKit helpers in `packages/LoomNative` or `packages/LoomAppKit`: a scratch SwiftPM package with absolute-path
    dependencies on the package and `submodules/telegram-ios/submodules/SSignalKit`. Call `NSApplication.shared`
    first, and register a placeholder `NSImage` with `setName(_:)` for every image name the code loads.
- **For subscriptions,** assert the count after N runs. For example, the pending map is empty after N completed,
  failed and timed-out requests.
- **On the app,** repeat the two-snapshot diff after the fix. The type should stay flat.
- **In a lab,** `SCREENLAB_HOLD=<s>` pauses screen-lab at the measured point and prints its pid for `leaks`, and the
  Debug app's `TG_ISOLATED_PROFILE=1 TG_LOOM_LAB=<dir> TG_LOOM_LAB_SCENE=leaks` run writes `<dir>/leaks.txt`, where
  every scene must say `freed`.
