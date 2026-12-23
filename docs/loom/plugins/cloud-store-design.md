# Cloud-Synced Plugin Store (`store.sync`) — Architecture & Security Design (P-13)

## Status

**Designed and deferred.** Implementation is intentionally deferred until TelegramCore provides an end-to-end encrypted, per-plugin cloud key-value synchronization primitive (or encrypted Saved Messages / account-keyed cloud document channel with independent cross-device key verification). Implementing `store.sync` on top of unencrypted server-side MTProto storage or unverified account blobs would violate Telegram's plugin isolation and privacy invariants.

---

## 1. Motivation

`LoomStore` (`import store`) is backed by a device-local Postbox/SQLite store (`LoomStorePostbox`). Plugins such as **Read-Later**, **Reminders**, **Smart Search**, and **Quick Replies** store user-authored lists, tags, templates, and saved queries that users expect to follow them across macOS, iOS, and other signed-in devices.

---

## 2. Requirements & Invariants

1. **Opt-in permission:** A distinct `"store.sync"` manifest permission (separate from local `"store"`), unchecked by default in the install consent sheet, with explicit copy explaining that this plugin's private data is synchronized across the user's Telegram devices.
2. **End-to-end encryption (client-side):** Plugin state may contain chat references, notes, reminder titles, or search queries. Payloads **must** be encrypted on-device with a per-account, per-plugin derived symmetric key (`HKDF-SHA256(masterSyncKey, info: "loom-plugin-sync-v1:" + pluginId)`) before leaving the device, using AEAD (`ChaCha20-Poly1305` / `AES-256-GCM`) with `pluginId` + key name + version counter as AAD.
3. **Strict Hidden Chats & Secret Chats isolation:**
   - Before any value enters the sync queue, the host must run `PluginReadBackend.visible(...)` and reject or strip references to Secret Chats (`peer:3:*`, `message:*:2:*`) or Hidden Chats (`HiddenChatsContext`).
   - Sync must pause immediately when the user switches into Private Space, locks the app with a passcode, or enables Lockdown Mode.
4. **Hard quotas & rate limits:**
   - **Per-plugin cloud quota:** `256 KiB` total ciphertext across at most `256` keys (`<= 16 KiB` per value).
   - **Per-account total plugin sync quota:** `4 MiB` across all installed plugins (`<= 32` plugins).
   - **Write rate limit:** Coalesced debounced push at most once per `5 s` per plugin, max `60` sync operations/hour/plugin.
5. **Zero cross-plugin leakage:** Each plugin is isolated to its own cryptographic namespace (`pluginId` + publisher identity when signed). Unsigned development plugins (`developmentFolder != nil`) are **never** eligible for `store.sync` to avoid polluting or overwriting signed production data.
6. **Deterministic conflict resolution:** Last-Write-Wins (LWW) per key using `(HybridLogicalClock, deviceId)` metadata stored inside the AEAD payload, with optional tombstones retained for `30` days so deletes propagate reliably across offline devices.
7. **Complete erasure on uninstall or revocation:** Removing a plugin or revoking `"store.sync"` in Settings issues a signed/authenticated purge of the plugin's cloud namespace and rotates/erases the local derived key.

---

## 3. Proposed API Surface (When Prerequisites Land)

- **Manifest permission:** `{ "id": "store.sync", "reason": "Sync your reading list across devices." }`
- **Loom API:** Opt-in namespace on `import store`:
  - `store.syncSet(key, value)` / `store.syncRemove(key)` / `store.syncWatch(key, default)` (or a `sync: true` option on `store.set` / `store.watch` so local-only ephemeral cache keys stay local and never consume the 256 KiB cloud quota).
  - `store.syncStatus()` source returning `{ enabled: bool, pending: int, lastSyncedAt: int?, quotaUsedBytes: int, quotaLimitBytes: int }`.
  - Structured error reporting via existing `on storeError(op, key, reason)` (adding `"syncQuotaExceeded"` and `"syncUnavailable"`).

---

## 4. Why Implementation Is Deferred Today

An audit of `submodules/telegram-ios/submodules/TelegramCore` shows no existing E2E-encrypted cross-device key-value sync RPC for third-party plugin namespaces:
- Plain server-side preferences (`account.saveAppConfig` / custom MTProto blobs) are **not** end-to-end encrypted with a user-held cross-device key and would expose plugin metadata (notes, search terms, reminder titles, peer references) to servers.
- Repurposing user-visible Saved Messages (`peerId == self`) as a transport would pollute the user's chat history, break message-search expectations, and violate the rule that plugins never send messages without per-action confirmation.
- Client-only local keys without a verified cross-device key-exchange protocol (e.g., Telegram Passkey / 2FA SRP-derived sync key or device-to-device QR key transfer) cannot decrypt data on a second device safely.

### Prerequisites Before Implementing

1. Introduce an authenticated, E2E-encrypted cross-device sync master key in TelegramCore (derived or exchanged across authorized sessions without server access).
2. Add a dedicated MTProto opaque encrypted KV endpoint (or encrypted hidden cloud folder isolated from Saved Messages) with server-enforced per-namespace byte caps (`256 KiB`).
3. Wire `LoomStoreSyncEngine` behind `LoomPluginRegistry`, gated by `store.sync` consent, Hidden Chats filtering, and Settings purge controls.
