# TelegramEngine gaps

What TelegramCore's `TelegramEngine` can do that the agent's Telegram actions
([TELEGRAM-COVERAGE.md](TELEGRAM-COVERAGE.md)) can't yet, and which of those are worth adding as tools. Everything here
runs through the user's own MTProto session; nothing needs a bot token.

Paths are relative to `submodules/telegram-ios/submodules/TelegramCore/Sources/`: `TE/` is `TelegramEngine/`, `ST/` is
`Statistics/`. Line numbers are from November 2026 and will drift.

How items are ranked:

- Reads that answer questions users actually ask (histories, stats, lists, lookups) come before writes.
- Reads of the user's own data are `allow`. Anything that changes state is `confirm`.
- Payments, spending Stars, the wallet, gift transfers and sales, passwords, passcode, login, sessions and exports of
  secrets stay with the user. They are listed under "Not exposed on purpose".
- Text from other people (names, titles, bios, gift names) is returned as data, and descriptions say so.

## Done

| Tool | Rule | What it adds | Engine |
|---|---|---|---|
| `stars_history` | allow (asks with `chat`) | Takes `chat`: a bot the user owns, or a channel or group they manage. Also adds `currency` (`stars`/`ton`), `from_date`/`until_date` and `offset` paging (with `more`/`next_offset`). Kinds now include payment, withdrawal, ads revenue, affiliate commission, giveaway and more | `engine.payments.peerStarsTransactionsContext(subject: .peer(peerId:ton:), mode:)`, `TE/Payments/Stars.swift` |
| `export_stars_history` | confirm | Saves the same list as CSV in Downloads/Telegram Agent Exports, up to 5000 rows per file, with totals in and out. Formula-like names are defused | same |
| `revenue` | confirm | Now accepts an owned bot, which its description already promised | `StarsRevenueStatsContext` |
| `message_counts` | allow | Counts in one chat, or what one person sent in the chat with them (never across all chats: Telegram's global total includes hidden, blocked and secret chats) with `search_messages` filters (words, type, sender, dates; dates are local days). Needs query, type or from, except a whole channel's or supergroup's total. Splits by type, by day, week or month (up to 31 periods, 0.25 s apart), or by sender in one chat (tallies the latest 3000 matches; hidden people count only as `hidden`). TelegramCore turns failed searches into 0, so any 0 is checked once with an error-reporting `getSearchMessageCount` searching the same chat by sender (the person, the channel itself in a broadcast channel, else the user); when that fails too, the zeros become unknown | `engine.messages.searchMessages(... limit: 1)` `totalCount`; paged with `SearchMessagesState` for senders |
| `member_info` | allow | One member's status, join date and rank; when the user is an admin or the owner (the app's `canViewAdminsAndBanned`), also admin rights and promoter, restrictions, restrictor and end date, and for basic groups who added them. Telegram's empty answer reads as `unknown`, since a failed request looks the same | `engine.peers.fetchChannelParticipant`, `CachedGroupData.participants` |
| `peer_trust_info` | allow | Only what the app shows: registration month and phone country (strangers who wrote first), groups in common (without groups hidden from the agent, as `ChatUserInfoRowItem` counts them), verified, scam, fake, organization verification, rating level, Stars per message, Premium, contact. Name and photo change dates are left out because the Mac app doesn't show them | `CachedUserData.peerStatusSettings`, `starRating`, `verification`, `sendPaidMessageStars` |
| `audience_stats` | allow (stats rights) | Channel and supergroup graphs summarized per series: totals over the range with `by_month` and peak day, latest value and change for growth and languages, shares, busiest UTC hours; groups' top admins and inviters with hidden people redacted. Answers "views this month vs last" | `ChannelStatsContext`, `GroupStatsContext` graph loaders; `CachedChannelData.flags.canViewStats` |
| `public_shares` | allow (stats rights) | Public reposts of a channel post or story (channel posts; for stories also stories reposted by channels or people), with date, views and link. TelegramCore reports a failed request as no reposts, so a 0 is marked unverified | `StoryStatsPublicForwardsContext` |
| `giveaway_status` | allow | A giveaway or results message: prize, winners, end date, countries, new-subscribers rule, the channels to join (blocked and hidden ones counted only), and the user's part (taking part, why not, won, didn't win, refunded). A won Premium gift code's slug is never returned; a missing answer reads as `unknown` | `engine.payments.premiumGiveawayInfo(peerId:messageId:)`, `TelegramMediaGiveaway`, `TelegramMediaGiveawayResults` |
| `gift_code_info` | allow | Months, sender, recipient, creation and use dates, giveaway origin of a code or t.me/giftcode link, without applying it. TelegramCore turns errors into nil, so an empty answer is reported as "doesn't exist, expired or failed" | `engine.payments.checkPremiumGiftCode(slug:)` |
| `collectible_info` | allow | Fragment purchase date, fiat and TON price and link of a collectible username or +888 number. Only +888 numbers are accepted; blocklisted usernames are refused; nil reads as `unknown` | `engine.peers.getCollectibleUsernameInfo(username:)`, `getCollectiblePhoneNumberInfo(phoneNumber:)` |
| `post_author` | allow | A post's signature and author profile (signed-profile channels), a forward's original chat and signature, and in managed channel direct messages the admin who replied as the channel (as the app's "Sent by" item) | `AuthorSignatureMessageAttribute`, `Message.author`, `forwardInfo`; `engine.messages.requestMessageAuthor(id:)` for monoforums only |
| `account_checkup` | allow | 2-step verification on or off, recovery email and login email set or not, an unconfirmed email waiting (`email_awaiting_confirmation`), a pending password reset (`password_reset_pending`), device counts and devices from the last 7 days, privacy settings open to everybody, plain-language points. Only booleans from `account.getPassword`: never the hint, email patterns or SRP data. Parts Telegram didn't answer are listed as unknown | `engine.auth.twoStepAuthData()`, `privacy.activeSessions()`, `privacy.requestAccountPrivacySettings()` |
| `search_messages` paging | allow | `offset` (0 to 1000) and `more`/`next_offset`. The offset counts only results the agent may see, so a blocked or hidden chat leaves no gap and no count. Pages are scanned with `SearchMessagesState` for at most 20 s of a 45 s action budget; the scan state is kept for 3 minutes per query, so a later offset continues instead of rescanning. A later page that fails, the time limit and the 500-message scan limit are reported in `paging_note` | `engine.messages.searchMessages(location:query:state:limit:)` |

## Proposed reads

| # | Tool | Rule | Entry point | Answers | Notes |
|---|---|---|---|---|---|
| 8 | `collectible_info` | allow | `engine.payments.getUniqueStarGift(slug:)` and `getUniqueStarGiftValueInfo(slug:)` (`TelegramEnginePayments.swift:227`, `:259`) | "What is t.me/nft/… worth, who owns it, what's the floor price?" | Read only. Buying and selling are not exposed |
| 11 | `paid_message_income` | allow | `engine.peers.getPaidMessagesRevenue(scopePeerId:peerId:)` (`TelegramEnginePeers.swift:1672`) | "How many Stars has X paid to message me?" | |
| 12 | `activity_calendar` | allow | `engine.messages.sparseMessageCalendar(peerId:threadId:tag:displayMedia:)` (`TelegramEngineMessages.swift:807`) | "On which days did we share photos? What were the busiest days?" | Own queue; paged with `loadMore()` |
| 13 | `gift_catalog` | allow | `engine.payments.cachedStarGifts()` and `keepStarGiftsUpdated()` (`TelegramEnginePayments.swift:164`) | "Which limited gifts are still available, and at what price?" | Read only. Sending a gift spends Stars and stays out |
| 14 | `premium_status` | allow | EngineData `Configuration.PremiumPromo()` (`TE/Data/ConfigurationData.swift:429`) | "When does my Premium renew? What would a year cost?" | |
| 15 | `revenue` trend | allow | `StarsRevenueStatsContext`: `revenueGraph`, `topHoursGraph` (`ST/StarsRevenueStatistics.swift`) | "How is my channel's revenue trending?" | Extend `revenue` rather than add a tool |
| 16 | `story_stats` | allow | `StoryStatsContext(account:peerId:storyId:)` (`ST/StoryStatistics.swift:182`) | "How did my channel's story perform?" | Graph JSON |
| 17 | `gift_market` | allow | `ResaleGiftsContext(account:giftId:...)` (`TE/Payments/StarGifts.swift:4887`) | "What's the cheapest listed gift of this model?" | Buying stays out |
| 19 | `online_count` | allow | `engine.peers.chatOnlineMembers(peerId:)` (`TelegramEnginePeers.swift:259`) | "How many members are online now?" | Could be a field of `chat_info` |
| 20 | `resolve_link` for t.me/m/ | allow | `engine.peers.resolveMessageLink(slug:)` (`TelegramEnginePeers.swift:1893`) | "What does this business chat link open?" | Extends `resolve_link` |
| 21 | `future_owner` | allow | `engine.peers.getFutureCreatorAfterLeave(peerId:)` (`TelegramEnginePeers.swift:676`) | "If I leave my group, who becomes the owner?" | Fits as a note in `leave_chat`'s confirmation |
| 22 | `shared_folder_updates` | allow / confirm | `subscribedChatFolderUpdates(folderId:)`, `joinAvailableChatsInFolder(updates:peerIds:)` (`TelegramEnginePeers.swift:1623`, `:1627`) | "Were new chats added to a folder I joined by link?" | Reading allows; joining asks |
| 23 | `bot_affiliate_program` | allow / confirm | EngineData `Peer.StarRefProgram(id:)`; `engine.peers.updateStarRefProgram(id:program:)` (`TelegramEnginePeers.swift:1929`) | "What commission does my bot's affiliate program pay?" | Fits `my_bots`. Changing it asks |

Smaller extensions to existing tools:

- `boost_status`: add `ChannelBoostStatus.prepaidGiveaways`.
- `profile_gifts`: add `ProfileGiftsContext` sorting by value and filters for unique or hidden gifts ("my most valuable
  collectibles"), and gift collections (`ProfileGiftsCollectionsContext`).
- `poll_voters`: add `PollStatsContext(account:messageId:)` for a poll's votes over time.
- `voice_chat`: add a reminder for a scheduled voice chat with
  `engine.calls.toggleScheduledGroupCallSubscription(peerId:reference:subscribe:)`.
- `privacy_settings`: add `phoneDiscoveryEnabled`.

## Proposed writes

All of these ask first.

| Tool | Entry point | Answers | Notes |
|---|---|---|---|
| `delete_messages_by_date` | `SparseMessageCalendar.removeMessagesInRange(minTimestamp:maxTimestamp:type:completion:)` (`TE/Messages/SparseMessageList.swift:1110`) | "Delete everything we said yesterday" | Destructive. iOS offers it in private chats only. A thin `engine.messages` forwarder would be cleaner |
| `apply_gift_code` | `engine.payments.applyPremiumGiftCode(slug:)` | Activate a Premium gift code the user received | Spends nothing |
| `paid_message_exemption` | `engine.peers.addNoPaidMessagesException(scopePeerId:peerId:refundCharged:)`, `reinstateNoPaidMessagesException` | "Let my mom message me for free" | Always pass `refundCharged: false`; a refund moves Stars |
| `share_links` | `engine.peers.exportContactToken()`, `exportNoPaidMessagesToken(revoke:temporary:)` | A temporary add-me link, or a link to message the user without paying | |
| `hide_my_stories_from` | `engine.privacy.requestUpdatePeerIsBlockedFromStories(peerId:isBlocked:)` | Hide the user's stories from a person | `hide_stories` does the opposite direction |
| `chat_settings` keys | `updateChannelRestrictAdMessages(peerId:restricted:)`, `updateChannelMembersHidden(peerId:value:)` | Turn off ads in a channel; hide a group's member list | New keys on `chat_settings`, not new tools |
| `set_privacy` phone discovery | `engine.privacy.updatePhoneNumberDiscovery(value:)` | "Who can find me by my phone number?" | |
| public photo | `engine.accountData.updateFallbackPhoto(...)`, `removeFallbackPhoto(reference:)` | The photo shown to people hidden from the main one | Needs the app's avatar resizing that `set_photo` uses |

## Not exposed on purpose

- Withdrawing revenue (`requestStarsRevenueWithdrawalUrl`, `withdrawTonRevenueToWallet`) and the ads account URL. These
  move money and need the 2-step password.
- Gift trading: `buyStarGift`, `transferStarGift`, `upgradeStarGift`, resale prices, offers, `withdrawStarGift`,
  `depositStarGift`, on-chain sales, `ResaleGiftsContext.buyStarGift`, and auction bids.
- Spending: `sendStarsPaymentForm`, `sendBotPaymentForm`, `fulfillStarsSubscription`, paid reactions, story Stars, and
  refunds through `addNoPaidMessagesException(refundCharged: true)`.
- `launchPrepaidGiveaway`, which hands out prizes that were already paid for.
- `updateChatOwnership`, which needs the password and can't be undone.
- `privacy.terminateAnotherSession`, the TON wallet, Passport (`engine.secureId`), `engine.auth`, phone number changes,
  2-step verification details: the hint, email addresses and patterns, codes and SRP data (`account_checkup` reports only
  yes/no flags: on, recovery email set, login email set, unconfirmed email waiting, password reset pending) and the AI
  provider keys (`engine.agent.connect`).
