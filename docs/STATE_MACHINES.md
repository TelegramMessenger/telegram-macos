# Modeling a lifecycle

For a request, recording, payment, call or subscription, write down each state, what owns it, and which events can arrive there. Keep presentation state in the Loom document. Put engine work and platform effects behind their existing interfaces.

| Current state | Event | Expected transition |
| --- | --- | --- |
| Idle | Start | Capture the input and request identity, enter pending and start one operation |
| Pending | Repeated start | Ignore it or cancel the previous operation according to the feature contract |
| Pending | Matching completion | Publish the result once and release the operation |
| Pending | Failure | Present the error and restore the actions that can be retried |
| Pending | Dismissal | Cancel work tied to this presentation and detach observers |
| Any | Stale completion | Leave the current request and presentation unchanged |

For operations that outlive their screen, model persistence and reconciliation separately. Test cancellation, duplicate callbacks, completion after dismissal and retry after failure. Verify the result with a controllable clock or fake service. See [state with signals](swift/StateWithSignals.md) and [memory and lifetimes](swift/MemoryAndLifetimes.md).
