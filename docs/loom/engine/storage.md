# Storage (`import store`)

Loom documents keep their own small key–value data in the account database (Postbox). Each document or widget sees one namespace that the host chooses for it. A document can't name, list or reach any other namespace, and it can't reach any other Postbox table.

```swift
import store

state count = 0 from store.watch("count", 0)

VStack {
    Text("Clicked \(count) times")
    Button("Click") { store.set("count", count + 1) }
    Button("Reset") { store.remove("count") }
}
on storeError(reason, key) { … }
```

## Where the data lives

**Choice: Postbox `ItemCacheTable`, one reserved collection id (`LoomStorePostbox.collectionId = -76`), one entry per namespace.** No change to `submodules/telegram-ios`.

| Option | Durable | Transactional | Observable | Enumerable | Why not / why |
|---|---|---|---|---|---|
| **ItemCacheTable, reserved collection** | yes: `put` writes the value box directly; the old low/high-water trimming is gone, and `clearItemCacheCollection` is only ever called with explicit ids (cached group-call peers) | yes, inside `postbox.transaction` | `PostboxViewKey.cachedItem(id)` per entry | no (we keep our own registry entry) | **Chosen.** Binary keys, no in-memory copy inside Postbox, one collection id isolates every Loom byte from TelegramCore's collections (0…63, 101, 102) and the app's (64…73 through `applicationSpecificItemCacheCollectionId`, and 100). Nothing uses negative ids. |
| Preferences table, reserved key prefix | yes | yes | yes, also by prefix | yes, by prefix | `PreferencesTable` keeps every entry it reads in an in-memory dictionary for the life of the account, every write is replayed through every preferences view, and the key space is shared with the 4-byte `PreferencesKeys` of TelegramCore and the app. Up to MBs of widget data don't belong there. |
| Notice table | yes | yes | yes | yes | `clearNoticeEntries()` ("reset tips") wipes everything. |
| Ordered item lists | yes | yes | yes | yes | Lists are replaced wholesale and loaded whole; the wrong shape for a map. |
| A new table | yes | yes | needs a new view | yes | Needs a schema change in shared code (`submodules/telegram-ios`) for no gain over a reserved collection. |
| Files next to the account (like `HTMLWidgetStorage`) | yes | no | no | yes | The owner asked for the account database; files are not transactional with it. |

**Layout inside the collection** (all keys are `ValueBoxKey`s in collection `-76`):

| Key | Value |
|---|---|
| `0x00` | The registry: every namespace id with its kind, label, bytes, key count and last write. Used for account totals, cleanup and the uninstall sweep; never shown to documents. |
| `0x01` + 32-byte namespace id | The namespace blob: magic `LST1`, then the sorted (key, value) pairs in the store codec. |

One blob per namespace keeps every write of a namespace atomic, makes `keys`, `clear` and uninstall one operation, and needs no range API that Postbox doesn't expose for this table. A blob is at most the namespace quota (1 MB by default) and writes are coalesced (above), so the write amplification is bounded; typical namespaces are a few KB.

**Risks of the choice.**
- The table is called a cache. If TelegramCore ever adds eviction or a clear-all to `ItemCacheTable`, Loom data goes with it. `LoomStoreIsolationTests.testAppBackendUsesOnlyTheReservedCollection` fails when any package uses a negative collection id, or when the backend calls anything but `retrieve/put/removeItemCacheEntry` (so never `clearItemCacheCollection` or `TelegramEngine.ItemCache.clear`).
- Durable means "as durable as the account database", and that is less than the server-backed rest of Postbox: Postbox drops the whole database on a downgrade or an unregistered schema version (`Postbox.swift` around 1931 and 1970), after three failed opens (the SqliteValueBox wipe valve), on Developer > Clear Database and when the keychain device key is lost. Everything else comes back from the server; Loom data does not. Documents must treat the store as a local preference store, not the only copy of anything valuable.

## Namespaces

A namespace is derived by the host, never by the document:

| Document | Namespace |
|---|---|
| Bundled app screen | `app` + screen id (`settings.archive`) |
| User or agent override of a screen | `override` + screen id + the signer's key fingerprint. **Not** the bundled screen's namespace: an override never reads what the app screen stored. |
| Widget (installed) | `widget` + widget id + typed publisher: `.signer(fingerprint)` or `.content(hash:, scope:)` |
| Other user document | `document` + id + typed publisher |
| Debug editor, previews, LoomLab | an in-memory store only, never the account's |

The publisher is typed (`"sig"` or `"hash"` is its own hashed part), so a content hash can never pose as a signer. An unsigned widget is scoped by where it lives (`scope`: the chat's peer id, or the message id), like `HTMLWidgetStorage`, so the same widget forwarded to another chat doesn't carry data across chats; its hash should be of the source, not of compiled `.loomb` bytes, so a compiler update doesn't orphan the data.

`LoomStoreNamespace` is built from these kinds only; its id is SHA-256 of a length-prefixed encoding of kind and parts, so `("a\u{0}b", "c")` and `("a", "b\u{0}c")` never collide and kinds never collide with each other. Documents with `meta sensitive = true` get no store at all. The `label` (first part, shown only to the host) is cut to 128 bytes of printable text.

## Isolation rules

- Loom code passes only keys. The library is built per document by `LoomStoreLibrary.make(store:namespace:)` with the namespace captured; no function takes or returns a namespace, and there is no "list namespaces" function.
- The `store` functions are `public` access, so untrusted documents (widgets) may call them; a document only gets an implementation when the host bound a namespace. Without one every call is `nil` and does nothing. For untrusted and user documents this is the only storage.
- The Postbox backend is the only code that touches Postbox, it lives in `packages/AppWiring` (`Sources/AppWiring/LoomStorePostbox.swift`), which the Mac app and `TelegramHost` share, and it only ever builds `ItemCacheEntryId(collectionId: -76, …)`. The `LoomStore` package has no Postbox dependency, so nothing in the Loom path can name another table.
- Keys: 1…256 bytes of UTF-8, no control, format, surrogate, private-use or unassigned scalars. Keys never become part of a Postbox key; they live inside the blob.
- Values: `null`, `bool`, `int`, finite `double`, `string`, `list`, `record` (spans are stored as their text). Depth ≤ 16, ≤ 100k nodes, strings ≤ 1 MiB, and the encoded value fits the namespace quota. Anything else is refused.
- Decoding a blob from disk is bounded by the same limits; a corrupt blob loads as empty, is logged without its contents, and is replaced by the next write.

## Limits (`LoomStoreLimits`, configurable per store and per namespace kind)

| What | Default |
|---|---|
| Bytes per namespace (encoded keys + values) | 1 MiB (app screens 4 MiB) |
| Keys per namespace | 5,000 |
| Key length | 256 bytes |
| Bytes per account, all namespaces | 64 MiB |
| Namespaces per account | 2,000 |
| Widgets and documents together | 16 MiB and 500 namespaces, so untrusted documents can't starve app screens |
| Write operations | 64/s sustained, burst 256, per namespace; widgets and documents also share 256/s, burst 1024 |
| Batches queued while a namespace loads | 64 |
| Flush delay | 250 ms for app screens and overrides, 2 s for widgets and documents |
| XPC requests | 32/s sustained, burst 128, ≤ 2 MiB, ≤ 256 operations each |

A write over a limit is refused as a whole (a batch is all-or-nothing) and the document's `on storeError(reason, key)` runs, with `reason` one of `quota`, `keys`, `key`, `value`, `rate`, `account`.

## Reads, writes and reactivity

- **Cache.** `LoomStore` (one per account) holds loaded namespaces in memory. `get`, `keys` and `usage` read it synchronously; they never touch Postbox.
- **Initial load.** When an account's store is first used (`AccountContext.loomStore`), it reads the registry and preloads, off main, every namespace while the total stays under 256 KB. A host that opens a document calls `prepare(namespace)` first; `store.watch` emits synchronously when the namespace is already loaded, so the value is in the slot before the first render; otherwise it emits once the load finishes.
- **Writes.** `set`, `remove` and `clear` validate the key and encode the value on the calling thread (bounded by the value limits; for documents in the app that is main), update the cache at once (so `get` and watchers see them in the same turn) and mark the namespace dirty. A serial utility queue builds the blobs and flushes dirty namespaces after the flush delay, in one Postbox transaction per flush (blobs + registry), and also when the app resigns active or hides, and synchronously (up to 1 s) when it terminates. A namespace is created only by its first write that stores something.
- **Watching.** `state x = initial from store.watch(key, default?)` follows a key: it emits the stored value, or `default` when the key is missing (no emission at all when it is missing and there is no default), and again after every change to that key from any document of the namespace, on main. `store.get` is not reactive: an expression using it is not re-evaluated when the key changes. Watchers are told on the next main-thread turn, so a read-modify-write in an action reads with `store.get`, which already sees every earlier write of the same turn.

## Widgets over XPC

Widgets draw in a sandboxed process, which has no Postbox. The app runs a `LoomStoreBroker`; each XPC connection gets one `LoomStoreBrokerSession` created by the app with the namespace it assigned when it launched that widget. Requests carry no namespace and no identity, so a widget process can't ask for another one.

- `LoomStoreXPC` (`@objc`): `store(_ request: Data, reply: (Data) -> Void)`. Any service interface can adopt it.
- Requests are the store codec: `load`, or a batch of `set`/`remove`/`clear` operations. Every request is untrusted input: size first, then a bounded decode, then the operation count, the rate limit, the key and value rules and the quotas, all on the store's queue.
- Replies: the snapshot for `load` (at most the namespace quota), `ok` with the usage, or an error. A broken or oversized request is a protocol error; the 8th ends the session (the connection is invalidated).
- **The boundary is the connection, not the process.** One `WidgetService.xpc` instance hosts every widget session of the app. A widget interpreter can only use the channel its session was given, but a compromised service process holds the channels of every live widget session in it, so it can reach those namespaces (never app screens', never other tables). Giving each untrusted publisher its own process or endpoint closes that; until then, the quotas and the untrusted budget bound the damage.
- The widget side, `LoomStoreRemote`, keeps a local mirror, applies writes optimistically, sends them in batches every 100 ms and reloads the snapshot when the broker refuses one.

## Hosts

- **App screens.** `installLoomStoreHooks()` sets `LoomScreenController.storeLibraries`. A screen whose document imports `store` and has an id gets `LoomStoreLibrary.make(session)` merged last into its libraries, with `.app(screen:)` for the bundled document and `.override(screen:, signer: "local")` while an override shows; `meta sensitive` screens get none.
- **Anything else.** `LoomStoreLibrary.make(store.session(namespace))` (or a `LoomStoreRemote` in a widget process) merged last over the host's libraries; the store library must never go through the process-wide plugin tables.
- **Tests.** `packages/LoomStore` (`swift test`): isolation, quotas, persistence across a relaunch on a directory backend, uninstall, `store.watch` in a real runtime, the broker over a real anonymous `NSXPCListener`, fuzzing of the codec and the broker, and the audit of the app backend.

## Lifetime

- Per account: the store is owned by the `AccountContext` and writes to its Postbox; logging out deletes the data with the account.
- Uninstall: `LoomStore.remove(namespace)` drops the cache entry, the blob and the registry row in one transaction, and revokes every open session and XPC broker session of that namespace (they answer `unavailable`), so a running widget can't write it back. A reinstall gets a fresh session. `sweep(kinds:keeping:)` removes namespaces of the given kinds that are no longer installed.

## Threats and answers

| Threat | Answer |
|---|---|
| A document reads another document's data | The namespace is captured in the library closure by the host; no API takes a namespace or lists them. Tested with two namespaces on one store. |
| A user override reads what the bundled screen stored | Overrides get their own `override` namespace with the signer fingerprint. |
| A compromised widget process asks for another namespace | The session's namespace is fixed when the app creates it for the connection; requests carry none. Tested over a real anonymous `NSXPCListener`. |
| Reaching other Postbox tables | The package has no Postbox; the backend only builds ids in collection -76. `LoomStoreIsolationTests` checks the sources. |
| Key or namespace collisions through separators | Keys stay inside the blob; namespace ids hash a length-prefixed encoding. |
| Filling the disk or the database | Per-namespace bytes and keys, an account total and a namespace count. |
| Write storms, main-thread or disk DoS | Token buckets per namespace and per XPC session; writes are coalesced; validation and encoding run off main. |
| Huge or deep values, NaN, non-data values | Bounded encoder and decoder (depth, nodes, string size), finite doubles only, spans stored as text. Fuzzed. |
| Corrupted or hostile blob on disk | Bounded decode; on failure the namespace loads empty and the error is logged without data. |
| Secrets end up in storage | `meta sensitive` documents get no store; nothing is logged with values; data stays in the encrypted account database. |
| Data outlives the widget or the account | Uninstall removes the namespace; logout removes the Postbox. |
| A future TelegramCore change evicts the collection | Audit test and this note. |
| The whole database is wiped (downgrade, open failures, Clear Database) | Accepted: the store is local; documents keep nothing they can't lose. |
| A compromised widget service process | Reaches only the sessions it hosts (above); quotas and the untrusted budget bound it. |
| Untrusted documents exhaust account limits | A separate untrusted budget (bytes, namespaces, shared write rate). |
| A widget writes its namespace back after uninstall | Sessions carry a generation; removal revokes them. |
| A content hash poses as a signer | Typed publisher parts. |
| An unsigned widget carries data between chats | Content namespaces are scoped by chat or message. |
| A hostile widget floods the Postbox queue | Per-namespace and shared untrusted rates, 2 s coalescing for untrusted writes. |
| A live override swap (Debug only: release builds have no override folder) carries slots filled by `store.watch` from the app namespace into the override | Known gap: `LoomView.update` copies non-secret state across documents; the override's own library is bound to its own namespace, but values already in slots carry over once. |
