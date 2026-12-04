# UI state with SwiftSignalKit

Give the screen one owner for its immutable state. Publish complete snapshots from a `ValuePromise` after applying the reducer. Keep mutations on the owner’s queue so readers see a consistent snapshot of fields that change together.

Views project the fields they render into a small `Equatable` value with `map`. Use `distinctUntilChanged` on that projection to skip updates to unrelated fields. Use `combineLatest` when a view needs independent sources, such as screen state and appearance. Project a single snapshot once when its fields must stay consistent with each other.

```swift
let selection = state.get()
    |> map { $0.selection }
    |> distinctUntilChanged
    |> deliverOnMainQueue
let updates = selection |> mapToSignal { selection in
    Signal<Selection, NoError>.single(selection) |> delay(0, queue: .mainQueue())
}
selectionDisposable.set(updates.start(next: { [weak self] selection in
    self?.renderSelection(selection)
}))
```

`deliverOnMainQueue` can deliver synchronously on main. `mapToSignal` with a zero-delay main-queue signal replaces a pending render when another state arrives in the same turn. Apply `distinctUntilChanged` after coalescing as well if a transient change that returns to the last rendered value would otherwise trigger work.

State machines that must handle every transition, such as ordered draft edits or recording start and stop, process their changes before coalescing any rendering. Actions that read current state synchronously use the owner’s snapshot.

Publish explicit repeat actions, such as refreshing a picker after its visible descendants change, through a typed `ValuePipe`. An action can occur twice with the same state and still needs to reach an existing subscriber both times.

Keep subscriptions in a `MetaDisposable` and replace it when a reusable consumer changes owners. Dispose it on teardown. Capture UI owners weakly from signal closures. See [Memory and Lifetimes](MemoryAndLifetimes.md) for the retention rules.
