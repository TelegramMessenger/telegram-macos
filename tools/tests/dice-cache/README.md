The harness compiles the production payload cache and request pipeline against the real SwiftSignalKit sources. MediaBox fixtures model resource completion, disposal and refetching; tracked Data allocations expose retention outside the byte cache.

Run with an initialized submodule and an approved scratch directory:

```sh
python3 tools/tests/dice-cache/run.py --scratch /path/to/scratch/dice-cache
```

If this worktree has no initialized submodules, pass `--signal-kit /path/to/initialized/SSignalKit`. All generated sources, modules and executables stay under `--scratch`.

Coverage: 300 requested files, stable 21-file slot ordering, 4 MiB retention, warm reuse, oversized delivery without caching, pending downloads, cancellation before queued reads, metadata-only `take(1)`, disk eviction/refetch, idle expiry while a partial-pack subscription remains live, least-recently-used eviction, purge during a read and timer teardown. The full production `DiceCache` also runs against catalog fixtures to verify zero payload reads during warmup, public API delivery, synchronous warm delivery and silent cleanup. The fixture does not exercise encryption; production reads exclusively through `MediaResourceData.read()`.

Audited payload callers: `ChatDiceContentView`, `SlotsMediaContentView`, `DiceRollController`, `FetchCachedRepresentations` (dice and slots), `EmojiScreenEffect`, `StickerMediaContentView` and `PeerInfoController`. Slot callers depend on stable pack ordering and at least 21 entries; `PeerInfoController` takes the first emission for file metadata. Existing public signatures are unchanged, including `interactiveSymbolData(..., synchronous:)`, and a `synchronous: true` subscriber still gets a warm pack on the calling thread, once; other delivery arrives from the resource queue.

The animated emoji pack is held only as an index of its keys and the pack hash (`AnimatedEmojiStore`). The pack is read by `StickerPackReader.swift`, which parses only each item's index key from the raw cached entry and decodes only the wanted items; the harness replaces it with a fixture reader. The first lookup builds the index and returns the wanted items in that one read; items then live in a 128-item cache with a 10-minute idle expiry, keys the pack lacks are cached as missing for the current index, a read whose hash or keys differ publishes a new index and bumps `animatedEmojiPackGeneration`, and a hash-only check at most every 10 minutes catches pack updates. Dice and effect file lists load per emoji into a 32-entry cache (120 s idle) and stay live: an actualized dice or effects pack re-drives subscribers. The harness checks one read on the first open, no reads for cached and unknown keys, the negative cache, rebuilds from a lookup and from the hash check, the empty index while the pack is fetched, and live dice/effect updates.

Callers of the keyed API: `ChatController` (keys of the visible single-emoji messages and thread roots, resolved before the entries are built, only with big emoji on), `ChatThemeSelectorController`, `ChannelWallpapersController`, `AppAppearanceViewController`, `LoginWidgetConfirmation`, `AIAssistantSidebarController`, `AIAgentProfileController`, `StoryListView` and `StoriesHooksInstall`. `QrStudioController` still reads the whole pack through `animatedEmojies`, which loads it per subscription and keeps nothing in `DiceCache`.
