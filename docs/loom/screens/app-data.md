# App data layer: screens with no Swift

Bundled screens read account and app data, change allowed settings and run common actions through app-wide library functions, without a per-screen Swift library. A settings page, an info page or a list made only of these needs a `.loom` file, strings and a flow test, and nothing else.

- **Core:** `packages/LoomTelegramAPI/Sources/LoomTelegramAPI/LoomAppData.swift`. It holds the function names, argument checks, the settings allow-list check and the shared subscription hub. It has no TelegramCore dependency, and its tests run in seconds (`LoomAppDataTests`).
- **Engine backends:** `packages/TelegramCoreBackend/Sources/TelegramEngineBackend/LoomAppData*.swift`, the only package that implements the layer over TelegramCore ([backends](../engine/telegram-api.md#backends)).
  - `LoomAppDataAccountBackend` reads through `TelegramEngine` only. A read the engine lacks becomes a `TelegramEngine` extension in `TelegramEngine+LoomReads.swift`.
  - `LoomAppDataAppBackend` holds the settings allow-list and the app facts.
- **App wiring:** `LoomAppDataInstall` in `Telegram-Mac/packages-integration/hooks/LoomUIContextExtensions.swift`, registered in `telegramLoomLibraries`. Each account has one backend (`AccountContext.loomAppData`), and the app has one.
- **Declarations:** `TelegramLibraries.json`. Every function is `access: "app"`.

## Reads

Every read is a `source`: `state x = <initial> from lib.fn(args)`. It delivers the current value and then every change, and it restarts when its arguments change. When the account is missing or the arguments are malformed it delivers `nil`.

Separate reads arrive one at a time, in no fixed order. Logic that compares several reads (an empty-list fallback, a default tab) must start them at `nil` and wait until all of them are non-nil, or it acts on a half-loaded screen.

| Function | Value |
|---|---|
| `account.me()` | The signed-in user as a peer record (below) |
| `peers.peer(id)` | A peer record for a packed decimal peer id (int or string) |
| `peers.chat(id)` | `{id, mutedUntil, archived, pinned, unread, markedUnread, contact, blocked, members, about, needPhoneException, autoremoveTimeout, canSetAutoremove, canClearHistory, canClearForEveryone}`; `needPhoneException` is true when adding the user as a contact should offer to share the account's phone; `autoremoveTimeout` is the auto-delete timer in seconds (nil when off) and the `can*` flags are what the account may do to the chat |
| `messages.get(peerId, id)` | `{id, peerId, authorId, date, editDate, text, entities, factCheck, outgoing, media, location, replyTo, forwarded, views}`; `entities` are rich-input records, `factCheck` is `{text, entities}` or nil, `location` is `{latitude, longitude}` or nil |
| `peers.chat(id)` | `{id, mutedUntil, archived, pinned, unread, markedUnread, contact, blocked, members, about, needPhoneException}`; `needPhoneException` is true when adding the user as a contact should offer to share the account's phone |
| `peers.secretChat(id)` | `{id, userId, sha1, sha256}` for a secret chat: the other participant (read with `peers.peer`) and the key fingerprints as byte lists (nil until known); nil for any other peer. Declared `sensitive: secrets`, so an imported skin never restyles a screen that reads it |
| `peers.usernames(id)` | `{username, items}`: every username of a user, bot or channel in server order, each `{username, active, editable}` |
| `peers.communities()` | Joined community ids in account order with live `details[id].canManage` and optional `linkedCount`. |
| `peers.communityRequests(id)` | Live link requests with peer names, counts, visibility and permissions. Page with `peers.moreCommunityRequests(id)`, review with `peers.reviewCommunityRequest(id, peerId, approve)` or `peers.reviewAllCommunityRequests(id, approve)` while subscribed. |
| `peers.top(limit)`, `peers.opened(limit)` | Frequently contacted peers and the chats opened most recently, as peer records without hidden chats. |
| `peers.list(ids)` | Peer records for up to 200 ids in the given order; duplicates, unknown peers and peers in hidden chats are left out. Live |
| `peers.inviteLink(id)` | The link that invites people to a group or channel: its primary invite link, else its public t.me link, else "". Live |
| `peers.messageFee(id)` | The Stars a message to this peer costs (`value`, `nanos`), or nil when free or in a hidden chat. Live |
| `peers.joinRequests(id, query)` | The pending join requests of a group or channel, live and paged (`query`, `hasChat`, `broadcast`, `loaded`, `count`, `more`, `requests` as peer name records with `about` and `date`). The full list (empty query) is the one the chat's pending-requests panel and the profile counter use, so reviews show everywhere at once. Pair it with `peers.moreJoinRequests(id, query)`, `peers.reviewJoinRequest(id, peerId, approve)` and `peers.reviewAllJoinRequests(id, approve)`; `app.listDate(date)` writes the date as the chat list does. Nil in a hidden chat |
| `peers.inviteLinks(id, adminId)` | The invite links of a group or channel, live and paged: the account's own (`adminId` "") or another admin's. `{ready, isAdmin, isChannel, peer, admin, totalCount, primary, username, active, revoked, creators, joined, moreActive, moreRevoked}` with link records `{url, title, permanent, revoked, approval, price, expires, date, start, limit, joined, requested}` (non-link entries serialize as nil and `active` is nil until loaded). The list is shared with the profile and the chat settings. Page it with `peers.moreInviteLinks(id, adminId)`; `await peers.createInviteLink(id, spec)`, `peers.editInviteLink(id, link, spec)`, `peers.deleteInviteLink(id, link)` and `peers.deleteRevokedInviteLinks(id, adminId)` change it. Nil in a hidden chat |
| `peers.inviteLinkDetails(id, link)` | One invite link of a group or channel with the people who used it, live and paged (`invite` as the link record of `peers.inviteLinks`, `admin` with `date` and `bot`, `joinedCount`, `joined`, `moreJoined`, `requestedCount`, `requested`, `moreRequested`; people as peer name records with `date` and `viaFolder`). The importer lists are those of the shared invite list that holds the link (else the chat's primary link). Page them with `peers.moreInviteImporters(id, link, requested)`; `await peers.revokeInviteLink(id, link)` revokes it. Nil when the link isn't known or in a hidden chat |
| `peers.affiliatePrograms(id, demo)` | The affiliate programs of mini apps for a user, bot or channel, live and paged: `connected` (joined programs `{bot, commission, months, url, participants}`, left out when `demo`), `suggested` keyed `date`, `profitability`, `revenue` (`{bot, commission, months, revenue}`) and `more` per sort. `bot` is a peer record with `monthlyUsers`; commission is permille, months 2147483647 for lifetime. Page with `peers.moreAffiliatePrograms(id, sort)`, leave with `peers.leaveAffiliateProgram(id, url)`. Nil in a hidden chat |
| `peers.affiliateProgram(id, botId)` | One program as `id` would join it: `{bot, peer, commission, months, revenue}` from the loaded suggestions, else the bot's own program. `await peers.connectAffiliate(id, botId)` joins and resolves to `{url, participants, commission, months}` |
| `peers.affiliateTargets()` | Peer records of the account, its bots and channels that can join a program |
| `peers.starRefProgram(id)` | A bot's own program as `{program}` (`{commission, months, endDate}` or nil), live. `peers.setStarRefProgram(id, commission, months)` starts or updates it, commission nil ends it |
| `peers.starsRevenue(id)` | The Stars revenue of a channel or bot (`available`, `current`, `overall` in whole Stars, `withdrawEnabled`, `nextWithdrawalAt`), or nil until loaded or in a hidden chat. Live. Declared `sensitive: money` |
| `peers.memberCount(id)` | Refreshed live participant count or nil when unknown. |
| `peers.inactiveChannels()` | The joined channels and groups the account hasn't been active in, as peer records with `lastActivityDate`, without hidden chats; nil until loaded, read once |
| `storage.exceptions()` | `{ready, items}`: the chats with their own Keep Media period, without hidden chats, as named peer records with `kind` (user, group, channel or "") and `timeout` (seconds, 2147483647 forever); follows every change |
| `peers.admins(id, limit)` | Live `{ids, roles, loaded, loading, more, canAdd}` with creator, promoter peer and community rights per visible administrator. Raise the limit for another page. |
| `peers.banned(id, query, limit)` | Live `{loading, more, members}` of the removed users (with a query, the restricted and banned users matching it): `peer`, `bannedBy` (peer record or nil), `blocked`, `botAccess` (bots), `invitedAt` (nil for the creator). Raise the limit up to 5000. Hidden members are omitted and hidden moderators have no name or id. A hidden chat returns nil. `await peers.setBanned(id, member, banned)` bans for good or lifts a ban, `await peers.addMember(id, member)` returns a removed user to the group. `ui.pickMember(event, id, title)` picks a member to remove (nil when closed without one). |
| `peers.moderation(id)` | Live group kind, public and forum flags, default ban mask, paid message limits and commission. Supergroups also include membership counts, creator status, slow mode, price, boost threshold and removed count |
| `peers.restricted(id, limit)` | A live page like `peers.banned`. Each member can have a `ban` with `flags`, `until`, `by` (nil for a hidden moderator) and `at`. Raise the limit when `more` is true and `loading` is false |
| `peers.setDefaultRights(id, flags)`, `peers.setBoostsToUnrestrict(id, boosts)`, `peers.setPaidMessagePrice(id, stars)` | Update the default ban mask, boost exemption or message price. Pass nil for boosts or stars to disable |
| `await peers.setSlowMode(id, seconds)`, `await peers.setMemberRights(id, member, flags, until)` | Apply the interval or member ban, upgrading a basic group first. Returns the new chat id after conversion and nil otherwise. Fails with `tooManyChannels` or `failed` |
| `peers.permissions(id)` | `{defaults, isForum, isGroup, isChannel, canBan}` gives the default ban mask, chat type and permission to ban members. An unknown peer returns nil. |
| `peers.forum(id)` | Live group facts `{ready, legacy, migrationId, channel}`. A channel supplies `isForum`, `displayForumAsTabs` and `displayForumAsSidebar`. |
| `peers.starRating(id)` | `{level, stars, currentLevelStars, nextLevelStars, pendingStars, pendingAt}`: a user's Stars rating (level -1 when negative, `nextLevelStars` nil at the top level, `pendingStars` the rating due at the Unix time `pendingAt`); nil until the profile loads or without a rating |
| `messages.get(peerId, id)` | `{id, peerId, authorId, date, editDate, text, outgoing, media, replyTo, forwarded, views}` |
| `chats.list(folder?, limit?)` | Up to `limit` (default 50, at most 200) chats in list order: `{id, peer, pinned, unread, markedUnread, muted, date, text}`. Folder 0 is the main list, 1 is the Archive, other ids come from `chats.folders()`. Hidden chats are left out |
| `messages.history(peerId, limit?, cursor?)` | Live cloud messages, newest first. Each item has the fields of `messages.get`. |
| `chats.page(folder?, limit?, cursor?)` | Live `chats.list` records in the same order, with paging. |
| `chats.unread(peerId)` | Live `{unread, markedUnread, muted, mentions, reactions, pollVotes}`. Counts are integers. |
| `chats.folders()` | `{id, title, emoticon, chats, shared}` |
| `contacts.list()` | Peer records with presence, unsorted |
| `account.limits()` | `{premium, current, free, max}`, each a record of `pinnedChats`, `folders`, `channels`, `captionLength` … |
| `account.limitUsage(kind, group?)` | `{kind, count}`: chats pinned in a chat list group (`pinned`, 0 main, 1 archive), `folders`, `savedGifs`, `favedStickers` or `publicLinks` (nil while checking); `none` gives a nil count at once |
| `account.config(key)` | The raw app-configuration value under `key` (number, string, bool, list or record) |
| `account.stars()`, `account.ton()` | `{available, ready, balance, nanos}`. A cached balance can be available while a refresh is in progress. |
| `chats.mainPeer(peerId)` | A peer record. For channel direct messages this resolves the main channel. Hidden peers return nil. |
| `app.countries()` | Telegram's country list in the interface language: `{id, name, localizedName, hidden, flag, countryCodes: [{code, patterns, prefixes}]}` |
| `network.usage()` | `{ready, since, items: [{id, incoming, outgoing}]}`: this account's Wi-Fi traffic on this device per category (`messages`, `photos`, `videos`, `audio`, `files`), `since` the last reset in Unix seconds (0 if never); re-read every 5 seconds |
| `passcodeSettings.state()` | `{ready, hasPasscode, timeout, biometric, useTouchId, walletAvailable, walletProtection: {enabled, biometricsEnabled} or nil, walletBiometricsAvailable}`: the local passcode, auto-lock seconds (nil when off), Touch ID unlock and wallet protection. `biometric` is false where the computer can't check its user (never on the Mac). Live. Passcode keys stay out of `settings.get` |
| `notifications.sounds(target?)` | `{ready, tone, toneLegacy, defaultCloud, maxSavedCount, cloud}` for the tone a target edits: nil or `{kind: "app"}`, `{kind: "reactions"}`, `{kind: "category", category}` or `{kind: "peer", category, peer}` (category privateChats, groupChats, channels or stories). Delivers a ready placeholder with a nil tone first. Live |
| `notifications.preferences()`, `notifications.reactions()`, `notifications.category(category)`, `notifications.exception(peer, category)` | Notifications and Sounds (app switches, accounts, macOS authorization, the current session's call and secret chat flags, exceptions), reaction notifications, one category with its exceptions and the recent story peers, and one chat's exception settings (read once). The exceptions are shared by the open notification screens. Live except exception |
| `boosts.mine()` | `{ready, slots}`: the account's boost slots (slot, expires, cooldownUntil; a used slot adds peerId, avatar and the raw name), without slots boosting hidden chats. Read once |
| `proxy.ping(server, checks)` | The check of a proxy server record `{kind, host, port, username?, password?, secret?, path?}` (the record `proxy.alert` gets as screen state): nil until checks is above 0, then `{state}` checking, unavailable or available with seconds. A Web proxy reads as unavailable. Raising checks checks again |
| `account.checkUsername(name)` | The check of a candidate public username for the account: nil without one, then `{username}` and, as the server answers, kind (checking, invalidFormat, availability) with format or availability |
| `terms.state()` | `{id, text, entities, age, active}`: the Terms of Service update pending when the screen opened (entities with UTF-16 start, end, kind bold/italic/url/mention, url); active turns false once it is no longer pending |
| `stories.stealthMode()` | `{activeUntil, cooldownUntil, timeDifference}`: server Unix times (nil when unset) and the seconds to add to the local clock |
| `business.hours()`, `business.location()` | The account's Telegram Business hours `{enabled, timezone, intervals}` (open ranges `[[start, end]]` in minutes from Monday 00:00) and location `{enabled, address, lat, lon}` (lat and lon nil without a map point); `enabled` is false when none is set. Live |
| `business.timezones()` | The server's time zones `{id, title, offset}` (seconds from UTC), nil until loaded |
| `business.intro()`, `stickers.greeting()` | The Business start page `{enabled, title, text, sticker}` (sticker a media name, "" for a random greeting sticker) and a random greeting sticker's media name; the screen gets the sticker files. Live |
| `business.setIntro(title, text, sticker)` | Saves the start page and resolves when the server has it, otherwise fails; the sticker is a media name the screen received. Empty values remove it |
| `business.quickReplies()` | Live list of the account's quick replies: `id` (nil until the server knows it), `shortcut`, `preview` (text and marks of the top message) and `total` |
| `business.renameQuickReply(id, name)` | Renames a quick reply; the name is non-empty and at most 64 characters |
| `business.deleteQuickReplies(ids)`, `business.reorderQuickReplies(ids)` | Delete quick replies or set their order, up to 500 ids |
| `business.links()` | Live list of the account's Business chat links `{link, name, text, entities, clicks}`, refreshed when the screen opens; nil until loaded |
| `business.createLink()` | Await: creates an empty link and resolves to its URL; fails with `limit` or `failed` |
| `business.renameLink(url, name)`, `business.deleteLink(url)` | Rename (keeping the message; `""` removes the name) or delete a link |
| `business.recipients(ids)` | Rows for a recipient list: category names (`existingChats`, `newChats`, `contacts`, `nonContacts`) first as `{id, title, avatar, category: true}`, then the visible chats as peer records with `category: false`, `isContact`, `emojiStatus`, `verificationIcon` |
| `business.chatbot()`, `business.setChatbot(config)` | The connected chatbot `{bot, connected: {bot, exclude, categories, peers, excludePeers, rightsMask}}`, read once; save `{bot, exclude, categories, peers, excluded, rights}` or nil to disconnect |
| `business.message(kind)`, `business.setMessage(kind, draft)` | Greeting (`greetings`) or away (`away`) message `{saved, shortcut}`; save `{shortcutId, exclude, ids, schedule/start/end/offline or period}` or nil to turn it off |
| `boosts.channel(peer)`, `boosts.loadMore(peer)` | Live boost statistics of a channel or group `{status, prepaid, boosters, boosterCount, loadingMore, canLoadMore, channelId}`: every booster carries `{id, slug, date, expires, expiresAt, multiplier, giveaway, gift, unclaimed, peer, stars}` (`peer` is a peer record or nil, `stars` is nil unless a Stars giveaway); the page prefers `peer`, then `stars`, then unassigned metadata; `loadMore` fetches the next page of boosters |
| `stats.channel(peer)`, `stats.chartDetail(source, x)` | Live channel statistics start with `{ready: true, loading: true}`. The next records include `overview`, `charts` and `posts`. Charts mark server failures with `failed: true`. Recent posts include local `views` and server `statsViews`, with a null title for stories. `image` names the thumbnail. `chartDetail` loads the zoomed day with the progress toast |
| `stats.post(id)`, `stats.loadMoreForwards(id)` | Post and story statistics start with `{ready: false, forwards: []}`. When ready, they include views, public and total shares, interactions and reactions charts (state `empty` if absent) and public forwards. Open forwards with `navigate.forward(id)`. Call `loadMoreForwards` while `canLoadMore` is true |
| `stars.subscription(id)`, `stars.setSubscriptionCancelled(id, cancelled)`, `stars.fulfilSubscription(id)` | One of the account's Stars subscriptions `{id, peer, title, photo, amount, amountNanos, date, renewDate, status, refulfil, inviteHash}` with its peer record and product photo; cancel or resume its renewal, or restore the membership it pays for. Renew an expired one with `navigate.invite(inviteHash)` |
| `peers.recommendedApps()` | The ids of the Mini App bots Telegram recommends, in order; read each with `peers.peer` and open it with `navigate.botApp(id)` |
| `stats.group(peer)` | Live group statistics start with `{dates: nil}`, then return `{dates, overview, charts, posters, admins, inviters}` with `overview` metrics with current/previous values, `charts` keyed by graph id as Loom chart records (`skeleton`, `chart`, `error`, `empty`, on-demand graphs load when first read), member rankings with `hasTitle` and message, character, deletion, ban and invite counts |
| `peers.searchBots(query)` | nil while searching, then up to five bot peer records with `business` |
| `stickers.packs(kind)` | The installed packs of `kind` (`stickers`, `emoji`, `masks`) in the user's order: `{id, kind, title, shortName, count, stored, thumbnail, official}`. `thumbnail` is a name for `Media(...)` (empty when the pack has none); the screen gets the file automatically, as with avatars |
| `stickers.featured()` | Trending sticker packs: `stickers.packs` records plus `installed` and `unread` |
| `stickers.archived(kind)` | nil until the server answers, then the archived packs with `installed`; loaded once per subscription and again after `stickers.removeArchived` |
| `stickers.groupPack(peerId)`, `stickers.pack(id, hash)`, `stickers.resolve(shortName)`, `stickers.searchEmojiPacks(query)` | Group sticker pack, pack lookup by id or short name, and remote emoji pack search; `stickers.setGroupPack(peerId, id)` saves and `stickers.previewEmojiPack(id, remove)` opens the group emoji preview |
| `settings.get(key)` | The value of an allow-listed setting (below); nil for any other key |
| `app.theme()` | `{dark, monochrome, name, accent, bubbles, plainBackground, fontSize, fontFamily, liquidGlassEnabled}` with the parent palette’s monochrome flag and accent as `#rrggbb` |
| `app.locale()` | `{language, baseLanguage, rtl, region, uses24h, decimalSeparator, groupingSeparator}`; the separators are the Mac's number format, so a document formats amounts without a library sending them |
| `app.info()` | `{name, version, build, channel, liquidGlass, arch}` including the running architecture. Use `info.liquidGlass` for platform support and `theme.liquidGlassEnabled` for the current setting. Works without an account |
| `app.features()` | `{assistantTab, plugins, loomDeveloper, forceTouch, grammarCheck, accountWindows}`: the AI assistant tab replaces Contacts (live), the plugin manager and the Loom Developer window are in this build, a trackpad can report a Force Touch click, text fields can check grammar and another account can open in a window of its own (all three on a Mac). Works without an account |
| `app.shortcuts()` | `{overrides: [{id, key}], custom: [{command, key}], commands: [{id, title, section, scope}]}`: the user's changed actions and command shortcuts, sorted by id, and the commands that can take one (catalog and runtime). Keys are written `opt+cmd+J`. Live; works without an account |
| `transcription.settings()` | `{ready, available, autoDetect, enabledLanguages, picked, liveText, localTranscriptionPremium, localTranscriptionFree, hasDownloads, languages: [{language, bytes, state, progress, modelDownloading, downloadGivenUp, variants}]}`: the on-device speech models of this Mac. Works without an account; the Premium state comes from `account.me()` (`settings.transcription` merges both) |
| `app.update()` | The app updater: `{status, error, downloadedBytes, totalBytes, version, text}`, status `checking`, `failed`, `downloading`, `uptodate`, `unarchiving`, `ready` or `installing`; never delivers in App Store builds |
| `lockdown.state()` | Lockdown Mode on this Mac: `{enabled, rules: [{id, supported, rule, defaultRule}]}` in category order, following every change. Works without an account |
| `videoRecorder.status()`, `duration(active)`, `previewCommands()`, and recorder actions | Scoped local video-message capture session (`LoomVideoRecorderHost`) at app scope |
| `lockdown.privacy(load)` | `{voiceCallsEveryone, groupInvitationsEveryone, nonContactChatsEverybody, nonContactChatsNeedPremium}` of the account (the last: chats are open and can't be limited without Premium); nil while `load` is false (pass `lockdown.state().enabled`) and until loaded; follows `lockdown.setContactsOnly` |

Both paged reads return `{items, nextCursor}`. Start without a cursor. Pass the opaque `nextCursor` back to the same read with the same chat or folder for the next older page. A nil cursor in the reply marks the end. The default limit is 50, capped at 200. A page stays live until its arguments change or the screen closes. When combining live pages, deduplicate by id and refresh older pages if a boundary moves. Hidden chats return nil for history and unread counts and are omitted from pages of chats.

**Peer record:**
- Identity: `id`, `kind` (`user`, `bot`, `group`, `channel`, `community`, `secret`), `title`, `firstName`, `lastName`.
- Names and contact: `username`, `usernames`, `phone`.
- Channels and groups: `monoforumId` (a channel's direct messages chat, nil when off) and `paidMessageStars` (the price per message, nil when free).
- Picture: `avatar` (the image name to pass to `PeerRow(avatar:)`; the screen gets the avatar source automatically) and `photo` (true when the peer has a photo).
- Channels expose `directMessages` and the optional `paidMessageStars` price.
- Flags: `premium`, `verified`, `scam`, `fake`, `deleted`, `isSelf`, `emojiStatus` (an emoji status is set) and `verificationIcon` (a bot verification icon is set). `peerStatus.row(peer, id)` from `import peerStatus from "telegram:peerStatus"` answers what stands beside a name: `badge`, `mark`, `markWidth`, `leftMark` and `trust` for `PeerRow`, and `status` with `statusWidth` for a row that draws every mark as `Media`. `peerStatus.trust(peer)` is the spoken word alone. Don't decide the order of the marks in a screen.
- Pictures by id: any screen, sheet or alert region draws `Image("peer:" + id)` (or `Avatar(image:)`, `PeerRow(avatar:)`) for a peer it never read: the avatar source loads the peer itself, leaves out hidden chats and keeps following it. `"peer:" + id + ":letters:" + points` sets the letters' size. No screen library is needed.
- `presence` (users only): the facts `{status, timestamp, lastActivity, hidden}`, or `nil` when the presence is not known (documents show "last seen recently"). `status` is one of `present` (`timestamp` is the server time of the last activity), `recently` (`lastActivity`), `lastWeek`, `lastMonth` or `none`; `hidden` is set when the person hides the exact time. Read them with `dates.userStatus`, `dates.userPresence` and `dates.userOnline` (the same facts as in the chat header).

`peers.peer`, `peers.chat` and `messages.get` read as nil for a peer in a hidden chat (the signed-in user excepted), and `chats.list` and `contacts.list` leave such peers out.

The values are raw: ids are strings, dates are Unix seconds and counts are ints. The document formats them with `format.*`, `l10n`, `app.formatPhone` and `app.fullDate`.

## Actions

| Function | Does |
|---|---|
| `navigate.peer(id)` | Pushes the profile |
| `await peers.joinInvite(hash)` | Joins the chat of a t.me/+ invite hash in the calling screen's analytics context and resolves to `{status, peer, webView}`: `joined` (with the packed `peer` id, or nil), `webView` (`{bot, url, queryId, peer}` for a bot that has to confirm the join), `requestSent`, `tooMuchJoined`, `tooMuchUsers`, `flood`, `generic` or `empty`. Fails with `invalid` for an empty hash. The invite sheets close with this record and their opener opens the chat or the bot |
| `account.timeDifference()` | The seconds to add to the device clock to get server time, for `dates.userPresence` and `dates.userOnline`. |
| `navigate.botApp(id)` | Opens the main Mini App of a bot. Pair it with `await peers.resolve(username)`, which resolves a public username to a peer id or fails with `notFound`. |
| `navigate.quickSwitcher()` | Opens the Cmd+K chat switcher. |
| `business.setHours(schedule)`, `business.setLocation(address, lat, lon)` | Save the Business hours (nil removes them) and location (an empty address removes it); resolves when the server has it, otherwise fails |
| `peers.sendInviteLink(id, recipients)` | Sends the `peers.inviteLink(id)` link as a plain message to each user in recipients (up to 200); nothing without a link |
| `gifts.sendOffer(peerId, slug, offer)` | Async: offers to buy a collectible gift from its owner; `offer` has currency (XTR or TON), amount, duration and the agreed message fee. Fails with `invalid` or `failed`; TON fails while trading is restricted. Declared `sensitive: money` |
| `ui.pickTimeRange(event, from, to, title, labels)` | The app's opening and closing time picker for minutes of a day; runs `on <event>(from, to)` |
| `ui.confirmTable(event, title, text, button, cancel, rows)` | A confirmation with a table of label and value rows under the text, a row with `currency` XTR or TON showing its icon; runs `on <event>()` on OK |
| `ui.pickLocation(event, lat, lon)`, `await app.geocode(lat, lon)` | The app's map location picker (runs `on <event>(lat, lon)`) and the street address of a point ("" when none) |
| `ui.publish(value)` on a page opened with `ui.push(screen, state, event)` | Runs the opener's `on <event>(value)` at once and keeps the page open, so a page's edits reach the opener even when it is left with Back |
| `navigate.plugins()`, `navigate.loomDeveloper()` | Open the plugin manager and the Loom Developer window; nothing in a build without them (`app.features()`) |
| `navigate.message(peerId, id)` | Opens the chat at the message |
| `navigate.url(url)` | Opens `t.me`/`tg://` links in the app; opens other links in the browser, with the usual confirmation and Lockdown checks |
| `navigate.external(url)` | Opens url as an external link without asking first, the way a link in message text opens |
| `navigate.username(name)` | Opens the chat of a public @username after the Lockdown Mode check for chats; nothing when it doesn't resolve |
| `ui.copy(text, toast?)` | Copies text, then shows the toast when given ([shared side effects](#shared-side-effects)) |
| `ui.share(url)` | Opens the share picker ([shared side effects](#shared-side-effects)) |
| `chats.mute(id, seconds?)` | Mutes for `seconds`; with -1 or no seconds, mutes forever; 0 unmutes |
| `chats.archive(id, on)`, `chats.pin(id, on)` | `on` must be a bool |
| `chats.markRead(id)` | Marks the chat read |
| `network.resetUsage()` | Resets the Wi-Fi and cellular traffic counters; `network.usage()` follows the reset counters while it stays open |
| `passcodeSettings.setTimeout(seconds)`, `passcodeSettings.setTouchId(on)` | Sets the auto-lock timeout (-1 turns it off) and Touch ID unlock. Installing, changing or removing the passcode stays in `settings.passcode`, opened with `ui.open("settings.passcode", ["mode": ..., "enabled": ..., "installsForWallet": ...], "push")` |
| `notifications.setTone(target, id)`, `notifications.playTone(id)`, `await notifications.uploadTone()`, `await notifications.removeTone(id)` | Play and store the target's tone (reporting sound on/off), play a tone once, pick and upload an .m4a (resolves to its id, "" when nothing fit; the size limit shows even after the screen closed), remove an uploaded tone. `settings.notificationsound` takes the target as screen state |
| `notifications.toggle(key)`, `setReactions(from)`, `toggleReactionSender()`, `resetAll()`, `toggleCategory(category)`, `toggleImportant(category)`, `toggleCategoryPreviews(category)`, `muteException(id, seconds)`, `muteExceptionUntil(id, timestamp)`, `setExceptionStories(id, muted)`, `setExceptionSender(id, hide)`, `setExceptionPreviews(id, show)`, `exceptionSound(id)`, `removeExceptions(category, ids)`, `saveException(peer, category, mute, previews, sound)` | Change the notification settings; the peer edits keep the peer in the open exceptions list and do nothing for a hidden chat |
| `await boosts.apply(peer, slots)` | Moves slots shown by `boosts.mine()` that are not cooling down to the chat; resolves to whether the server applied them |
| `await boosts.boost(peer, slot)` | Applies one free boost slot to the chat and resolves to the updated boost status `{level, count, floor, next, boosted, slots}`, or nil on failure |
| `await peers.addBotAdmin(peer, bot, admin, rights, rank)` | Adds a bot to a chat as a member or administrator (upgrading a basic group first when promoting), resolving to `{ok: true, peerId}` or failing with `{ok: false, peerId?, inactive?, rightsError?, memberError?}` |
| `passcodeSettings.measure()` / `checkNew(event, reset)` / `verifyCurrent(event)` / `apply(event, reset)` | Estimates strength of `passcode.new`, compares `passcode.new`/`passcode.again`, checks `passcode.current`, or applies the local passcode/wallet protection change using the native secret fields |
| `dataStorage.state()` / `refreshUsage()` / `setAutoDownload(on)` / `reset()` / `setDownloadFolder(path)` / `setAutoplayGifs(on)` / `setAutoplayVideos(on)` / `await setSensitive(on, confirmed)` | Reads and updates Data & Storage usage totals, auto-download/autoplay settings, download folder, proxy kind and sensitive content state |
| `monetization.stars(peer)` / `revenue(peer, onlyTon)` / `adControls(peer, active)` / `loadMore(peer, scope)` / `openTransaction(peer, id)` / `setAdsRestricted(peer, restricted)` / `await checkWithdrawal()` / `authorizeWithdrawal(...)` | Reads a peer's Stars and TON revenue, charts, transaction pages and ad controls, opens transaction sheets, toggles channel ad restriction, and handles Fragment withdrawal eligibility and password authorization |
| `storageUsageScreen.*` / `storageUsage.*` / `storageMedia.*` | Reads and mutates local cache storage statistics, limits, keep-media periods, and per-chat / per-media cache clearing sessions |
| `await boosts.applyGiftCode(slug)` | Activates the Premium gift code for the account, failing with `premiumActive` or `generic`; `boost.giftlink` takes the checked code as screen state `code` `{slug, fromPeerId, toPeerId, messagePeerId, messageId, date, months, usedDate, isGiveaway}` |
| `translate.begin(w, c, m)`, `translate.remember(lang)`, `translate.tone(id)`, `translate.save(...)`, `translate.request(...)`, `translate.copyTranslation()`, `translate.translateEntireChat()`, `translate.apply(send)`, `translate.openAboutCocoon()`, `translate.editStyle(id)`, `translate.deleteStyle(id, forAll)` | Scoped message translation and AI compose/style editor backed by `TelegramCoreBackend` |
| `locationPicker.venues(loc, query, ready)`, `locationPicker.storyChoices(loc)`, `locationPicker.address(loc)`, `locationPicker.focus(target, span, anim)`, `locationPicker.zoom(factor)`, `locationPicker.confirm(event, venue)`, `locationPicker.storyVenue(event, loc, venue)` | Scoped Foursquare venue search, reverse/forward geocoding and map host bridge for the location picker |
| `share.folders()`, `share.defaults()`, `share.items(...)`, `share.copyLink()`, `share.premiumRequired(...)`, `share.limitReached()`, `share.navigated(kind)`, `share.resetPending()`, `share.sendToAI(...)`, `share.selectRecipient(...)`, `share.submit(...)`, `share.pickScheduleDate(ev)`, `share.showEmoji(field, id)`, `share.tooltip(...)`, `share.updateMentions(...)` | Scoped share/forward picker data, search, forum/community drilldown, slow-mode/paid-star checks and host actions backed by `TelegramCoreBackend` |
| `proxy.add(server)` | Adds the proxy server record, makes it active and turns the proxy on |
| `account.setMessagePrivacy(selection)` | Commits changed fee exceptions from this page and sets the non-contact message rule. Pass nil to keep the rule or a record with mode `everyone`, `contacts` or `paid`, whole-Star `price` and `nanos`. Only the paid mode takes a nonzero price. |
| `account.setUsername(name)` | Sets the account's editable public username (`""` removes it) |
| `await terms.accept(id)` | Accepts the terms `terms.state()` showed with this id |
| `await terms.deleteAccount()` | Deletes the account for declining the shown terms (reason GDPR) and logs out |
| `app.setShortcuts(overrides, custom)` | Stores the shortcuts in the shape `app.shortcuts()` gives and applies them to every window and the main menu; malformed entries are dropped |
| `transcription.refresh()`, `setSelection(autoDetect, languages)`, `setVariant(language, code)`, `setLiveText(on)`, `setLocalTranscription(onDevice, isPremium)`, `download(language)`, `pause(language)`, `deleteModels()` | Speech to Text: re-read the model list, store the languages and variants, Transcribe While Recording and On Device or Cloud, and download, pause or delete the models |
| `lockdown.enable()`, `disable(prompt)`, `setRule(category, rule)` | Lockdown Mode on this Mac: turn it on, turn it off after the app's own confirmation with the texts `{title, text, ok}`, and set a category's rule (`allow`, `ask` or `never`); rare image formats are blocked at once |
| `storage.setExceptionTimeout(id, seconds)`, `removeExceptions(ids)`, `addExceptions(ids)` | Keep Media exceptions: change a listed chat's period, remove chats, or keep media forever in a chat chosen with `ui.pickChats`. Use `single: true` and exclude the ids of all existing exceptions, not just those in the current category. |
| `language.dismissSuggestion(code)` | Marks the interface language suggested at launch as seen |
| `app.checkUpdate()`, `app.downloadUpdate()`, `app.installUpdate()` | Restart the update check, download the update, install it and relaunch |
| `settings.set(key, value)` | Writes an allow-listed setting. The async form, `await settings.set(...)`, resolves to true or fails with the reason |
| `app.formatPhone(number)` | Pure function: international grouping |
| `app.urlDecode(url)`, `app.urlNormalize(url)`, `app.urlAuthority(url)`, `app.urlDetect(url)`, `app.clipboardURL(event)` | Pure URL helpers and one-shot clipboard link lookup |
| `await ui.checkSecret(field)` | Runs the screen host's secret check on the named `.secretField` without passing the secret into Loom |
| `app.fullDate(seconds)` | Pure function: Telegram's localized full date with the system's short time, as legacy screens write deadlines; empty for 0 or a malformed value, and always empty under `loom test`, so assert the text around it (`startsWith`) |
| `app.dateMoment(seconds, formatsTime?)` | Pure function: local date components `{start, title, today, hours, minutes, seconds, time}` (omit `time` when `formatsTime` is false) |

The actions that take a peer id do nothing for a peer in a hidden chat (the signed-in user excepted), as the reads see no such peer.

Opening a sticker or emoji pack, a bot chat or any other Telegram link is `navigate.url("https://t.me/addstickers/<shortName>")`, `…/addemoji/<shortName>` or `…/<username>`: the app's link handling shows the same preview or chat a screen library would. Navigation to another screen stays `ui.push(id)` or `ui.open(id, state, presentation)`. `ui.push` finds any bundled screen by id, so a new page needs no registration. Alerts, confirms, toasts and menus stay `ui.*`.

## Writes

A write is `kind: "async"`: `await` it in a `try`, show the wait in the button that started it, and pick the error text in the document. It answers once, with a value or a short code: `invalid` (malformed arguments, checked before the backend sees them), `hidden` (a peer in a hidden chat), `failed`, `no account` or `unsupported` (a backend without it). Closing the screen cancels it. These are first-party writes at `app` trust, so the screen's own confirmation is the confirmation; add-ons write through `telegram.write.*`, which the app confirms for them.

| Function | Does |
|---|---|
| `contacts.add(peerId, firstName, lastName, phone, note, sharePhone, noteEntities?)` | Adds a known user to the contacts; resolves to nil |
| `contacts.import(request)` | Imports `{firstName, lastName, phone, note, noteEntities}` by phone; resolves to the new contact's peer id or nil when nobody has the number |
| `chats.convertToBroadcastGroup(id)` | Converts a supergroup to a broadcast group |
| `peers.setUsernameActive(id, name, active)` | Shows or hides a username of the account, a bot it owns or a channel it administers; fails with `limit` when too many are active. The document updates its rows first and puts them back in its `catch` (`peer.editbotusername`) |
| `peers.reorderUsernames(id, names)` | Saves the order of every username of the same peers; `names` lists each once |
| `peers.createCommunity(peerId, title, visible)` | Returns the community id. |
| `peers.linkCommunity(communityId, peerId, visible)` | Returns a status of `linked`, `requested` or `rejected` with server text. |
| `peers.setCommunityAdmin(id, member, rights)` | Set `changeInfo`, `manageLinkedPeers`, `banUsers` and `addAdmins` (a nil flag stays as it is now) or pass nil to dismiss. |
| `peers.upgradeGroup(id)` | Returns the new supergroup id. The account limit fails with `tooManyChannels`. |
| `peers.setForum(id, enabled, tabs, sidebar)` | Writes the topic flags. Sidebar requires tabs and tabs require topics. |
| `savedMessages.setTagTitle(reaction, title?)` | Sets or (nil, empty) removes a Saved Messages tag label; `reaction` is `{builtin}`, `{custom}` or `{stars: true}`. Also declared as an action, for a sheet that closes without waiting |
| `stickers.remove(kind, id, archive?)` | Removes an installed pack, or archives it when `archive` is true. Also an action |
| `stickers.reorder(kind, ids)` | Puts the installed packs in the order of `ids`; packs left out keep their order after them. Also an action |
| `stickers.removeArchived(kind, id)` | Deletes an archived pack; `stickers.archived` reloads without it |
| `stickers.markFeaturedSeen(ids)` | Marks these trending packs as seen, so `stickers.featured` stops reporting them as unread. An action |
| `language.apply(code)` | Downloads the interface language pack and switches to it; fails with `failed` when the pack can't be downloaded |
| `messages.setFactCheck(peerId, id, text, entities?)`, `messages.removeFactCheck(peerId, id)` | Saves or removes a channel post's fact check. Also declared as actions |
| `chats.setPinnedTopics(peerId, threadIds)` | Replaces the forum’s pinned topics in order. IDs must be positive and unique. |
| `chats.setDirectMessages(peerId, enabled, stars)` | Enables or disables channel direct messages and sets the price. Zero means free. |
| `chats.setAutoremove(id, seconds)` | Sets the chat's auto-delete timer (0 turns it off); fails `failed` when `peers.chat` says `canSetAutoremove` is false |
| `chats.clearHistory(id, forEveryone?)` | Clears the history after the app's Lockdown check (fails `denied` when refused); for both sides only when `canClearForEveryone` |
| `account.twoStepConfiguration`, `twoStepCheck`, `twoStepHoldPassword`, `twoStepMatchPassword`, `twoStepForgetNew`, `twoStepSetPassword`, `twoStepSetEmail`, `twoStepConfirmEmail`, `twoStepAbort`, `twoStepDisable`, `twoStepRecoveryCode`, `twoStepRecover`, `twoStepReset`, `twoStepDeclineReset` | Actions reply to the named event. Hold and forget are immediate. Passwords stay in native fields and the current navigation flow. |
| `account.checkThemeSlug(slug)`, `account.chooseThemePalette()`, `account.updateTheme(title, slug)` | Check the proposed slug, edit the native palette and save the selected account theme. |
| `account.themePreview()`, `account.applyThemePreview(bubbled)` | Each preview observes its own theme and releases its load when closed. Apply uses the loaded theme only. |
| `account.nightSchedule()`, `account.nightThemes()`, `account.setNightMode(mode)`, `account.setNightHours(from, to)`, `account.setNightTheme(id)`, `account.locateNight()` | Read local scheduling preferences and available themes. Choose disabled, system or sunrise mode, or set both hours. A nil hour leaves that end of an existing schedule unchanged. |
| `account.settingsCatalog(mode)`, `account.openSetting(id, index)`, `account.clearRecentSettings()` | Use `recent` for recent IDs and settings, `all` for settings and FAQ entries or `off` to release both sources. The document matches words with `app.wordTokens`. Opening checks the id at the chosen index and remembers the visit. |
| `account.hiddenSpaceOpen()`, `account.checkHiddenPhrase()`, `account.saveHiddenPhrase(change)`, `account.deleteHiddenSpace()` | Checks the current space, validates both native secret fields, creates a space or changes its phrase and deletes the open space after confirmation. The phrase stays on the device and outside Loom values. |
| `account.sendLoginEmailCode(email)`, `account.verifyLoginEmail(field)` | Send a code to set or change the login email (resolves to `{email, length}`) and verify the code typed in the calling screen's secret field `field`; the code never enters the document. Errors are the server reasons (`invalidCode`, `limitExceeded`, …) |
| `themes.create(name)` | Uploads the current app palette and a preview as a new cloud theme and selects it in Appearance |
| `themes.wallpaperGallery()`, `themes.previewWallpaper(id)`, `themes.applyWallpaper(id)`, `themes.deleteWallpaper(id)`, `themes.importWallpaper(event)`, `themes.cancelWallpaperImport()` | Live wallpaper chooser items, preview, direct apply, cloud deletion and file import scoped to the open wallpaper picker |
| `peers.leaveChannels(ids)` | Leaves the listed chats of the last `peers.inactiveChannels()` list (other ids are ignored) in the calling screen's analytics context; ask with `ui.confirmDestructive` first |
| `lockdown.setContactsOnly(on)` | Limits calls, group invites and chats from non-contacts to contacts, saving what the account had, or restores it; resolves once `lockdown.privacy` shows the result, fails with `nothingToRestore` when nothing was saved |
| `aiStyles.customSlugs()`, `aiStyles.example(slug, index)` | One-shot AI Editor style reads, awaited so they run in the calling screen's analytics context: the account's custom style slugs, and a style's numbered rewrite example `{before, after}` or nil |
| `aiStyles.create(name, prompt, displayAuthor, fileId, savedLimit)`, `aiStyles.edit(id, accessHash, name, prompt, displayAuthor, fileId)`, `aiStyles.delete(id, accessHash, forAll)` | Custom AI Editor style writes in the calling screen's analytics context: create resolves to the new style's id and fails with `savedLimit` at the limit or when Premium is required, otherwise `generic`; delete removes the style for everyone or from the saved styles and outlives the screen |
| `ui.pickStatusEmoji(event, anchor)` | The custom emoji picker (status set, no Premium gate) under an element; a pick replies to `event` with the file id |
| `account.nextResetCode(phone, hash)`, `account.cancelReset(hash, field)` | The next way to send the code that cancels an account reset (resolves to the code record `settings.cancelreset` gets as screen state) and the cancel with the digits typed in the secret field `field` |

**Secret fields.** A write that needs text the user typed in a `.secretField(name)` control takes the field's name, never its text, and the backend reads the field of the calling screen (`LoomAppDataAccountHooks.secretText`). The text stays out of state, logs and tests.

**Adding a write:** a case in `LoomAppDataWrite` with its argument checks, a branch in `LoomAppDataAccountBackend.write`, an `async` declaration with `access: "app"`, and a case in `LoomAppDataTests.testWritesNormaliseArgumentsAndAnswerThroughTheBackend`. `python3 -B tools/loom-telegram-gen/library_inventory.py` lists what screen libraries still call on the engine, most used first.

## Shared side effects

Copy, share, a write behind the progress overlay and the Premium page are app functions. A screen calls them from its document, and its Swift library never implements its own.

| Function | Does |
|---|---|
| `ui.copy(text, toast?)` | Copies `text`; a non-empty `toast` shows over the calling screen's window. Empty text copies nothing |
| `ui.share(url)` | The share picker over the calling screen's window |
| `ui.unsaved(edited)` | Source: while `edited` is true, the window asks "Discard Changes" before it closes or goes back, by its cross, Escape, a click beside it, the back button or `back()` of the navigation, and swipe-back is off. "Discard" runs `on close()` or `on back()` if the screen has it. `ui.done`, `navigate.back` and a Cancel button of the screen leave without asking. A window with a text field that loses something when it closes has one line `state unsaved = false from ui.unsaved(…)`, false while nothing differs from what was opened and once a save has succeeded, true while it is still on its way |
| `ui.recordKeys(on)` | Source: while `on` is true, captures every key press in the screen's window, while no modal covers the screen, before the focused view or a menu sees it, as `{key, press}` (`key` is `opt+cmd+J`, or "" for a key that can't be bound; `press` grows with each press). Restarts when `on` changes and stops with the screen; handle it in `on change(name)` (`settings.shortcuts`) |
| `navigate.buyStars(amount?)` | The Stars purchase sheet over the calling screen's window; a positive `amount` is the number of Stars needed. Declared `sensitive: money`, so a document calling it keeps the skin rules of a money screen |
| `navigate.giftStore(giftId)` | The resale store of a gift from the catalog over the calling screen's window. Declared `sensitive: money` |
| `navigate.giftAuction(giftId, peerId)` | Loads the auction of a gift and opens its bid sheet for `peerId` (the account when nil); async, resolves once the sheet is shown, fails with `notExists`. Declared `sensitive: money` |
| `navigate.addTon(amount)` | The TON add funds sheet for the nanotons the user still needs. Declared `sensitive: money` |
| `navigate.premium(source?, openFeatures?, appearance?)` | The Premium page over the calling screen's window, with that screen's analytics context; `source` is the camelCase `PremiumLogEventsSource` name (`noAds`, `business`, …) that `promo_screen_show` reports, and an unknown name means `settings`; `"dark"` draws it dark whatever the app theme (over stories) |
| `await ui.confirmDestructive(title, text, ok)` | The app alert with a red OK and the Lockdown Mode check for destructive actions; resolves to whether the user confirmed |
| `await ui.pickChats(options)` | Choose chats without sending. `kinds` lists `users` (not bots), `bots`, `groups` or `channels`. `exclude` omits peer ids, `excludeSelf` omits Saved Messages, `canWrite` requires send rights and `single` picks one chat immediately. Business pages also pass `selected`, `categories`, `categoriesTitle`, `chatsTitle`, `status: "contact"`, `limit` and `limitText`. Returns decimal-string peer ids and category names, an empty list when the selection was cleared, or `nil` on dismissal. |
| `ui.showAdMenu()` | Opens the native sponsored-message menu for the ad that opened the calling screen |
| `ui.confirmDissolve(event)`, `ui.confirmSlide(target, duration, event)`, `ui.confirmInteracting(active)` | Drives the native confirmation slider spring, dust particles, and sheet dissolve animation |
| `app.exportTheme(name)` | Offers to save the current app palette as a `.palette` file under that name and reveals it in Finder |
| `app.analyticsScreen(id)` | Reports that the calling screen now shows the analytics screen `id` (an `AnalyticsScreen` raw value), for a modal that moves to another step; the first id is `meta analytics` |

**A write a button starts waits in that button, not behind the overlay** (owner decision, 2026-12-15; [guidelines 2.10](../design/guidelines.md#210-loading-in-buttons)). Put `"loading": true` in the modal's `meta buttonState` or the page's `meta doneState` record, or use `TextButton(…, loading:)` or `ButtonLoading` in the document, guard the handler with a flag, and `await lib.fn(args)` directly in a `try`. Show the same alert or toast yourself (`ui.info`, `ui.toast`) and skip it for `"cancelled"`. Closing the screen cancels the call, and a function answering through `call.complete` waives the 60 s timeout. Rows, switches, menus and chains wait the same way ([guidelines 2.11](../design/guidelines.md#211-loading-in-rows-switches-menus-chains-and-links)); there is no full-window progress for a document to call.

```
on primary() {
    if !saving {
        saving = true
        button = ["loading": true]
        try {
            await session.terminate()
            ui.done()
        } catch err {
            if err != "cancelled" {
                saving = false
                button = ["loading": false]
                ui.info(l10n("UnknownError"))
            }
        }
    }
}
```

**The library function.** It declares the write as `kind: "async"` and answers with `call.reply(value)` or `call.fail(reason)`; for a signal, `call.complete(signal, value:, error:)` (InputDataUI) does both, cancels the signal with the call and waives the 60 s timeout. It shows no progress, alert or toast itself and sends no reply events: errors are short codes (`"freshReset"`, `"boostRequired"`) or records, and the document picks the text.

App wiring: `LoomAppDataInstall` (copy toast, share) and `LoomUIInstall` (`navigate.premium`). Library calls send no analytics events, so moving a copy, share or write to these functions changes no events, as long as the deleted Swift sent none.

## Settings allow-list

A document reads and writes only these keys. Every other key reads as nil and refuses writes. The key names match the AI agent's app settings (`LocalAgentHooksInstall.swift`).

| Key | Kind | Backing |
|---|---|---|
| `power.saving` | bool | Lite mode on |
| `power.low_battery` | int 10…100, step 10 | Lite mode battery threshold |
| `power.liquid_glass` | bool | Liquid glass |
| `power.keys` | subset of `video`, `gif`, `stickers`, `emoji`, `emoji_effects`, `animations`, `blur`, `menu_animations` | The lite mode keys that are on, in that order |
| `emoji.suggest`, `emoji.large`, `emoji.replace` | bool | Emoji suggestions, large emoji, text smileys replaced by emoji |
| `contacts.by_name` | bool | Contacts sorted by name instead of by last seen (`DeviceSettings.contactsSort`) |
| `input.channel_hashtag_used` | bool | Whether a channel hashtag suggestion has already been used |
| `emoji.suggest_custom` | bool | Animated (custom) emoji suggested while typing (`DeviceSettings.suggestSwapEmoji`) |
| `media.group_attachments`, `media.high_quality_stories`, `media.send_large_photos` | bool | |
| `app.calls_tab`, `app.contacts_tab`, `app.menu_bar_icon`, `app.sidebar`, `app.translate_bar`, `app.preview_chats` | bool | Base and additional app settings |
| `app.interface_scale` | `0` (Auto) or `50` through `200` in steps of `5`, as a string | `DeviceSettings.interfaceScale` |
| `app.manual_interface_scale` | `50` through `200` in steps of `5`, as a string | Last percentage before switching to Auto, shared by Settings and Appearance in this profile. Changing it does not resize windows. |
| `app.copy_formatting`, `app.empty_tips`, `app.show_ids`, `app.in_app_sounds` | bool | `DeviceSettings` |
| `input.spell_check`, `input.grammar_check`, `input.auto_correct`, `input.smart_quotes` | bool | Text input spelling and quotes. Grammar is checked only on a Mac (`app.features().grammarCheck`) |
| `input.send_with` | `enter` or `cmd_enter` | |
| `app.folder_tabs` | `default`, `text`, `both` or `icons` | Folder tab appearance |
| `app.force_touch` | `react`, `reply`, `edit`, `forward` or `preview_media` | |
| `app.autostart` | bool | Whether the system starts Telegram at login (Linux: the entry in `~/.config/autostart`; Windows: the value `org.telegram.Autostart` under `HKCU\Software\Microsoft\Windows\CurrentVersion\Run`). It reads the entry itself, so an entry removed by hand or switched off in the system's own list reads as off; false where the platform has no step |
| `app.close_action` | `tray`, `minimize` or `quit` | What the close button of the main window does (`PlatformCloseAction`); `tray` is the default and quits while there is no tray icon |

A value of the wrong type, out of range, off the step or outside the choices is refused, and nothing changes. A write to a `power.*` key refreshes the theme, as the old Power Saving page did.

**Adding a key:** add one line to `LoomAppSettingsCatalog.make` and add the key to `LoomAppDataAppBackendTests.documentedKeys` and to this table. Never add a key that holds secrets, account security, passcode or privacy settings: those keep their own screens and confirmations.

## Trust

- Every function is declared `access: "app"`. A plugin, a user document or a widget (trust `user` or `untrusted`):
  - fails to compile against it;
  - gets no implementation at run time;
  - is filtered out by `LoomLibraries.granted`.
- Bundled screens and Debug overrides run at `app` trust.
- `LoomAppDataTests.testDocumentsBelowAppTrustCannotReachTheLayer` proves all three.

## Cost

Nothing runs until a document reads.
- A read subscribes on first use. Every screen reading the same function with the same arguments shares one engine subscription (`LoomAppDataHub`), and a later reader gets the latest value at once.
- Equal values are not delivered again. Values arrive on the main queue.
- When the last reader closes, the engine subscription is disposed.
- Settings stored in `UserDefaults` observe `UserDefaults.didChangeNotification` only while a screen reads them.

## Recipe: a settings page, info sheet or list with no Swift

A new page that reads app data and runs common actions is one `.loom` file, its strings, a mock and a test. Pick the kit, read the data from this layer, and do the formatting and the logic in the document.

| You need | Kit | Reference |
|---|---|---|
| Sections of switches, links, values, checks and inputs | `SettingsPage(sections: [ … ])` | `loom docs prelude/page-kits` |
| A modal info or confirm sheet: sticker or icon, title, text, card, options, buttons | `InfoSheet(blocks: [ … ])` and `meta presentation = "modal"` | `loom docs prelude/info-sheets` |
| A searchable list of data with an empty state | `ListPage(items:query:)`, or `ListSection(items:)` without search | `loom docs prelude/list-pages` |

1. `loom new screen <area>.<name>` in `packages/<Pkg>/Sources/<Pkg>/Loom/`. It writes the document, a `.test.loom` and a `.mock.json`.
2. Write the page. Read with the sources above (`account.*`, `peers.*`, `chats.*`, `settings.get`, `app.*`) and answer the kit's events with the actions (`settings.set`, `navigate.url`/`peer`/`message`, `ui.copy`, `ui.share`, `ui.push`, `ui.done`):
   ```
   title "MySettings.Title"

   import settings

   state large = false from settings.get("emoji.large")
   state sendWith = "enter" from settings.get("input.send_with")

   on toggle(id) { settings.set(id, !large) }
   on select(id) { settings.set("input.send_with", id) }

   SettingsPage(sections: [
       ["rows": [["kind": "switch", "id": "emoji.large", "title": l10n("MySettings.LargeEmoji"), "on": large]]],
       ["header": l10n("MySettings.SendWith"), "rows": [
           ["kind": "check", "id": "enter", "title": l10n("MySettings.Enter"), "on": sendWith == "enter", "event": "select"],
           ["kind": "check", "id": "cmd_enter", "title": l10n("MySettings.CmdEnter"), "on": sendWith == "cmd_enter", "event": "select"]]]
   ])
   ```
   Format raw values in the document: `format.*`, `app.fullDate`, `app.formatPhone`, `l10n`. Use `ui.forward(id, state, tag)` to replace a modal and send `[tag, result]` back to its original presenter. Use `ui.publish(value)` to send an intermediate result to the presenter without closing the page. A sheet answers its bottom button with `on primary() { … ui.done() }` and its links with `on link(url)`; `passkeys.frozenaccount` is a complete example.
3. Open it. From a document: `ui.push("<id>")` or `ui.open("<id>", state, "modal")`, or from Swift: `LoomScreens.open("<id>", context: context, presentation: .modal)`.
4. Append the strings to `Telegram-Mac/en.lproj/Localizable.strings` (UTF-16; append with Python, never as UTF-8) and run `python3 -B tools/l10n gen`.
5. Fill the mock (`state`, `libraries` stubbing the sources you read, `scenarios`) and the `.test.loom` (tap each row id, expect the call). Look at it live: the first Debug build bundles the new file, and after that the running app re-renders every edit (`tgdev shot`). `loom shot <file> --all <dir>` draws every scenario day and night.

A Swift caller that already holds the model (a gift, an invoice) passes it as `state` and hands any sticker files with `LoomScreens.make(..., stickers: [file])`; the document shows them as `Media("sticker:<fileId>")` (`LoomStickerFiles.name(file)`), so no library is needed to register them. The same names work as inline span media (`["text": "🤡", "emoji": "sticker:<fileId>"]`), drawn from the screen's sticker files. `LoomScreenConfiguration(state:stickers:)` does the same for a registered screen.

Need a setting that isn't on the list? Add it to the catalog (above). Need a read or an action the layer lacks? Add a case to `LoomAppDataRead` or `LoomAppDataAction`, a branch in the backend and a declaration, under the trust rules above. Don't write a per-screen library. The declaration can come first: [add a library function live](#recipe-add-a-library-function-live) and write the Swift last.

## Recipe: add a library function live

A feature that needs a new library function can be built end to end in the running Debug app first. The Swift comes last, with one build.

1. **Declare the function** in `packages/LoomTelegram/Sources/LoomTelegram/Resources/TelegramLibraries.json`, in an existing library or a new one, with `access: "app"`:
   ```json
   {"name": "demo", "summary": "Greetings for the demo screen.", "functions": [
     {"name": "greeting", "kind": "source", "access": "app", "returnType": "string", "summary": "Source: a greeting for the signed-in user."},
     {"name": "wave", "parameters": ["name"], "kind": "action", "access": "app", "summary": "Waves at name."}
   ]}
   ```
   - The Debug app reloads the file from the checkout within a second, and the open screens recompile against the new declarations.
   - A file that doesn't parse is logged (`Loom checkout packages/LoomTelegram/…/TelegramLibraries.json: …`), and the last good declarations stay.
2. **Use it** in the screen and save: `import demo`, then `state greeting = "" from demo.greeting()`. The screen re-renders.
3. **Give it data** in the screen's `<id>.mock.json`, in the same format `loom test` and `loom shot` use:
   ```json
   {"libraries": {"demo.greeting": "Hello, Ann", "demo.wave": {"reply": {"handler": "waved", "args": [1]}}}}
   ```
   A call with no Swift implementation runs on a Debug stub, which reads the calling screen's mock:
   - A source gets the value, then each `publish` entry after its delay. Saving the mock updates open screens.
   - An async call resolves with `value`, or fails with `error`. A pure function returns the value.
   - An action prints `stub: demo.wave("Ann")` to the console and shows it as a toast. A `reply` runs the named handler.
   - With no entry for the function, a source leaves the state at its initial value. A pure or async call returns the empty value of its `returnType` (`""`, `0`, `false`, `[]` or an empty record); without a `returnType` it returns nil. The screen shows a `stub: …: no demo.greeting in <id>.mock.json libraries` toast once, and the console logs it.
4. **Iterate** on the `.loom`, the mock and the declaration, all live. `tools/tgdev/tgdev shot` shows the result, and `tools/tgdev/tgdev stubs` lists the calls the stubs served, with their arguments.
5. **Write the Swift** (a branch in `LoomAppDataAccountBackend`, or a function in the screen's library) and build once. A real implementation always wins over the stub. Land the declaration together with its Swift: in Release, a declared function without Swift does nothing.

Limits:
- Debug only. `LoomLiveRegistry` watches the declarations file and the mock files. `LoomLiveStubs` serves the calls nothing implements (`LoomLibraries.stubs`), and `LoomRuntime` fills them in only for screens at `app` trust. Plugins, widgets and user documents never get stubs. Release reads the bundled declarations and compiles no stub path.
- While the checkout declarations differ from the bundled ones, changed screens compile in-process instead of in `LoomCompileService`, because the service holds the bundled declarations.
- A stub finds its mock through the calling screen. Pure functions, and calls from embedded screens, use the mock of any open screen that has an entry for the function.
- The ⌘⌥L editor's overrides still compile against the bundled declarations, and a new screen still needs one build to be bundled.

## Privacy and websites

`blockedPeers.state()` publishes loading, canLoadMore, ids and peer records. Call `blockedPeers.loadMore()` at the end of the list and await `blockedPeers.block(id)` to add a peer or `blockedPeers.unblock(id)` to remove one. The document asks before it blocks. The document owns pending ids. `webSessions.state()` publishes ready, loading, count and items. Await `webSessions.remove(hash)` or `webSessions.removeAll()` after confirmation. Hidden peers are filtered before delivery.

`navigate.verifyAge()` opens the configured bot's main Mini App. It accepts no caller-supplied bot or launch parameters.

## Languages and media downloads

`language.list()` publishes current and base languages, saved and official packs, the translation catalog, exclusions, interface direction and Premium status. Await `language.apply(code)` to switch. The document tracks the pending code and cancels a superseded download. Use `language.remove(code)`, `language.doNotTranslate(code)`, `language.toggleTranslateChats()` and `language.toggleRightToLeft()` to edit preferences.

`autoDownload.state(category)` follows photo, video or file preferences. Call `autoDownload.toggle(category, field)` for privateChats, groupChats or channels, `autoDownload.setSize(category, bytes)` for a byte limit and `autoDownload.setPreload(on)` for the shared video preference. The document defines the slider steps.

## Active devices

`sessions.list()` and `session.details(id)` follow active sessions and device name changes. Use `sessions.loadMore()` to refresh. Await `sessions.setTtl(days)`, `sessions.terminateOthers()`, `session.setAcceptance(id, setting, accepts)` or `session.terminate(id)`. The last two only affect another session. `device.rename(name)` saves up to 32 UTF-16 units. An empty name restores the system model.

`app.presentModal(screen, state, anchor?)` opens a registered sheet from an element. `app.closeModal(noMorph)` can skip the return animation. Await `app.previewLocation(address)` to show a location or receive false if unavailable.

Archive preferences expose the three account flags by name. Writes merge a single field into the current account settings. The live default timer emits `{seconds}` with zero for off. A document can stage a duration until removal, commit it for new chats or apply it to a selection of existing chats.
Sticker preferences expose `suggest`, `loop` and `dynamicOrder`. Quick reactions carry the selected emoji and media or a custom file id, plus the first enabled reaction. Loom chooses the displayed fallback. The shared picker delivers its result to a notice so that leaving the settings page does not cancel the choice.
## Examples in the app

- `settings.about` uses `app.info()` and `ui.copy`.
- `settings.phone.intro` uses `account.me()` and `app.formatPhone`.
- `passkeys.frozenaccount` uses `account.config` for the deadline and appeal link, `app.fullDate` and `navigate.url`.
- `settings.general` uses `settings.get`/`settings.set` for every row, `app.features()` for the optional rows, waits for every read before it shows (`meta ready` on a slot its `on change` sets), and opens pages with `ui.open`.
- `settings.litemode` uses `settings.get`/`settings.set` on `power.*`, drawn by `SettingsPage` with a custom slider row and a custom section.
- `settings.developer.facts` (Developer > Loom > Account Facts) shows most reads and two setting toggles.
