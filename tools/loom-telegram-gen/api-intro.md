# TelegramEngine API in Loom

```loom
import telegram

state peerId = nil
state chats = nil from telegram.chats.filtered(filter: "unread", count: 30)
state messages = [] from telegram.chats.lastMessages(peerId: peerId, count: 20)
state ev = nil from telegram.events.onNewMessage(filter: "mentions", peerId: peerId)
state stats = nil from telegram.analytics.messageStats(peerId: peerId, maxMessages: 2000, topWordsLimit: 20)
state ranked = nil from telegram.search.ranked(query: "release", count: 20)
state tree = nil from telegram.messages.threadTree(peerId: peerId, rootMessageId: "message:2:42:0:7", maxDepth: 4, maxNodes: 100)
```

This inventory covers explicitly public functions in the authorized and unauthorized engine façades at telegram-ios revision `5bb37a568d4c7f1d5228ca88a9326169f9411419`, plus Round 3 event streams, app-confirmed write operations, off-main power queries, shared subscriptions, and incremental list updates (**247 functions total: 216 sources + 31 confirmed async writes**).

The classification is conservative. Every read and event source is strictly read-only and non-sensitive; every write operation (`telegram.write.*`) requires explicit user approval in an app-rendered confirmation sheet (`trust: .app`) and a write permission (`messages.write`, `chats.write`, `contacts.write` or a narrower grant such as `drafts.write`, `messages.markRead` or `chats.mute`). Plugins remain untrusted `.loom` source only (no external `.loomb` bytecode), and nothing reaches native code, local files, or processes. Secret-chat peers and message namespaces, phone numbers, raw media bytes, file paths, access hashes, wallet/TON keys, payment forms, billing credentials, and gift ownership blockchain addresses are never exposed. Message text remains gated behind `messages.read` (never leaked into `chats.read`). Statistics endpoints (`stats.read`) are gated on `CachedChannelData.flags.contains(.canViewStats)` before constructing any stats context.

## Delivery modes and live updates audit

Every source declares one of four explicit `TelegramReadDelivery` modes on `TelegramReadSource.delivery` (and in `demo.telegram.libraries.json` as `"delivery"`):

| Delivery | `isLive` | `once` | `supportsAsync` | Semantics |
| --- | --- | --- | --- | --- |
| `live` | `true` | `false` | `false` | Continuous reactive subscription backed by `AccountViewTracker`, Postbox `combinedView`, `EngineData.subscribe`, or a live context (`StarsContext`, `PeerStoryListContext`, `ProfileGiftsContext`, `GroupsInCommonContext`, `*StatsContext`). Emits automatically on every change until disposed. |
| `progressive` | `false` | `false` | `true` | Multi-step request that emits intermediate state (e.g., `.loading` or cached local results followed by a final network result) and then completes. |
| `once` | `false` | `true` | `true` | Single-result query. Emits the first value (or `nil` if empty), immediately cancels the signal, and releases its budget slot. |
| `sync` | `false` | `true` | `true` | Synchronous local Postbox/memory lookup that emits once and completes immediately. |

### Round 1 → Round 2 live updates audit

Round 1 exposed 128 sources (62 marked `stream`, 66 `once`/`sync`). Auditing every binding against `TelegramCore` found 7 mislabeled one-shot bugs, 6 one-shot sources with direct live Postbox counterparts, 2 mislabeled network RPCs, and 12 multi-step progressive requests:

| Source(s) | Round 1 | Round 2 | What changed |
| --- | --- | --- | --- |
| `telegram.chats.lastMessages` | bare Postbox view, missing live metadata | **`live`** (upgraded) | Switched to `viewTracker.aroundMessageHistoryViewForLocation` (proper hole handling) and projected `MessageHistoryEntry` so new arrivals, edits (`isEdited`/`editedAt`), deletes, reactions (`reactions`), pins (`isPinned`), and read state (`isRead`) push live. |
| `telegram.chats.list` | bare `engine.messages.chatList` | **`live`** (upgraded) | Switched to `viewTracker.tailChatListView` with full `messageCounters` (`unreadMentionCount`, `unreadReactionCount`, `unreadPollVoteCount`), `isPinned`, `isForum`, and pagination `cursor`. |
| `telegram.calls.current` | broken `stream` (one-shot RPC + tx) | **`live`** (fixed) | Backed by `EngineData.Item.Peer.GroupCallDescription` live Postbox view. |
| `telegram.stickers.isSaved`, `telegram.stickers.isGifSaved` | broken `stream` (one-shot tx) | **`live`** (fixed) | Backed by live `PostboxViewKey.orderedItemList` (`CloudSavedStickers` / `CloudRecentGifs`) + `distinctUntilChanged`. |
| `telegram.bots.recentInline` | broken `stream` (`take(1)` inside engine) | **`live`** (fixed) | Backed by live `PostboxViewKey.orderedItemList(CloudRecentInlineBots)` without `take(1)`. |
| `telegram.stickers.searchPacks`, `telegram.stickers.searchEmojiPacks` | broken `stream` (one-shot tx) | **`live`** (fixed) | Backed by live `PostboxViewKey.itemCollectionInfos` filtered locally on every pack change. |
| `telegram.chats.folders`, `unreadPeerIds`, `localChannelIds`, `pinnedTopics`, `isInCollapsedCommunity`, `communities` | `once` | **`live`** (upgraded) | Re-backed by `updatedChatListFilters`, `viewTracker.tailChatListView` predicates, `messageHistoryThreadIndex`, and `updatedCommunitiesState`. |
| `telegram.chats.onlineCount`, `telegram.chats.searchForumTopics` | mislabeled `stream` | **`once`** (reclassified) | Single server RPCs (`messages.getOnlines`, `channels.getForumTopics`) with no server push invalidation. |
| `messages.load`, `profile.resolveUsername`, `profile.validateUsername`, `stickers.validatePackName`, `stickers.cachedPack`, `stickers.loadPack`, `stickers.search`, `stickers.searchEmoji`, `chats.searchMembers`, `themes.chatThemes`, `themes.list`, `themes.wallpapers` | conflated with `stream` | **`progressive`** (reclassified) | Finite cache-to-network or loading-to-ready requests that emit 1–2 snapshots and complete; they do not stream ongoing mutations. |

### Why remaining non-live sources are not continuous `live`

- **Remote paginated search (`search.messages`, `search.hashtag`, `search.count`, `search.gifs`, `messages.search`, `messages.searchHashtag`, `messages.searchCount`, `feed.search`)**: Telegram's search RPCs return server-evaluated snapshots with opaque pagination cursors; Postbox has no continuous push subscription for arbitrary server search predicates.
- **Transient server checks & link/media resolution (`messages.byLink`, `messages.link`, `messages.download`, `messages.readStats`, `messages.author`, `messages.findAtTime`, `profile.usernameAvailability`, `chats.boostStatus`, `chats.onlineCount`, `chats.members`, `chats.searchForumTopics`, `stories.get`, `stories.link`, `calls.serverTime`, `localization.*`, `gifts.collectible`, `gifts.upgradeAttributes`)**: Backed by one-shot MTProto RPCs with no server invalidation stream.
- **Local one-shot searches (`search.chats`, `chats.searchLocalPeers`, `contacts.search`, `stickers.searchEmojiKeywords`)**: Snapshot queries over Postbox search indexes (`messages.get` also remains an explicit one-shot counterpart to live `messages.watch`).
- **Synchronous in-memory queries (`stories.pendingId`, `messages.locallyDeleted`, `messages.remotelyDeleted`, `messages.lookupCorrelationId`)**: Return immediately without a `Signal`.

## Query catalog (Round 2 highlights)

### Messages (`messages.read`)

| Source | Parameters | Delivery | Notes |
| --- | --- | --- | --- |
| `telegram.chats.lastMessages` | `peerId, count=30` | `live` | Latest messages in chat; updates live on arrival, edit, delete, reaction, pin, read state. |
| `telegram.messages.unread` | `count=30, cursor=nil, folder=nil, folderId=nil, includeMuted=true` | `live` | Incoming messages after each chat's read marker across all visible chats, newest first, paginated. |
| `telegram.messages.history` | `peerId, count=30, cursor=nil` | `live` | Chat history from the newest message back, paginated. |
| `telegram.messages.inRange` | `peerId, from, to, count=50, cursor=nil` | `live` | Messages in Unix timestamp range `[from, to]` inclusive, with cursor pagination. |
| `telegram.messages.forDay` | `peerId, date, tzOffset=0, count=50, cursor=nil` | `live` | Messages for a calendar day (`YYYY-MM-DD`, validated Gregorian) in the given UTC offset (seconds). |
| `telegram.messages.around` | `peerId, messageId, count=30` | `live` | Window centered on `messageId`, returning `earlierCursor` and `laterCursor`. |
| `telegram.messages.pinned` | `peerId, count=50, cursor=nil` | `live` | Pinned messages in chat, paginated. |
| `telegram.messages.thread` | `peerId, threadId, count=30, cursor=nil` | `live` | Reply thread or forum topic messages, paginated. |
| `telegram.messages.threadInfo` | `peerId, threadId` | `live` | Thread/topic title, icon, author, unread counters, read watermarks, closed/hidden flags. |
| `telegram.messages.media` | `peerId, filter="media", count=50, cursor=nil` | `live` | Shared media gallery per chat (`media`, `photos`, `videos`, `files`, `music`, `links`, `voice`, `roundVideos`, `voiceOrVideo`, `gifs`, `polls`, `pinned`, `liveLocations`). |
| `telegram.messages.mediaCounts` | `peerId` | `live` | Counts across every shared-media tag category in a chat. |
| `telegram.messages.unseenCounters` | `peerId` | `live` | Pure read-only counts and lowest message IDs for unread mentions, reactions-to-me, and poll votes. |
| `telegram.messages.unseenMentions` | `peerId, count=30, cursor=nil` | `live` | Unread mention messages in chat (read-only; never clears counters). |
| `telegram.messages.unseenReactions` | `peerId, count=30, cursor=nil` | `live` | Messages with unseen reactions to the current user (read-only; never clears counters). |
| `telegram.messages.top` | `peerId` | `live` | Latest message in chat. |
| `telegram.messages.group` | `messageId` | `live` | All messages in an album / media group. |
| `telegram.messages.byLink` | `link` | `once` | Resolves `t.me/<user>/<msgId>`, `t.me/<user>/<topic>/<msgId>`, or `t.me/c/<id>/<msgId>`. |
| `telegram.messages.activeLiveLocations` | — | `live` | Outgoing active live location messages across chats. |
| `telegram.messages.peerLiveLocations` | `peerId` | `live` | Active live location messages in a specific chat. |
| `telegram.messages.translationAvailability` | `peerId=nil` | `live` | Account-level translation/summarization feature flags plus optional per-chat auto-translate / hidden state. |
| `telegram.messages.summary` | `messageId` | `live` | Cached message summary (`SummarizationMessageAttribute`) and translation (`TranslationMessageAttribute`). |

### Search (`messages.read`, `chats.read`, `stickers.read`)

| Source | Parameters | Delivery | Permission | Notes |
| --- | --- | --- | --- | --- |
| `telegram.search.messages` | `query, filter="all", peerId=nil, count=50, cursor=nil, fromPeerId=nil, minDate=nil, maxDate=nil, scope="everywhere", folderId=nil` | `once` | `messages.read` | In-chat or global search with media/type filters, sender filter, date range, scope (`everywhere`, `channels`, `groups`, `private`, `bots`, `posts`), folder ID, and cursor pagination. |
| `telegram.search.hashtag` | `hashtag, peerId=nil, count=50, cursor=nil` | `once` | `messages.read` | Hashtag search in a chat or globally, with cursor pagination. |
| `telegram.search.count` | `query, filter="all", peerId=nil, fromPeerId=nil, minDate=nil, maxDate=nil` | `once` | `messages.read` | Match count for a filtered message search. |
| `telegram.search.chats` | `query, scope="everywhere"` | `once` | `chats.read` | Local peer/chat search scoped by chat kind. |
| `telegram.search.gifs` | `query, cursor=nil` | `once` | `stickers.read` | GIF search with offset cursor pagination. |

### Chats, folders, threads & unread state (`chats.read`)

| Source | Parameters | Delivery | Notes |
| --- | --- | --- | --- |
| `telegram.chats.list` | `folder="root", count=30, cursor=nil` | `live` | Main or archive chat list with unread/mention/reaction/poll counters and cursors. |
| `telegram.chats.filtered` | `filter="all", folderId=nil, count=30, cursor=nil` | `live` | Filtered chat list (`all`, `archived`, `unread`, `muted`, `unmuted`, `bots`, `users`, `contacts`, `nonContacts`, `groups`, `channels`, `folder`) with cursor pagination. |
| `telegram.chats.folderChats` | `folderId, count=30, cursor=nil` | `live` | Live chats matching a chat folder ID (reacts to both folder edits and chat updates). |
| `telegram.chats.folders` / `watchFolders` / `folderStatus` | — | `live` | Chat folders with categories, exclusion flags, pinned/included/excluded peer IDs. |
| `telegram.chats.unreadSummary` | — | `live` | Global unread message and chat counts (filtered and raw). |
| `telegram.chats.peerUnread` | `peerId` | `live` | Per-chat unread count, marked-unread, mute state, and unseen mentions/reactions/poll votes. |
| `telegram.chats.threads` | `peerId, isMonoforum=false` | `live` | Forum topics or monoforum threads for a peer. |
| `telegram.chats.pinnedIds` | `folder="root"` | `live` | Pinned chat peer IDs in `root` or `archive`. |
| `telegram.chats.communitiesState` | — | `live` | Communities state and IDs. |
| `telegram.chats.members` | `peerId, filter="recent", query=nil, offset=0, count=50, cursor=nil` | `once` | Group/channel members with role (`creator`, `admin`, `member`, `restricted`, `banned`), custom rank, join timestamp, presence, and search/offset pagination. |

### Profile, presence, contacts, stickers, stories, stars, gifts, calls, saved tags & stats

| Domain | Sources | Permission | Delivery |
| --- | --- | --- | --- |
| Profile & presence | `profile.peer`, `profile.self`, `profile.info(peerId)`, `profile.presence(peerId)`, `profile.commonChats(peerId, count=50)` | `profile.read` | `live` |
| Contacts | `contacts.list`, `contacts.withPresence`, `contacts.page(count=50, cursor=nil, withPresence=false)`, `contacts.closeFriends`, `contacts.topIds` | `contacts.read` | `live` |
| Stickers, emoji & GIFs | `stickers.packs`, `stickers.saved`, `stickers.recent`, `stickers.savedGifs`, `stickers.featuredPacks`, `stickers.emojiCategories(kind="emoji")`, `stickers.isSaved`, `stickers.isGifSaved`, `stickers.searchPacks`, `stickers.searchEmojiPacks` | `stickers.read` | `live` |
| Stories | `stories.subscriptions`, `stories.peerActive(peerId)`, `stories.peerPinned(peerId)`, `stories.peerArchive(peerId)`, `stories.peerStats(peerId)` | `stories.read` | `live` |
| Stars (read-only balance) | `stars.balance()` | `stars.read` | `live` |
| Gifts (cosmetic profile read) | `gifts.catalog`, `gifts.peer(peerId, filter="all", sort="date", count=36)`, `gifts.peerCount(peerId)` | `gifts.read` | `live` |
| Calls | `calls.history(scope="all", count=30, cursor=nil)`, `calls.current(peerId)` | `calls.read` | `live` |
| Saved Messages tags | `savedMessages.tags()`, `savedMessages.tagCounts()`, `savedMessages.messages(tag=nil, count=30, cursor=nil)` | `messages.read` | `live` |
| Admin statistics (gated on `canViewStats`) | `stats.canView(peerId)`, `stats.channel(peerId)`, `stats.group(peerId)`, `stats.message(messageId)` | `stats.read` | `live` |

### Examples

```loom
import telegram

state peerId = "peer:2:42"
state day = "2026-11-23"
state dayPage = nil from telegram.messages.forDay(peerId: peerId, date: day, tzOffset: 14400, count: 50)
state pinned = nil from telegram.messages.pinned(peerId: peerId, count: 20)
state photos = nil from telegram.messages.media(peerId: peerId, filter: "photos", count: 50)
state unseen = nil from telegram.messages.unseenCounters(peerId: peerId)
state unreadChats = nil from telegram.chats.filtered(filter: "unread", count: 30)
state admins = nil from telegram.chats.members(peerId: peerId, filter: "admins", count: 50)
state savedTags = [] from telegram.savedMessages.tags()
state savedStarred = nil from telegram.savedMessages.messages(tag: "⭐", count: 30)
state eligibility = nil from telegram.stats.canView(peerId: peerId)
state channelStats = nil from telegram.stats.channel(peerId: peerId)
```

## Source contract, cursors, rate limits, and lifetime

The engine-facing switches and selected record projections are generated by [tools/loom-telegram-gen](../../../tools/loom-telegram-gen) from SwiftSyntax declarations and an explicit binding table. Loom labels document positional arguments and can be omitted. Optional trailing parameters have defaults.

Opaque IDs and cursor tokens are strings; pass them back unchanged:
- Peer / message / media IDs: `peer:<ns>:<id>`, `message:<pns>:<pid>:<mns>:<mid>`, `media:<ns>:<id>` (secret-chat namespaces rejected).
- Message history cursors: `m:<pns>:<pid>:<mns>:<mid>:<timestamp>`.
- Chat list cursors: `c:<pns>:<pid>:<pinIndex|-1>:<mns>:<mid>:<timestamp>`.
- Search cursors: bounded backend LRU tokens `s:<n>` (capacity 32 per backend) referencing `SearchMessagesState` for the same query and scope.
- Calendar dates: `YYYY-MM-DD` (validated Gregorian calendar `1970-01-01`..`2099-12-31`), paired with `tzOffset` in `-43200...50400`.
- Message links: `t.me/<username>/<msgId>`, `t.me/<username>/<topicId>/<msgId>`, `t.me/c/<channelId>/<msgId>`, or `https://t.me/...`.
- Reaction keys: `"stars"`, `"custom:<int64>"`, or non-empty emoji string.
- Bounded counts use `1...200`, offsets `0...100000`, strings at most 1,024 UTF-8 bytes, cursors at most 128 printable ASCII bytes, and array inputs at most 200 values.

A host creates one `TelegramReadLibrary.make(backend:grants:limits:)` session per document. The app-side entry point is `AccountContext.telegramReadLibraries(grants:)`. Normal startup and screens that do not `import telegram` perform zero Telegram read-library registrations. The app adapter waits for Hidden Chats visibility to load.

With the private space locked, reads exclude hidden peer and message IDs from arguments, results, and typed pagination cursors. Cross-chat search pages retain their opaque continuation token and omit the unfiltered total. Chat-scoped search also omits the total when it includes history migrated from a hidden chat. Cross-chat aggregates that cannot be filtered, such as the account unread summary and Saved Messages tag totals, return `nil`. Saved Messages tag labels and visible Saved Messages rows remain available. The library redacts the common-chat count from profile results.

While the private space is unlocked, the app pauses account reads and publishes `{status: "suspended", reason: "Hidden Chats is unlocked"}`. The gallery displays that reason. Active sources discard buffered updates and refresh when visibility changes. A pending one-shot can deliver its result after the private space closes.

Loom's access level rejects `.untrusted` documents. `.app` gets every advertised source; `.user` gets only explicitly granted categories (default empty).

Per-document rate limiting protects both subscription starts and live update frequency (`TelegramReadLimits`):
- **Start budget**: 12 concurrent active subscriptions, 24-start burst, replenished at 6 starts/second.
- **Live update coalescing**: 16-update burst per live subscription, replenished at 30 updates/second. When a live view emits faster than the rate limit (e.g., initial sync storm), intermediate snapshots coalesce on a trailing-edge timer so the latest state is never dropped, and disposal cancels any pending timer immediately.
- **Off-main delivery**: Backend signals project off the main thread and invoke `LoomRuntime`'s emitter directly, enabling `LoomRuntime.publishOffMain` keyed list diffing for large `LazyVStack` views while keeping synchronous main-thread test delivery intact.

| Source state | Transition |
| --- | --- |
| Awaiting visibility | The app backend waits for a visibility result before starting an engine read. |
| Private space unlocked | The adapter cancels the current engine read and publishes the suspension reason. |
| Visibility changes | The adapter discards queued updates from the old read and restarts with the current visibility. |
| Active | A valid, authorized call holds one budget slot and owns one backend cancellation. |
| Coalescing (live) | Updates beyond `updateBurst` / `updatesPerSecond` overwrite the pending slot and flush on the trailing edge. |
| Completed or superseded | Pending coalesced timers are cancelled, the budget slot is released once, and late emissions are suppressed. |
| Screen released | The runtime disposes every outstanding source. |

## Pagination

Every list source that can page takes the same two arguments and returns the same page record:

- Arguments: `count` (page size, default 30 unless the table says otherwise, `1...200`) and `cursor` (an opaque string, `nil` for the first page). Pass a page's `nextCursor` back unchanged as `cursor` to get the page after it. A cursor is valid only for the source and arguments that produced it.
- Result: `items` (the rows), `nextCursor` (a string exactly when another page exists, otherwise `nil`), `hasEarlier` (true when `nextCursor` is set; history pages go from newest to oldest, so the next page holds earlier rows) and `hasLater` (true when rows exist before this page). Sources keep their extra fields: search pages also have `messages` and `totalCount`, member pages `hasMore` and `nextOffset`, chat pages `isLoading`.
- The library fills `items`, `nextCursor`, `hasEarlier` and `hasLater` for every source with a `cursor` argument, so an add-on can test `page.nextCursor != nil` everywhere.

| Sources | Cursor kind |
| --- | --- |
| `chats.list`, `chats.filtered`, `chats.folderChats` | chat cursor `c:…` |
| `messages.unread`, `messages.history`, `messages.inRange`, `messages.forDay`, `messages.pinned`, `messages.thread`, `messages.media`, `messages.unseenMentions`, `messages.unseenReactions`, `messages.unseenReplies`, `messages.linkPreviews`, `messages.window`, `savedMessages.messages`, `calls.history` | message cursor `m:…` |
| `search.messages`, `search.hashtag`, `search.ranked`, `search.gifs`, `messages.reactors`, `stars.transactions` | search or server token |
| `chats.members`, `contacts.page` | offset token `o:<n>` |

Sources that return one bounded list without a cursor (`contacts.list`, `chats.peers`, `chats.threads`, `gifts.peer`, `stories.peerPinned`, `stories.peerArchive`, `profile.commonChats`, sticker lists) return at most 200 rows. `messages.around` and `messages.window` move in both directions with `earlierCursor` and `laterCursor`.

### Loading more in an add-on

Keep the cursor and the rows in their own slots. The source restarts when `cursor` changes, `on change` appends the new page, and `.loadMore` on the scroll view asks for the next page when the user nears the end:

```loom
import telegram

state cursor = nil
state page = nil from telegram.messages.unread(count: 30, cursor: cursor)
state rows = []

func merged(old, items) = old + filter(items, item => !contains(map(old, row => row.id), item.id))

on change(name) {
    if name == "page" && page != nil && page.items != nil {
        rows = cursor == nil ? page.items : merged(rows, page.items)
    }
}

on loadMore(id) {
    if page != nil && page.nextCursor != nil { cursor = page.nextCursor }
}

ScrollView {
    List { for m in rows key m.id { Text(m.text).padding(8).fillWidth() } }
}.loadMore(id: "unread", hasMore: page != nil && page.nextCursor != nil, token: count(rows)).grow()
```

- Only the newest page's source runs. Setting `cursor = nil` reloads from the first page and replaces `rows`, which also picks up rows that arrived at the top.
- `merged` skips rows that are already loaded, so a live update of the current page does not duplicate rows.
- A page that is not a page (`nil`, or a status record such as `{status: "suspended"}`) has no `items`; keep the rows you have.
- Tests drive it with `handle("loadMore", args: ["unread"])`. `LoomTelegramShowcaseTests.testUnreadPagingPatternLoadsEveryPageOnceThroughLoadMore` pages through 45 mock messages this way.

### Unread messages

`telegram.messages.unread(count=30, cursor=nil, folder=nil, folderId=nil, includeMuted=true)` (`messages.read`, `live`) returns incoming messages after each chat's read marker, newest first, across every visible chat with an unread counter: both the main list and the archive when `folder` is `nil`, one of them with `folder: "root"` or `"archive"`, or one chat folder with `folderId`. Hidden chats and secret chats are never included. `includeMuted: false` leaves out muted chats. Forum topics use each topic's own read marker. The page updates when a message arrives or a chat is read; when a chat's newest unread messages are not stored yet, the app loads that history for the first page and updates it. Every row has `isIncoming: true` and `isRead: false`.

`isRead` on message records follows the app: an incoming message is read when the chat's read marker has passed it, an outgoing one when the other side has read it. Chat history sources (`chats.lastMessages`, `messages.history`, `messages.inRange`, `messages.forDay`, `messages.around`, `messages.window`, `messages.pinned`, `messages.media`, `savedMessages.messages`) report it this way. Topic and thread pages (`messages.thread`), single messages and search results (`messages.get`, `messages.watch`, search pages, events) report `isRead: false` for incoming messages, so use `messages.unread` or a chat history source to decide what is unread.

## Record fields

A missing optional field has value `nil`. Timestamps use Unix seconds. Collection projections are bounded to 200 entries.

| Record | Fields |
| --- | --- |
| Peer | `id`, `kind` (`user`, `bot`, `group`, `channel`, `community`), `title`, `username`, `avatars` |
| Peer info | `peer`, `bio`, `memberCount`, `adminCount`, `isVerified`, `isPremium`, `isScam`, `isFake`, `isSupport`, `isBot`, `isForum`, `isCreator`, `isAdmin`, `isContact`, `canViewStats`, `canViewMembers`, `isMuted`, `autoTranslateEnabled`, `translationHidden`, `commonGroupCount`, `pinnedMessageId`, `linkedDiscussionPeerId`, `personalChannelId`, `starGiftsCount`, `birthday`, `presence`, `storyStats` |
| Presence | `status` (`online`, `lastSeen`, `recently`, `lastWeek`, `lastMonth`, `offline`, `unknown`), `isOnline`, `lastSeenAt`, `isHidden` |
| Message | `id`, `peerId`, `author`, `text`, `timestamp`, `isIncoming`, `isRead`, `isEdited`, `editedAt`, `isPinned`, `replyToMessageId`, `threadId`, `replyCount`, `groupingKey`, `views`, `forwards`, `reactions` (`[{reaction, count, isSelected}]`), `hasTranslation`, `hasSummary`, `media` |
| Chat list page | `items`, `hasEarlier`, `hasLater`, `isLoading`, `nextCursor` |
| Chat or forum row | `id`, `peerId`, `peer`, `title`, `lastMessageTimestamp`, `unreadCount`, `isUnread`, `isMuted`, `isPinned`, `isForum`, `unreadMentionCount`, `unreadReactionCount`, `unreadPollVoteCount`, `cursor` |
| Chat folder | `id`, `title`, `emoticon`, `categories`, `excludeMuted`, `excludeRead`, `excludeArchived`, `isShared`, `pinnedPeerIds`, `includePeerIds`, `excludePeerIds` |
| Member | `peer`, `role` (`creator`, `admin`, `member`, `restricted`, `banned`), `rank`, `joinedAt`, `presence` |
| Page | `items`, `hasEarlier`, `hasLater`, `nextCursor` |
| Search page | `messages`, `totalCount`, `isComplete`, `nextCursor` |
| Unseen counters | `unreadMentions`, `unreadReactions`, `unreadPollVotes`, `firstMentionId`, `firstReactionId`, `firstPollVoteId` |
| Call item | `id`, `peerId`, `peer`, `timestamp`, `isIncoming`, `isVideo`, `duration`, `discardReason`, `count`, `messageIds` |
| Saved tag | `reaction`, `title`, `count`, `file` |
| Stars balance | `amount` (Int64 string), `nanos`, `isPending`, `isLoading` |
| Profile gift | `gift`, `fromPeer`, `date`, `text`, `isSavedToProfile`, `isPinned`, `number`, `canUpgrade` |
| Translation availability | `manualEnabled`, `autoEnabled`, `summaryEnabled`, `peerAutoTranslate`, `peerTranslationHidden` |
| Message summary | `messageId`, `hasSummary`, `summaryText`, `summaryFromLang`, `hasTranslation`, `translationText`, `translationToLang` |
| Channel / Group / Message stats | Period timestamps, `StatsValue` pairs (`{current, previous}`), top posters/admins/inviters, post interactions, view/forward/reaction counters. |
| Media | `kind` (`photo` or `file`), `id`, `resourceId`, `image`, `mimeType`, `representations` (`[{resourceId, width, height}]`); a file also has `fileKind` (`document`, `voice`, `round`, `video`, `gif`, `sticker` or `audio`), `fileName` (up to 256 characters, or nil) and `duration` (whole seconds, or nil) |
| Sticker pack | `id`, `title`, `name`, `count`. Sticker items have `id` and `file`. |
| Story | `id`, `timestamp`, `expiresAt`, `text`, `isPinned`, `isPublic`, `isExpired`, `media`, `myReaction` |
| Gift | `kind`, `id`, `title`, `media`, `slug`, `number` |
| Theme / Reaction | Unchanged from Round 1. |

## Round 3: Event streams, confirmed writes, power queries, performance & ergonomics

### Event streams (`telegram.events.*`, 9 live streams)

Available both as foreground live `state ... from telegram.events.*` sources and as background plugin extension points in `plugin.json` (`newMessage`, `messageEdit`, `messageDelete`, `reaction`, `readState`, `typing`, `chatListChange`, `call`, `storyPosted`, with optional `filter`).

| Stream | Parameters | Permission | Coalescing & Payload |
| --- | --- | --- | --- |
| `telegram.events.onNewMessage` | `filter="all", peerId=nil, incomingOnly=nil, hasMedia=nil, query=nil, minLength=nil` | `messages.read` | `NewMessageEvent` (`seq`, `timestamp`, `peerId`, `messageId`, `message`, `isIncoming`, `isMention`, `isReply`, `hasMedia`, `coalescedCount`). Filters: `all`, `incoming`, `outgoing`, `mentions`, `replies`, `media`, `text`, `private`, `groups`, `channels`, `bots`. |
| `telegram.events.onEdit` | `peerId=nil` | `messages.read` | `EditEvent` (`seq`, `peerId`, `messageId`, `message`, `previousText`, `editedAt`, `coalescedCount`). |
| `telegram.events.onDelete` | `peerId=nil` | `messages.read` | `DeleteEvent` (`seq`, `peerId`, `messageIds`, `isLocal`, `coalescedCount`); trailing-edge coalescing unions `messageIds`. |
| `telegram.events.onReaction` | `peerId=nil, messageId=nil` | `messages.read` | `ReactionEvent` (`seq`, `peerId`, `messageId`, `reactions`, `added`, `removed`, `actorPeerId`, `coalescedCount`). |
| `telegram.events.onReadState` | `peerId=nil` | `chats.read` | `ReadStateEvent` (`seq`, `peerId`, `maxIncomingReadId`, `maxOutgoingReadId`, `unreadCount`, `isMarkedUnread`, `coalescedCount`). |
| `telegram.events.onTyping` | `peerId=nil` | `chats.read` | `TypingEvent` (`seq`, `peerId`, `activities`, `activeCount`, `coalescedCount`). |
| `telegram.events.onChatListChange` | `folder=nil` | `chats.read` | `ChatListChangeEvent` (`seq`, `folder`, `changeKind`, `peerIds`, `unreadSummary`, `coalescedCount`); trailing-edge coalescing unions `peerIds`. |
| `telegram.events.onCall` | `scope="all"` | `calls.read` | `CallEvent` (`seq`, `peerId`, `callId`, `state`, `isIncoming`, `isVideo`, `isGroup`, `duration`, `participantCount`). Scopes: `all`, `incoming`, `missed`, `group`. |
| `telegram.events.onStoryPosted` | `peerId=nil` | `stories.read` | `StoryPostedEvent` (`seq`, `peerId`, `peer`, `storyId`, `story`, `isCloseFriends`, `isPinned`). |

Event bus invariants (`TelegramEventBus`):
- **Hidden & secret chats filtered before sequencing**: events referencing hidden peers or secret-chat namespaces are dropped before per-subscriber `seq` increments, preventing sequence-gap inference.
- **Private space suspension**: unlocking Hidden Chats discards buffered coalesced events and emits `{status: "suspended", reason: "Hidden Chats is unlocked"}`.
- **Per-plugin limits (`TelegramEventLimits`)**: plugin defaults cap `maxActiveStreams = 6`, `burst = 8`, `eventsPerSecond = 4`, `maxEventsPerMinute = 120`, `coalesceWindow = 0.25 s`, `maxPayloadBytes = 64 KiB`.

### Confirmed writes (`telegram.write.*`, 31 async operations)

Every write is an `async` function invoked with `await telegram.write.<op>(...)`. Every write MUST pass through `TelegramWriteBroker` and an explicit user confirmation sheet rendered by the app (`plugin.writeConfirm.loom` at `trust: .app`) — **a plugin can never auto-confirm or forge a `TelegramWriteConfirmationReceipt`** (its initializer is `fileprivate` and requires a matching structural proposal digest and the broker's unique `TelegramWriteHostAuthority`).

| Write operation | Parameters | Permission | Confirmation preview | Undoable |
| --- | --- | --- | --- | --- |
| `telegram.write.sendText` | `peerId, text, replyToMessageId=nil, threadId=nil, silent=false` | `messages.write` | Exact message text + resolved target chat + reply/silent flags | Yes (deletes sent message) |
| `telegram.write.reply` | `peerId, replyToMessageId, text, threadId=nil, silent=false` | `messages.write` | Exact reply text + target chat + replied-to message ID | Yes (deletes sent reply) |
| `telegram.write.forward` | `fromPeerId, messageIds, toPeerId, hideAuthor=false, silent=false` | `messages.write` | Source chat, message count, destination chat, author flag | Yes (deletes forwarded copies) |
| `telegram.write.react` | `messageId, reaction, remove=false` | `messages.write` | Message ID, reaction key, add/remove action | Yes (restores previous reaction) |
| `telegram.write.markRead` | `peerId, maxMessageId=nil` | `messages.write` | Target chat + max read message watermark | No |
| `telegram.write.saveDraft` | `peerId, text, replyToMessageId=nil, threadId=nil` | `messages.write` | Exact draft text (or clear draft notice) + target chat | Yes (restores prior draft) |
| `telegram.write.pin` | `peerId, messageId, silent=false, bothSides=true` | `messages.write` + admin | Target chat, message ID, notify/both-sides flags (`ERR_ADMIN_REQUIRED` if not admin) | Yes (restores prior pin state) |
| `telegram.write.unpin` | `peerId, messageId` | `messages.write` + admin | Destructive confirmation; target chat + message ID (`ERR_ADMIN_REQUIRED` if not admin) | Yes (re-pins message) |
| `telegram.write.addToFolder` | `folderId, peerId` | `chats.write` | Folder ID + target chat | Yes (removes from folder) |
| `telegram.write.mute` | `peerId, durationSeconds=nil` | `chats.write` | Target chat + mute duration or forever | Yes (restores prior mute timer) |
| `telegram.write.unmute` | `peerId` | `chats.write` | Target chat | Yes (restores prior mute timer) |
| `telegram.write.scheduleMessage` | `peerId, text, scheduleAt, replyToMessageId=nil, threadId=nil, silent=false` | `messages.write` | Exact scheduled text + target chat + formatted scheduled timestamp | Yes (deletes scheduled message) |
| `telegram.write.createPoll` | `peerId, question, options, anonymous=true, multipleAnswers=false, quizCorrectOption=nil, threadId=nil` | `messages.write` | Exact poll question + numbered options + poll mode | Yes (deletes created poll) |
| `telegram.write.undo` | `undoToken` | Original write's permission | Destructive confirmation describing original write to revert | No (single-use, 5-min TTL) |

Write operations are declared in `tools/loom-telegram-gen/writes.py` and generated like reads: the generator checks each engine binding against the pinned TelegramCore, emits `TelegramWriteOperation` with its parameters, permission, admin right, own-message check, preview sentence and undo flag, and emits the app backend that calls TelegramEngine. TelegramEngine methods that change the account, delete chats or history, moderate other people, share access links, join chats or spend money are listed as excluded in the same file with a reason; the tables at the end of this page show every bound and excluded method. The original 14 operations keep their hand-written backends; the 17 generated ones are listed under **Confirmed write operations** below.

Generated writes check more before the sheet opens: `editMessage`, `deleteMessages` and `closePoll` accept only your own outgoing messages and show their current text; chat info and topic writes require the matching admin right (`changeInfo`, `manageTopics`, `pinMessages`); destructive writes (`deleteMessages`, `closePoll`, `unpinAllMessages`) are marked destructive and never offer undo. Undo restores the previous state the backend captured (archive, pin, unread mark, folder membership, title, description, contact name, topic state, edited text).

The Telegram app currently supports undo for messages and polls created by the broker while their returned IDs remain available. The mock engine also exercises undo for drafts, reactions, pin state, folders and mute settings. Forwarding requires a backend that can present and verify the forwarded content. The Telegram app currently declines that request.

Write safety guarantees:
- **Foreground only**: background handlers receive `ERR_CONFIRMATION_UNAVAILABLE`.
- **Fail closed**: missing confirmer or invalid/mismatched receipt rejects without touching the backend.
- **Hidden/secret chats & private space**: rejected with `ERR_HIDDEN_PEER`, `ERR_SECRET_CHAT_FORBIDDEN`, or `ERR_PRIVATE_SPACE_SUSPENDED`.
- **Rate limits and cancel cooldown (`TelegramWriteLimits`)**: a shared per-plugin limit across sessions, with a burst of 3, 0.2 writes/s, one pending confirmation and a 2-second cooldown after cancellation. Approval expires after 45 seconds. Grants and visibility are checked again before execution.
- **Write journal (`TelegramWriteJournal`)**: records every decision (`executed`, `cancelled`, `denied`, `rateLimited`, `failed`, `undone`) and mirrors into `LoomPluginRegistry`'s access journal.

### Power queries (13 new queries + sliding pagination window)

| Source | Parameters | Delivery | Permission | Notes |
| --- | --- | --- | --- | --- |
| `telegram.analytics.messageStats` | `peerId, from=nil, to=nil, maxMessages=2000, topWordsLimit=20` | `once` | `messages.read` | Computed off-main (`TelegramMessageAnalyticsEngine`) with hard caps (5,000 messages, 50 top words): `countsByDay`, `countsByHour`, `countsBySender`, stop-word-filtered `topWords`, `mediaBreakdown`, `computeMs`, `truncated`. |
| `telegram.search.ranked` | `query, peerIds=nil, filter="all", minDate=nil, maxDate=nil, count=30, cursor=nil` | `once` | `messages.read` | Off-main BM25 + exact-phrase + recency + title boost ranking across chats (hard 10,000 scan cap) with highlighted snippets; hidden chats excluded and `totalScanned` redacted. |
| `telegram.messages.context` | `peerId, messageId, before=10, after=10` | `live` | `messages.read` | Exact `n` messages before and after `messageId` (each capped 0…50) plus `earlierCursor`/`laterCursor`. |
| `telegram.messages.threadTree` | `peerId, rootMessageId, maxDepth=4, maxNodes=100` | `live` | `messages.read` | Cycle-safe BFS reply tree (`TelegramThreadTreeBuilder`) with `depth` 1…8 and `maxNodes` 1…200 caps. |
| `telegram.messages.reactors` | `messageId, reaction=nil, count=50, cursor=nil` | `once` | `messages.read` | "Who reacted" paginated peer list (`peer`, `reaction`, `timestamp`, `isMyReaction`, `isPaidStars`). |
| `telegram.messages.readReceipts` | `messageId` | `once` | `messages.read` | Per-peer read receipt timestamps where available (`available`, `totalReadCount`, `reactionCount`, `receipts`). |
| `telegram.messages.linkPreviews` | `peerId, messageId=nil, count=30, cursor=nil` | `live` | `messages.read` | Extracted `Webpage` link previews (`url`, `displayUrl`, `siteName`, `title`, `description`, `type`, `image`, `author`). |
| `telegram.messages.window` | `peerId, anchorId=nil, count=50, cursor=nil, direction="around"` | `live` | `messages.read` | Sliding pagination window (`windowStart`, `windowEnd`, `totalKnown`, `hasEarlier`, `hasLater`, `earlierCursor`, `laterCursor`). |
| `telegram.profile.similarity` | `peerId, count=20` | `once` | `profile.read` | Common chats + similar channels/peers (`commonChatCount` redacted when hidden chats exist). |
| `telegram.profile.usernames` | `peerId` | `live` | `profile.read` | Primary and active/editable/collectible usernames for a peer. |
| `telegram.profile.collectibleUsername` | `username` | `once` | `profile.read` | Public Fragment collectible username purchase metadata (`purchaseDate`, `currency`, `amount`, `cryptoCurrency`, `url`). |
| `telegram.chats.boostsAndPremium` | `peerId` | `live` | `chats.read` | Public boost level, boost counts, next-level threshold, `boostedByMe`, `isPremium`, `premiumAudiencePercent`, `requiresPremiumToMessage`. |
| `telegram.messages.translate` | `messageId, toLang, tone="neutral"` | `once` | `messages.read` | Message translation hook (cached attribute + engine translation fallback; tones: `neutral`, `formal`, `casual`). |
| `telegram.messages.summarize` | `messageId, toLang=nil` | `once` | `messages.read` | Message AI summarization hook (cached `SummarizationMessageAttribute` + engine hook). |

### Performance architecture

- **Shared subscription hub (`TelegramSharedSubscriptionHub`)**: deduplicates identical live `(source, rawArgs, visibilityScope)` subscriptions across plugins and screens (`upstreamStartCount == 1` for N subscribers), replays the latest snapshot to late joiners via lazy delta materialization (avoiding O(N) CoW copies on active streams), and disposes upstream when the last subscriber cancels.
- **Direct incremental keyed list ops (`LoomCall.applyListOps` / `TelegramIncrementalBackend`)**: delivers `.insert`, `.patch`, `.update`, `.remove`, `.move` `[LoomListOp]` deltas directly into `LoomRuntime.applyListOps` for trusted app documents. Plugin sessions use filtered, size-checked snapshots.
- **Sliding pagination windows (`TelegramPaginationWindow`)**: bounds retained rows (e.g., 200 items out of 10,000 messages) and emits exact `.insert`/`.remove` `[LoomListOp]` eviction ops (50× lower retained memory).
- **Per-plugin memory caps (`TelegramPluginMemoryTracker` + `TelegramValueSizer`)**: early-abort bounded byte estimation enforcing both `maxPayloadBytes` (256 KiB per emission) and `maxRetainedBytes` (512 KiB per plugin session), failing with `ERR_MEMORY_CAP_EXCEEDED` and quarantining misbehaving plugins.

### Developer ergonomics

- **Typed catalog & autocomplete metadata (`TelegramAPICatalog` & `demo.telegram.libraries.json`)**: documents 28 typed record schemas, all 220 functions with `summary`, typed `params`, `returnType`, `examples`, `permission`, `requiresConfirmation`, and `errorCodes`, plus `TelegramAPICatalog.exportJSON()`. `LoomCompletion.complete` and `LoomCompletion.signature` support multi-segment dotted prefixes (`telegram.events.`, `telegram.write.`, `telegram.analytics.`) and include per-function `summary`.
- **Mock-engine fixtures (`TelegramMockFixtures` & `TelegramMockEngine`)**: ready-to-use `.standard()`, `.empty()`, `.highVolume(messageCount:)`, `.withHiddenChats(_:isPrivate:)`, and `.scenario(_:)` presets plus `TelegramMockConfirmer` and incremental push helpers for plugin authors.
- **Structured error codes (`TelegramAPIErrorCode`, 17 codes)**: `ERR_PERMISSION_DENIED`, `ERR_INVALID_ARGUMENTS`, `ERR_RATE_LIMITED`, `ERR_BUDGET_EXCEEDED`, `ERR_MEMORY_CAP_EXCEEDED`, `ERR_PRIVATE_SPACE_SUSPENDED`, `ERR_HIDDEN_PEER`, `ERR_SECRET_CHAT_FORBIDDEN`, `ERR_ADMIN_REQUIRED`, `ERR_CONFIRMATION_REQUIRED`, `ERR_CONFIRMATION_CANCELLED`, `ERR_CONFIRMATION_UNAVAILABLE`, `ERR_CONFIRMATION_EXPIRED`, `ERR_UNDO_UNAVAILABLE`, `ERR_NOT_FOUND`, `ERR_FEATURE_UNAVAILABLE`, `ERR_BACKEND_FAILED`.
- **Example Round 3 plugin**: [tools/loom-plugins/smart-assistant](../../../tools/loom-plugins/smart-assistant) combines filtered background event handlers (`newMessage` with `filter: "mentions"`, `reaction`), off-main analytics (`telegram.analytics.messageStats`), live events (`telegram.events.onReaction`), and app-confirmed writes (`sendText`, `saveDraft`, `mute`, `undo`) with `try`/`catch` error-code handling.

## Async/await readiness

`TelegramReadSource` separates continuous live streams (`delivery == .live`, `preferredInvocationKind == .source`) from one-shot, sync, and progressive queries (`supportsAsync == true`, `preferredInvocationKind == .async`), while all 31 `telegram.write.*` operations are declared `kind: .async` in both `TelegramReadLibrary.declaration` and `demo.telegram.libraries.json` (`LoomLibraryManifest` supports `"async"`). `TelegramReadLibrary.fetchOnce(_:values:backend:trust:grants:limits:)` provides callback and Swift `async/await` one-shot execution for hosts.

`telegram.messages.recent(count:)` follows text messages across up to ten recent, visible dialogs, including archived dialogs. It returns newest first, defaults to 40, and uses the `messages.read` grant and Hidden Chats visibility policy. It returns read and unread messages alike; for unread messages use `telegram.messages.unread`.

## Showcase demo gallery (26 pages, every read and event source)

The Debug Loom gallery (the Telegram section in Loom Demo and LoomLab) ships 26 standalone `.loom` pages under `packages/LoomTelegramAPI/Sources/LoomTelegramLab/Gallery/`. The pages cover every bound read and event source. Each page stays within the 12-subscription budget and lists the `telegram.*` functions it calls in its footer. The demos show loading, empty, and error states. Pages with a chat picker use `store` to share the last selected chat within the current account.

| # | Page ID | Demo | Highlights | APIs |
| ---: | --- | --- | --- | ---: |
| 1 | `telegram-data` | [Live Chat & Unread Badge](../../../packages/LoomTelegramAPI/Sources/LoomTelegramLab/Gallery/demo.telegram.loom) | Real-time arrivals/edits/reactions/read checkmarks, live unread badge counter, `messages.around` window pagination, `store` chat persistence | 9 |
| 2 | `telegram-day-calendar` | [Messages on a Day](../../../packages/LoomTelegramAPI/Sources/LoomTelegramLab/Gallery/Pages/telegram.day-calendar.loom) | Calendar day grid picker, UTC offset selector, `messages.forDay` pagination, `findAtTime`, read stats, album, translation, AI summary & style example | 11 |
| 3 | `telegram-date-range-stats` | [Date-Range Stats & Charts](../../../packages/LoomTelegramAPI/Sources/LoomTelegramLab/Gallery/Pages/telegram.date-range-stats.loom) | Messages-per-day native Loom `Path` line chart + `Rect` bar chart, `PieChart` media breakdown, live locations, sync deletion/correlation checks | 9 |
| 4 | `telegram-search` | [Filtered Search](../../../packages/LoomTelegramAPI/Sources/LoomTelegramLab/Gallery/Pages/telegram.search.loom) | `SearchField` with media/links/files/voice filters, scopes, hashtag explorer, local peer search, recent searches, and cursor pagination | 10 |
| 5 | `telegram-inbox` | [Pinned, Mentions & Inbox](../../../packages/LoomTelegramAPI/Sources/LoomTelegramLab/Gallery/Pages/telegram.inbox.loom) | Read-only unseen counters, unread chats, pinned messages, unread mentions, unseen reactions, and paginated lazy lists | 9 |
| 6 | `telegram-folders` | [Folders & Filtered Chats](../../../packages/LoomTelegramAPI/Sources/LoomTelegramLab/Gallery/Pages/telegram.folders.loom) | Live folder tabs, predicate filters (`unread`, `muted`, `bots`, `groups`, `channels`, `archived`), folder updates, and communities | 12 |
| 7 | `telegram-profile-members` | [Peer Profile & Members](../../../packages/LoomTelegramAPI/Sources/LoomTelegramLab/Gallery/Pages/telegram.profile-members.loom) | Live profile card, presence, photos, common chats, role-filtered members directory (`admins`, `bots`, `restricted`, `banned`), and progressive search | 10 |
| 8 | `telegram-media-gallery` | [Shared Media Gallery](../../../packages/LoomTelegramAPI/Sources/LoomTelegramLab/Gallery/Pages/telegram.media-gallery.loom) | Reflowing `LazyGrid` shared media gallery per chat with live category counts, album group inspector, and cursor pagination | 5 |
| 9 | `telegram-forums` | [Forum Topics & Threads](../../../packages/LoomTelegramAPI/Sources/LoomTelegramLab/Gallery/Pages/telegram.forums.loom) | Forum topic list, pinned topics, topic search, paginated thread replies, boost status, send-as peers, and next owner | 9 |
| 10 | `telegram-channels-feed` | [Channels & Feed Discovery](../../../packages/LoomTelegramAPI/Sources/LoomTelegramLab/Gallery/Pages/telegram.channels-feed.loom) | Administered public channels, discussion groups, inactive channels, recommendations, channel ID lookup, feed interests, and post search | 10 |
| 11 | `telegram-stickers-search` | [Sticker, Emoji & GIF Search](../../../packages/LoomTelegramAPI/Sources/LoomTelegramLab/Gallery/Pages/telegram.stickers-search.loom) | Progressive sticker & emoji search, emoji keywords/categories, paginated GIF `LazyGrid`, saved/recent shelves, and greeting sticker | 12 |
| 12 | `telegram-sticker-packs` | [Sticker & Emoji Packs](../../../packages/LoomTelegramAPI/Sources/LoomTelegramLab/Gallery/Pages/telegram.sticker-packs.loom) | Featured, owned, archived, local & remote pack search, installed items, and progressive `cachedPack` / `loadPack` | 10 |
| 13 | `telegram-sticker-tools` | [Peer Packs & Reactions](../../../packages/LoomTelegramAPI/Sources/LoomTelegramLab/Gallery/Pages/telegram.sticker-tools.loom) | Group sticker/emoji packs, inline file resolution, pack-name suggestions & validation, available reactions, and message effects | 9 |
| 14 | `telegram-stories` | [Stories Viewer List](../../../packages/LoomTelegramAPI/Sources/LoomTelegramLab/Gallery/Pages/telegram.stories.loom) | Live story subscriptions strip, unseen rings, active/pinned/archive viewer lists, story detail, exported link, and send-as peers | 10 |
| 15 | `telegram-story-uploads` | [Story Upload Monitor](../../../packages/LoomTelegramAPI/Sources/LoomTelegramLab/Gallery/Pages/telegram.story-uploads.loom) | Live pending story uploads, per-peer progress bars, upload completion events, and synchronous `pendingId` lookup | 5 |
| 16 | `telegram-gifts-stars` | [Gifts & Stars Balance](../../../packages/LoomTelegramAPI/Sources/LoomTelegramLab/Gallery/Pages/telegram.gifts-stars.loom) | Rolling Stars balance counter, peer profile gifts with filter/sort, Star Gift catalog `LazyGrid`, and collectible upgrade attributes | 7 |
| 17 | `telegram-calls` | [Calls History](../../../packages/LoomTelegramAPI/Sources/LoomTelegramLab/Gallery/Pages/telegram.calls.loom) | All / Missed call log with cursor pagination, active group call live banner, display-as peers, and server time | 5 |
| 18 | `telegram-saved-tags` | [Saved Messages Tags](../../../packages/LoomTelegramAPI/Sources/LoomTelegramLab/Gallery/Pages/telegram.saved-tags.loom) | Live Saved Messages reaction tags, `PieChart` tag distribution, filtered notes with cursor pagination, and saved-by-peer counters | 6 |
| 19 | `telegram-admin-stats` | [Admin Statistics](../../../packages/LoomTelegramAPI/Sources/LoomTelegramLab/Gallery/Pages/telegram.admin-stats.loom) | `canViewStats` eligibility gate with Channel / Group / Message KPIs, trend `Path` line chart, notification `PieChart`, and top posters bars | 5 |
| 20 | `telegram-link-resolver` | [Link & Username Resolver](../../../packages/LoomTelegramAPI/Sources/LoomTelegramLab/Gallery/Pages/telegram.link-resolver.loom) | Resolve `t.me` message links, export links, validate usernames, search remote peers, and inspect deep-link metadata | 8 |
| 21 | `telegram-contacts-bots` | [Contacts, Presence & Bots](../../../packages/LoomTelegramAPI/Sources/LoomTelegramLab/Gallery/Pages/telegram.contacts-bots.loom) | Live contacts with online presence, close friends, top peers, bot commands, inline bots, mini apps, and bot username availability | 11 |
| 22 | `telegram-themes-locale` | [Themes & Localization](../../../packages/LoomTelegramAPI/Sources/LoomTelegramLab/Gallery/Pages/telegram.themes-locale.loom) | Chat themes, wallpapers, notification sounds, time zones, countries, and localization pack preview & suggestions | 10 |
| 23 | `telegram-events-live` | [Live Event Streams](../../../packages/LoomTelegramAPI/Sources/LoomTelegramLab/Gallery/Pages/telegram.events-live.loom) | All 9 live event streams (`onNewMessage`, `onEdit`, `onDelete`, `onReaction`, `onReadState`, `onTyping`, `onChatListChange`, `onCall`, `onStoryPosted`) with filters & coalescing badges | 9 |
| 24 | `telegram-power-analytics` | [Power Analytics & Threads](../../../packages/LoomTelegramAPI/Sources/LoomTelegramLab/Gallery/Pages/telegram.power-analytics.loom) | Off-main `messageStats`, BM25 `search.ranked`, `messages.context`, `threadTree`, `messages.window`, and `linkPreviews` | 6 |
| 25 | `telegram-power-insights` | [Power Insights & AI](../../../packages/LoomTelegramAPI/Sources/LoomTelegramLab/Gallery/Pages/telegram.power-insights.loom) | Who reacted (`reactors`), `readReceipts`, `profile.similarity`, `usernames`, `collectibleUsername`, `boostsAndPremium`, `translate`, and `summarize` | 8 |
| 26 | `telegram-unread-paging` | [Unread Messages & Paging](../../../packages/LoomTelegramAPI/Sources/LoomTelegramLab/Gallery/Pages/telegram.unread-paging.loom) | Latest unread messages across chats, paged chat history and contacts with `.loadMore`, and recent text messages | 4 |

## Verification and performance

```sh
tools/loom-telegram-gen/test
nice -n 10 swift test --disable-sandbox --package-path packages/LoomTelegramAPI -j 4 -Xswiftc -num-threads -Xswiftc 4
nice -n 10 swift test --disable-sandbox --package-path packages/LoomPlugins -j 4 -Xswiftc -num-threads -Xswiftc 4
nice -n 10 swift test --disable-sandbox --package-path packages/LoomCompilerXPC -j 4 -Xswiftc -num-threads -Xswiftc 4
demo=packages/LoomTelegramAPI/Sources/LoomTelegramLab/Gallery/demo.telegram
LOOM_SWIFTPM_NATIVE=1 tools/loom/loom test "$demo.loom" --library "$demo.libraries.json"
```

Set `TELEGRAM_ENGINE_SOURCES` to a matching `TelegramCore/Sources` or `TelegramCore/Sources/TelegramEngine` directory when the worktree has no initialized `telegram-ios` submodule. `tools/loom-telegram-gen/run --check` verifies all generated outputs.

Measured on Round 3 (`LoomTelegramAPITests` + `LoomTelegramRound3Tests`, 220 functions, mounted 10,000-message keyed `LazyVStack` `LoomView`, hardware instruction counts via `thread_selfcounts` and memory via `task_vm_info.phys_footprint` / `TelegramValueSizer`):

| Benchmark | Debug (`-Onone`) | Release (`-O`) |
| --- | ---: | ---: |
| Library registration (220 functions, cold) | 1.010 ms | 0.470 ms |
| Library registration (warm mean ×1,000) | 0.082 ms | 0.054 ms |
| 10k-message live view: full-snapshot append 1 | 0.928 ms / 9.51M insns | 0.590 ms / 2.49M insns |
| 10k-message live view: incremental `LoomListOp` `.insert` (steady) | 0.445 ms / 6.24M insns | 0.222 ms / 2.18M insns |
| 10k-message live view: full-snapshot edit 1 | 0.520 ms / 6.47M insns | 0.391 ms / 2.47M insns |
| 10k-message live view: incremental `LoomListOp` `.patch` | **0.181 ms / 1.43M insns** | **0.097 ms / 0.37M insns** |
| 10k-message live view: full-snapshot delete 1 | 0.504 ms / 7.61M insns | 0.170 ms / 1.66M insns |
| 10k-message live view: incremental `LoomListOp` `.remove` | 0.348 ms / 5.20M insns | 0.157 ms / 1.82M insns |
| 10k-message live view: incremental `LoomListOp` `.move` | 0.212 ms / 3.59M insns | 0.127 ms / 1.69M insns |
| Retained list memory (10k messages vs 200-item `TelegramPaginationWindow`) | 8,553.4 KB vs **170.7 KB** (50.1×) | 8,553.4 KB vs **170.7 KB** (50.1×) |
| `phys_footprint` delta across 5 incremental ops on 10k view | +480.0 KB | +480.0 KB |
| Shared hub dedupe (10 plugins on identical live query) | 1 upstream (`dedupeHits = 9`) | 1 upstream (`dedupeHits = 9`) |
| Non-`import telegram` document | 0 registrations | 0 registrations |

Screens that do not `import telegram` never construct `TelegramReadLibrary` and incur zero registration or runtime cost.
