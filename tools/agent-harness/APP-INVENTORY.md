# App inventory

Every screen and feature of Telegram for macOS, with what local agents can do there today, what is missing, and
which app hooks would be worth adding. The goal is that agents can drive every part of the app, small ones included,
with the UI unchanged.

- Agent actions (agent → app) are listed in [TELEGRAM-COVERAGE.md](TELEGRAM-COVERAGE.md), generated from
  `packages/LocalAgent/Sources/LocalAgent/Resources/telegram-tools.json` (309 actions). Action names below are from
  that file.
- App hooks (app → agent) are designed in [APP-HOOKS.md](APP-HOOKS.md). Event names and statuses here follow it; its
  "done" is `exists` here.
- This file is the to-do list between the two. A row's **Status** is about its missing actions and hooks:
  `exists` = covered, nothing worth adding is known; `next` = worth doing soon; `later` = worth doing, not urgent;
  `doubt: <why>` = check before building.

Rules used for judging:

- Gates must answer in well under a second. Without a fast model path a gate fails open and is nearly useless, so
  slow gates are `doubt` and the cell names the observe + warning-note alternative.
- Money and irreversible actions (payments, Stars, gifts, deleting chats or accounts, leaving, blocking) are never
  automatic; agent actions there keep the user's confirmation. Login, passwords, passcode, Passport, proxies, the TON
  wallet, gift crafting and paid gifts are left out on purpose (TELEGRAM-COVERAGE → Left out on purpose).
- Observe hooks on busy streams (group messages, reactions, typing, story views) need per-chat rate limits.
- Secret chats and service notifications (777000) are never available to agents.

Risk keys: **privacy**, **money**, **irreversible**, **spam/loop**, `-` for low.

## 1. Send paths (who `before_send` / `message_sent` cover)

| Screen/feature | Agent can do now | Missing actions | Hook ideas | Risk | Status |
|---|---|---|---|---|---|
| Composer text send, incl. silent and scheduled (ChatUI `ChatController.beginAgentSend`) | `draft_message`, `send_message` | none | `before_send` transform; `message_sent` observe | spam/loop | exists |
| Edit a sent message (ChatUI) | `edit_message` | none | `before_edit` transform | - | exists |
| Media caption in send preview (PreviewSenderUI) | `send_file` caption | none | `before_caption` transform | - | exists |
| Formatted text, custom emoji, rich text drafts (ChatUI, RichTextEditorUI) | `send_message` (Markdown) | none | `before_send` that keeps entity ranges (bold, links, mentions, custom emoji); today such text skips the hook | - | exists: formatting survives rewrites as numbered tags; rich text drafts still skip |
| Notification quick reply (`Telegram-Mac/utils/UNUserNotifications.swift` → `enqueueMessages`) | nothing | none | `before_send` and `message_sent` run here (no glow: the banner is gone; the reply waits for the agent, at most 9 s) | spam/loop | exists |
| Scheduled send with the date as context (ChatUI `ChatScheduleController`) | `send_message schedule_at`, `manage_scheduled` | none | `before_send` (exists: scheduled sends go through the same gate, with their date) | - | exists |
| Forward / share with comment (ShareUI `ShareModalController`) | `forward_messages` | comment text on forward | `before_send` on the comment | - | doubt: comment send path not checked |
| Business quick reply `/shortcut` (BusinessUI) | `send_quick_reply` | none | `before_send` on stored replies | - | doubt: user wrote these on purpose |
| Poll / checklist composer (PollResultsUI `NewPollController`, `NewTodoController`) | `send_poll`, `send_checklist`, `before_poll_send` (question and options, or a new checklist's title and tasks, rewritten while the question field glows) | none | none (a quiz's explanation and the poll description are left as typed) | - | exists |
| Voice / round video send (ChatUI, MediaRecorderUI) | `send_file as: voice` | none | `before_voice_send` gate | privacy | doubt: recording is lost if blocked |
| Text gate before send (ChatUI) | nothing | none | `before_send_check` gate ("don't send passwords") | privacy | doubt: needs sub-second answer; use `message_sent` + warning note |
| Agent's own sends into user chats (LocalAgent dispatcher) | all write actions | none | none | spam/loop | decided: no. Agent sends go from the dispatcher straight to `enqueueMessages` (TelegramAgentEnvironment.send), never through the composer gate, so hooks can't rewrite or loop on them |
| Share extension (TelegramShare, separate process) | nothing | none | `before_share` transform | privacy | doubt: no LocalAgent in the extension, needs IPC |

## 2. Chat screen (ChatUI)

| Screen/feature | Agent can do now | Missing actions | Hook ideas | Risk | Status |
|---|---|---|---|---|---|
| Message history (ChatUI `ChatController`) | `read_messages`, `get_messages`, `message_context`, `open_chat`, `current_screen`, `screenshot`, `mark_read`, `mark_unread`, `select_messages` (opens the chat with chosen messages selected; the user acts with Telegram's own buttons) | none | `chat_opened` observe | privacy | exists |
| Chat open at a date (CalendarUI `ChatCalendarController`) | `read_messages date`, `open_chat` with `date` (the first message of that local day or time) or `message_id` (listed before but ignored until now) | nothing | none | - | exists |
| Draft in the input field (ChatUI) | `draft_message` (write), `read_draft` (the live input when the chat is open, else the saved draft; editing and reply ids) | drafts of forum topics (`read_draft` reads the chat's main input only) | none | privacy | exists |
| Message context menu (ChatUI `ChatMessageMenuItems`) | `react`, `pin_message`, `forward_messages`, `delete_messages`, `translate`, `message_link`, `report`, `save_media`, `edit_message` | `copy_message`: put a message's text on the clipboard | none | - | doubt: clipboard writes are invisible to the user |
| Reactions (ChatUI `AddReactionManager`, EntertainmentUI `ReactionsWindowController`) | `react`, `reaction_list`, `quick_reaction`, `reaction_received` observe (rate-limited per chat) | none (paid Star reactions excluded) | none | spam/loop | exists |
| Scheduled messages and reminders (ChatUI `ChatScheduleController`) | `scheduled_messages`, `manage_scheduled`, `send_message schedule_at`/`when_online` | none | none (`before_schedule` is under Send paths) | - | exists |
| Polls and checklists in a chat (PollResultsUI `PollResultController`, `MessagePollStatsController`) | `vote_poll`, `close_poll`, `poll_voters`, `poll_option`, `update_checklist` | none | `poll_closed` observe (post the results) | irreversible (close poll) | doubt: TelegramCore applies `updateMessagePoll` to the stored message in place with no event, so a close (by the creator or the deadline) can't be seen without watching every poll; the agent that closes a poll with `close_poll` can post the results itself |
| Send as a channel (ChatUI composer) | `send_as` | none | none | - | exists |
| Pinned messages bar (ChatUI) | `pin_message`, `unpin_all`, `search_messages type: pinned` | none | none | - | exists |
| Replies, threads, channel comments (ChatUI `ChannelCommentsControls`) | `read_comments`, `send_message reply_to`/`quote` | none | `mention_received` (exists: it fires on replies to the user in groups) | spam/loop | exists |
| Forum topics in a chat (ChatUI, ChatListUI `ForumUIMethods`) | `list_topics`, `create_topic`, `edit_topic`, `topic_action` | none | none | irreversible (delete topic) | exists |
| Search in chat (ChatUI `ChatSearchHeader`) | `search_messages chat` (paged with `offset`/`next_offset` up to 1000 results), `show_chat_search` (opens the chat with its search bar filled; seen in the app: "apple" in Saved Messages, 1 of 49) | nothing | none | - | exists |
| Translate bar and per-message translate (ChatUI `ChatTranslationMenu`) | `chat_translation`, `translate`, `summarize_message` | none | none | - | exists |
| Voice and round video playback, transcription (ChatUI `ChatVoiceTranscription`, `VoiceTranscriptionControl`) | `transcribe_voice`, `download_media` | none | `voice_received` (exists) | privacy | exists |
| Dictation and Enhance pill (ChatUI `ChatDictation*`) | nothing | none | `dictation_finished` transform | - | doubt: overlaps Enhance and `before_send` |
| Attach menu and attach bots (ChatUI `ChatAttachBotAction`) | `send_file`, `send_location`, `send_poll`, `send_checklist`, `send_contact`, `start_bot` | none | none | - | exists |
| Stickers, emoji, GIF panel (EntertainmentUI) | `send_sticker`, `saved_stickers`, `save_media`, `sticker_sets`, `search_sticker_sets`, `inline_query @gif`, `send_custom_emoji` (emoji picked from a set by character, after optional text; Premium outside Saved Messages; confirmed as a send) | none | none | - | exists |
| Inline bots in the composer (ChatUI `ChatSwitchInlineController`) | `inline_query`, `send_inline_result` | none | none | - | exists |
| Bot buttons and keyboards (ChatUI `ReplyMarkupNode`) | `press_button`, `bot_commands`, `start_bot` | none | none | money (buy buttons) | exists |
| Bot permission requests (ChatUI `BotPermissionRequest`) | nothing | none | none | privacy | doubt: never auto-grant phone, location or write access |
| Chat header and top bar (ChatUI `ChatHeaderController`) | `chat_info`, `call`, `mute_chat`, `dismiss_chat_bar` | none | none | - | exists |
| Join / leave from the chat (ChatUI `JoinChannelAction`, `LeaveChatActions`) | `join_chat`, `leave_chat` (confirm) | none | `before_join` gate | irreversible | doubt: gate needs sub-second answer; use `chat_joined` observe + note |
| Message effects and dice (ChatUI `DiceRollController`, `EmojiScreenEffect`) | `send_dice`, `send_message effect` | none | none | - | exists |
| Chat theme and wallpaper (ChatUI `ChatThemeSelectorController`, WallpaperUI) | `chat_themes`, `set_chat_theme`, `wallpapers`, `set_chat_wallpaper` | none | none | - | exists |
| Suggested posts in channel DMs (ChatUI `EditPostSuggestionController`, `DeclineSuggestPostModalController`) | `suggested_posts`, `review_suggested_post` | `suggest_post`: as a user, suggest a post to a channel | none | money (offered Stars) | doubt: offers spend Stars |
| Fact checks (ChatUI `FactCheckController`) | `fact_check` | none | none | - | exists |
| Delete a member's messages (ChatUI `DeleteGroupMessagesController`) | `delete_member_messages`, `restrict_member`, `report` | none | none | irreversible | exists |
| Paid messages to people who charge Stars (ChatUI `ChatSendPaymentConfirmation`) | `send_message` | none | none | money | decided: the agent never pays. Its sends carry no paid-Stars attribute, so the server refuses a message to someone who charges Stars. `postingProblem` now says so up front, and nothing is sent |
| Chat widgets, HTML apps in messages (ChatUI `ChatHTMLDocumentRows`) | `widgets_list`, `widget_read`, `widget_click`, `widget_keys`, `widget_script` | none | none | - | exists |
| Wallet transfers in chat (ChatUI `ChatWalletContext`) | nothing | none, excluded on purpose | none | money | doubt: excluded |
| Contact cards (ChatUI `VCardModalController`, `NewContactController`) | `send_contact`, `add_contact` | none | none | privacy | exists |
| Saved Messages, tags (ChatUI `SavedChatControllerRegistry`, ChatListUI `SavedPeersController`, EditTagLabelUI) | `saved_messages_view`, `saved_tags`, `name_saved_tag`, `search_messages tag`, `react` in chat `me` (a reaction there is a tag) | nothing | none | - | exists |
| View-once media (ChatUI `SingleTimeMediaViewer`) | nothing | none | none | privacy | doubt: agents should never open view-once media |
| Protected chats, "Disable sharing" (AboutFeatureUI, `chat_settings protect_content`) | `chat_settings protect_content` | none | none | privacy | doubt: should `screenshot`, `export_chat`, `download_media` refuse protected chats? |
| Text selection, copy (ChatUI `ChatBubbleTextSelection`) | nothing | none | none | - | doubt: no real use |

## 3. Incoming events (hooks)

| Screen/feature | Agent can do now | Missing actions | Hook ideas | Risk | Status |
|---|---|---|---|---|---|
| New messages, one-to-one (LocalAgent `LocalAgentMessageHooks`) | `unread_chats`, `read_messages` | none | `message_received` observe (12 s batch, 20 runs/h) | spam/loop | exists |
| New messages in busy groups | same | none | app-side batching before posting to `/v1/hooks/event` | spam/loop | exists: 2 s batching per chat in the app |
| Replies sent by `message_received` hooks | all write actions | none | loop check + own Ask rule for hook replies | spam/loop | exists: writes from hook runs always ask; messages are batched per chat |
| Muted chats in a hook | same | none | warn, or switch the chat to a history observer | - | doubt: muted chats never notify |
| Mentions and replies to me (ChatListUI mention badges) | `unread_mentions` | none | `mention_received` observe, rate-limit per chat | spam/loop | exists: `mention_received` |
| Messages while Telegram is closed | `unread_chats` | none | replay on launch | spam/loop | doubt: `notificationMessages` only carries new messages, so a replay would have to post the unread backlog at launch; observe hooks that reply would then answer messages that are hours old, all at once. `unread_chats` from a scheduled task covers catching up meanwhile |
| Edited / deleted incoming messages | nothing | none | `message_deleted` observe | privacy | doubt: logging deletes defeats the sender's choice |
| Typing, online status, read receipts | `read_receipts`, `chat_info` last seen | none | none | privacy | doubt: busy, creepy, skip |

## 4. Chat list and navigation (ChatListUI, SidebarUI, FolderSharingUI, CommunityUI, InactiveChannelsUI, WidgetUI, NewsUI)

| Screen/feature | Agent can do now | Missing actions | Hook ideas | Risk | Status |
|---|---|---|---|---|---|
| Chat list (ChatListUI `ChatListController`) | `list_chats`, `unread_chats`, `unread_count`, `pin_chat`, `archive_chat`, `mark_read`, `mark_all_read`, `mute_chat`, `delete_chat`, `clear_history` | none | none | irreversible (delete, clear) | exists |
| Visible folder / tab (ChatListUI, SidebarUI `LeftSidebarController`) | `list_folders`, `open_in_app tg://settings/folders`, `show_folder` (a folder from `list_folders`, All Chats, or `archive` for Archived Chats; closes an open search first; seen in the app) | none | none | - | exists |
| Folder editor and order (SidebarUI `ChatListFilterController`, `ChatListFiltersListController`) | `create_folder`, `edit_folder`, `delete_folder`, `reorder_folders`, `folder_tags` | none | none | - | exists |
| Shared folders (FolderSharingUI) | `folder_links`, `share_folder`, `revoke_folder_link`, `add_shared_folder` (preview free, joining asks) | nothing | none | spam/loop (joins many chats) | exists |
| Archive (ChatListUI, SettingsUI `ArchiveSettingsController`) | `archive_chat`, `archive_settings`, `list_chats folder: archive` | none | none | - | exists |
| Communities (CommunityUI) | `communities` (list, chats, create, link, unlink, collapse, and `requests`/`approve`/`decline` for chats waiting to be added) | `community_admins`: list and edit admins | none | - | doubt: CommunityUI edits admins through `CommunityAdminController` with its own rights model; check whether `set_admin` on a community id does the same before building it |
| Global search (ChatListUI `SearchController`, `SearchTabsController`) | `search_chats`, `search_messages`, `search_public`, `search_posts`, `show_search` (types the query into the chat list's search, a normal search rather than the hashtag one `bindings.globalSearch` runs; seen in the app), `recent_searches`, `clear_recent_searches` (asks) | nothing | none | privacy | exists |
| Contacts (ChatListUI `ContactsController`, `AddContactModalController`) | `list_contacts`, `add_contact`, `delete_contact`, `frequent_contacts` | none | none | privacy | exists |
| Downloads (ChatListUI `DownloadsController`, `DownloadsControl`) | `download_media` (into the VM only), `downloads` (finished downloads, and `in_progress` with state and progress from `FetchManagerImpl.entriesSummary` through an app hook), `download_control` (pause, resume, cancel), `start_download` (like the download button; loads the message from the server when it isn't local), `reveal_download` (Show in Finder). In the app on 2026-11-02, `start_download` and `in_progress` (state and progress) worked on nine Saved Messages videos. Pause, resume and cancel couldn't be exercised there because files of up to 39 MB finished before the next call; they are covered by unit tests only | nothing | `download_finished` (exists) | privacy | exists |
| Chat preview on hover (ChatListUI `ChatPreviewModalController`) | `read_messages` | none | none | - | exists |
| Birthday and suggestion rows (ChatListUI `ChatListBirthdayItem`) | `contact_birthdays`, `suggest_birthday` | none | none | - | exists |
| Inactive channels (InactiveChannelsUI) | `inactive_chats`, `leave_chat` | none | none | irreversible | exists |
| Empty-chat widgets: recent peers, stickers, app icon (WidgetUI) | nothing | none | none | - | doubt: decorative; app icon covered in Settings |
| News tab (NewsUI) | `news_feed`, `search_news`, `news_feedback` (more or fewer posts like one), `news_interests` (list and choose For you topics) | none | none | - | exists |

## 5. Profiles and shared media (PeerInfoUI, PeerMediaUI, GroupsInCommonUI, EditTagLabelUI, AvatarEditorUI, SelectColorUI, PremiumStatusUI)

| Screen/feature | Agent can do now | Missing actions | Hook ideas | Risk | Status |
|---|---|---|---|---|---|
| Person's profile (PeerInfoUI `UserInfoEntries`) | `chat_info`, `common_groups`, `peer_trust_info` (what ChatUI's `ChatUserInfoRowItem` and the profile header show: registration month and phone country for strangers who wrote first, groups in common, verified, scam and fake marks, organization verification, rating level, Stars per message), `contact_note`, `contact_photo`, `suggest_birthday`, `profile_photo`, `block_user`, `call`, `open_profile` | nothing | none | privacy | exists |
| Group profile (PeerInfoUI `GroupInfoEntries`) | `chat_info`, `chat_members`, `add_members`, `edit_chat`, `invite_link`, `chat_settings`, `chat_options`, `convert_to_supergroup` | none | none | - | exists |
| Channel profile (PeerInfoUI `ChannelInfoEntries`, `SimilarChannelsController`) | `chat_info`, `chat_stats`, `boost_status`, `similar_channels` | none | none | - | exists |
| Bot profile (PeerInfoUI `SimilarBotsController`, `EditBotUsernameController`, `Bot_VerifyAccountRowItem`) | `bot_commands`, `similar_bots`, `my_bots`, `usernames` (a bot's, the user's own or an owned channel's: list, show or hide collectible ones, reorder) | none | none | - | exists |
| Topic info (PeerInfoUI `TopicInfoEntries`) | `list_topics`, `edit_topic` | none | none | - | exists |
| Shared media tabs: media, files, links, music, voice, GIFs, polls (PeerInfoUI `PeerMediaController`, PeerMediaUI) | `search_messages type`, `message_counts` (the tab counts, by type, sender or period), `download_media`, `open_profile tab` (also members, groups in common, stories, gifts; the requested tab opens with its list) | none | none | - | exists: fixed 2026-11-02 after an lldb trace. `init` set `self.mode` to the requested tab, so `toggle(with:)` saw no change and never attached the list; it now also applies when nothing is attached yet. When the requested tab's count arrives late, the profile switches to it like a click within 3 s. Checked in the app: Files and Links on two groups, a default open, and a click from Files to Media |
| Groups in common (GroupsInCommonUI) | `common_groups` | none | none | - | exists |
| Member tags in groups (EditTagLabelUI `UserTagInfoModalController`) | `set_admin title`, `member_tag` (set or clear any member's tag, 16 characters, no emoji, confirmed; Telegram's refusal is reported) | none | none | - | exists |
| Profile photo and video avatar editor (AvatarEditorUI) | `set_photo`, `my_profile_photos` | none | none | - | exists |
| Profile and name color (SelectColorUI) | `name_color` | none | none | - | exists |
| Emoji status (PremiumStatusUI, EntertainmentUI `PremiumStatusController`) | `set_emoji_status` | none | none | - | exists |
| Profile music, gifts tab, personal channel (PeerInfoUI `PeerInfoMusicView`, StarsUI `PeerMediaGiftsController`) | `profile_music`, `profile_gifts`, `arrange_profile_gift`, `personal_channel`, `main_profile_tab` | none | none | - | exists |
| AI agent providers on a profile (PeerInfoUI `AgentProviderController`, `AgentService`) | nothing | none | none | privacy (API keys) | doubt: never agent-writable |
| Peer rating (PeerInfoUI `PeerRatingModalController`) | nothing | `peer_rating`: read a profile's rating | none | - | doubt: low value |
| Secret chat key (PeerInfoUI `SecretChatKeyViewController`) | nothing | none, excluded on purpose | none | privacy | doubt: excluded |

## 6. Settings (SettingsUI and screens it opens)

| Screen/feature | Agent can do now | Missing actions | Hook ideas | Risk | Status |
|---|---|---|---|---|---|
| Settings home (SettingsUI `AccountViewController`) | `open_in_app tg://settings/...`, `my_profile` | none | none | - | exists |
| Settings search (SettingsUI `SearchSettingsController`) | `search_settings` (the Settings search: id, title and path, up to 15), `open_setting` (shows that screen) | nothing | none | - | exists |
| Edit profile, username (SettingsUI `EditAccountInfoController`, `UsernameController`) | `update_profile`, `set_username`, `set_photo` | none | `before_bio_change` transform | - | doubt: rare (APP-HOOKS) |
| General settings (SettingsUI `GeneralSettingsViewController`) | `app_settings` / `set_app_settings` (`app.*`, `emoji.*`, `media.*`, `input.send_with`, `input.spell_check`/`grammar_check`/`auto_correct`, `emoji.replace`, `app.in_app_sounds`, `app.copy_formatting`, `app.show_ids`, `app.force_touch`, `app.preview_chats`, `media.send_large_photos`) | nothing; accept secret chats is left out (the screen doesn't show it and secret chats are never available to agents); an open General screen shows a change made by an agent after it is reopened | none | - | exists |
| Notifications and sounds (SettingsUI `NotificationPreferencesController`, `NotificationSoundController`, `NotificationExceptionSettingsController`) | `notification_settings`, `set_notifications`, `mute_chat`, `muted_chats`, `chat_settings`, `notification_sounds`, `notification_exceptions`, `set_reaction_notifications` (asks; `notification_settings` shows `reactions`) | nothing | none | - | exists |
| Privacy (SettingsUI `PrivacyAndSecurityViewController`, `SelectivePrivacySettingsController`, `MessagesPrivacyController`) | `privacy_settings` (now with messages and gifts), `set_privacy` (also `messages`: everybody, contacts and Premium users, or paid with Stars; `gifts`: accepted kinds and the gift button; Premium rules as in Settings), `privacy_exceptions` | none (paid-message exceptions stay in Settings) | none | money (paid messages) | exists |
| Default auto-delete timer (SettingsUI `GlobalAutoremoveMessagesController`) | `auto_delete` (one chat), `default_auto_delete` (read without asking; setting asks, existing chats keep their timers) | applying the timer to existing chats at once (the screen's "apply to existing" picker); left out, it deletes old messages | none | irreversible (old messages vanish) | exists |
| Clear cloud drafts, sensitive content (SettingsUI) | nothing | `clear_cloud_drafts` (confirm) | none | irreversible | doubt: sensitive content needs age check (VerifyAgeUI) |
| Blocked users (SettingsUI `BlockedPeersViewController`) | `list_blocked`, `block_user` (confirm) | none | none | irreversible | exists |
| Devices (SessionsUI `RecentSessionsController`, `RenameDeviceController`) | `active_sessions`, `account_checkup` (2-step verification on or off, recovery and login email set or not, unconfirmed email waiting, password reset pending, device counts, privacy open to everybody; never a secret) | none (terminate excluded) | `new_login_seen` observe from a session-list diff | privacy | doubt: must not read 777000; diff the list instead |
| Connected websites (SessionsUI `WebSessionsController`) | `web_sessions` (read-only: domain, bot, browser, platform, region, dates) | disconnecting a website stays in the app | none | privacy | exists |
| Data and storage (DataUsageUI) | `storage_usage`, `clear_cache`, `set_keep_media`, `auto_download`, `set_auto_download`, `network_usage` | none | none | - | exists |
| Appearance and themes (SettingsUI `AppAppearanceViewController`, `EditThemeController`, `NewThemeController`, `AutoNightSettingsController`, `CustomAccentColorModalController`) | `app_appearance` (with the theme's accent colors and the night schedule), `set_app_appearance` (mode, text size, bubbles, `accent` from the list, `night_from`/`night_to` hours), `open_in_app` with a t.me/addtheme link to install a theme | none (custom accent colors, editing and sharing themes, and the sunrise schedule stay in Settings) | none | - | exists |
| Power saving (SettingsUI `LiteModeController`) | `app_settings power.*` | none | none | - | exists |
| Language (SettingsUI `LanguageController`, `LocalizationPreviewModalController`) | `app_language`, `set_app_language`, `do_not_translate` (reads freely, changes ask) | nothing | none | - | exists |
| Stickers and emoji (StickerSettingsUI `InstalledStickerPacksController`, `ArchivedStickerPacksController`, `FeaturedStickerPacksController`, `CustomEmojiController`) | `sticker_sets`, `add_sticker_set`, `remove_sticker_set`, `reorder_sticker_sets`, `my_sticker_sets`, `app_settings stickers.*`, `featured_sticker_sets` | nothing | none | - | exists |
| Keyboard shortcuts list (SettingsUI `ShortcutListController`) | nothing | none | none | - | doubt: read-only help screen |
| App icon (SettingsUI `DockControl`, `DockIconRowItem`, WidgetUI `WidgetAppIconController`) | `app_icon` (list the Dock icons and switch; Premium icons need Premium, as in Settings) | none | none | - | exists |
| Telegram Business (BusinessUI) | `business_settings`, `set_business_hours`, `set_business_location`, `set_greeting_message`, `set_away_message`, `set_business_intro`, `quick_replies`, `create_quick_reply`, `delete_quick_reply`, `business_links`, `create_business_link`, `edit_business_link`, `delete_business_link`, `disconnect_business_bot`, `chat_business_bot` | none (connecting a chatbot excluded) | none | privacy | exists |
| Premium screen and limits (PremiumUI) | `my_profile` (the Premium status), `premium_limits` (free and Premium values side by side) | nothing | none | money | exists |
| Telegram FAQ, Ask a question (SettingsUI `OpenFaq`, `CachedFaqInstantPage`) | `open_in_app` | `faq_search`: answer from Telegram's FAQ page | none | - | doubt: web search may be enough |
| About, version, updates (SettingsUI `AboutModalController`) | `app_version` (version, build, macOS, and the updater's state: downloading with percent, ready to install, up to date, failed; Mac App Store builds say so) | none (installing stays the user's click, since it restarts Telegram) | none | - | exists |
| Logout, delete account (SettingsUI `LogoutViewController`, `CancelResetAccountController`) | nothing | none, excluded on purpose | none | irreversible | doubt: excluded |
| Developer settings (SettingsUI `DeveloperViewController`) | nothing | none | none | - | doubt: debug only |

## 7. Groups and channels admin (ComposeUI, ChannelAdminUI, ChannelSettingsUI, PeerModerationUI, InviteLinksUI, ForumSettingsUI, GigagroupUI, StatisticsUI, GraphUI, BoostUI, MonetizationUI, AffiliateUI, ReportUI)

| Screen/feature | Agent can do now | Missing actions | Hook ideas | Risk | Status |
|---|---|---|---|---|---|
| New group, channel, bot (ComposeUI `CreateGroupViewController`, `CreateChannelController`, `CreateBotModalController`) | `create_group`, `create_channel` | `create_bot`: via @BotFather today | none | spam/loop | doubt: BotFather flow works through `start_bot` |
| Admins and bot admins (ChannelAdminUI `ChannelAdminsViewController`, `ChannelBotAdminController`) | `set_admin` | none | none | privacy | exists |
| Recent actions log (ChannelAdminUI `ChannelEventLogController`) | `admin_log`, `antispam_mistake` | none | none | - | exists |
| Members, removed users, permissions (PeerModerationUI) | `chat_members` (people the agent may not see are left out without a marker), `member_info` (join date, rank, rights, who promoted or restricted them), `restrict_member`, `remove_member`, `chat_permissions`, `removed_members` | nothing | `member_joined` (exists) | spam/loop | exists |
| Visibility, username, join settings (ChannelSettingsUI `ChannelVisibilityController`) | `set_username`, `chat_settings join_to_send`/`join_requests` | none | none | - | exists |
| Discussion group, reactions (ChannelSettingsUI `DiscussionSetModalController`, `ReactionsSettingsController`) | `chat_settings discussion_group`/`reactions` | none | none | - | exists |
| Group sticker set (ChannelSettingsUI `GroupStickerSetController`) | `group_sticker_set` (asks) | nothing | none | - | exists |
| Channel DMs and suggested posts (ChannelSettingsUI `SuggestPostController`) | `channel_direct_messages`, `suggested_posts`, `review_suggested_post` | none | none | money (price per message) | exists |
| Channel wallpaper (WallpaperUI `ChannelWallpapersController`) | `set_chat_wallpaper` | none | none | - | doubt: may need boosts |
| Invite links and join requests (InviteLinksUI) | `invite_links`, `invite_link`, `edit_invite_link`, `revoke_invite_link`, `delete_invite_link`, `invite_link_joins`, `join_requests`, `review_join_request` | none | `join_request_received` observe (triage with what they wrote), rate-limit | spam/loop | doubt: TelegramCore stores `updatePendingJoinRequests` only as a count in each chat's cached data and has no event for it, so the event needs a telegram-ios change or watching every chat the user admins; an agent can triage on a schedule with `join_requests` meanwhile |
| Join from a link (InviteLinksUI `JoinLinkPreviewModalController`, `RequestJoinChatModalController`) | `join_chat`, `resolve_link` | none | `chat_joined` observe; `before_join` gate | spam/loop | doubt: gate needs sub-second answer |
| Forum settings (ForumSettingsUI) | `set_forum` | none | none | - | exists |
| Broadcast group (GigagroupUI) | nothing | none, excluded on purpose | none | irreversible | doubt: excluded |
| Statistics (StatisticsUI, GraphUI charts) | `chat_stats`, `message_stats`, `audience_stats` (graphs summarized: followers, views, sources, languages, active hours, reactions, mutes; groups' members, messages, weekdays, top admins and inviters), `public_shares` (public reposts of a post or story), `boosters` (who boosts, with gift and giveaway sources), story totals in `read_stories` (views, reactions, reposts) and `story_viewers` | none | none | - | doubt: TelegramCore's `StoryStats` holds only the interactions and reactions graphs (chart JSON loaded per day); the totals an agent needs are already on the story, so a `story_stats` action would only add charts |
| Boosts (BoostUI `BoostChannelModalController`, `BoostReassignController`) | `boost_status`, `my_boosts`, `give_boost` | none | none | - | exists |
| Giveaways and gift links (BoostUI `GiveawayModalController`, `GiftLinkModalController`) | `giveaway_status` (prize, rules, channels to join and the user's part, read-only; a won Premium link is never shown), `gift_code_info` (checks a gift code or t.me/giftcode link without using it) | launching giveaways and applying codes stay with the user | none | money | exists (read-only) |
| Monetization, Fragment (MonetizationUI) | `revenue` (read-only, channels, groups and owned bots), `stars_history` and `export_stars_history` with chat, `hide_ads` | none (withdraw stays in app) | none | money | exists |
| Fragment usernames (MonetizationUI `FragmentUsernameController`) | `collectible_info` (purchase date and price of a collectible username or +888 number, with the Fragment link) | buying and selling stay on Fragment | none | money | exists (read-only) |
| Affiliate programs (AffiliateUI) | `affiliate_programs` | none | none | - | exists |
| Report (ReportUI) | `report` | none | none | spam/loop | exists |

## 8. Stories (StoriesUI)

| Screen/feature | Agent can do now | Missing actions | Hook ideas | Risk | Status |
|---|---|---|---|---|---|
| Story viewer (StoriesUI `StoryModalController`, `StoryViewController`) | `list_stories`, `read_stories`, `react_story`, `reply_story` (text, asks first), `hide_stories`, `report` | nothing known | none | privacy | exists |
| Post a story (StoriesUI `StoryRecorderOverlayWindowController`, `StoryPrivacyModalController`) | `post_story`, `edit_story`, `close_friends` | none | `before_story_post` (exists) | privacy | exists |
| My stories, archive, albums (StoriesUI `StoryMediaController`) | `story_archive`, `show_story_on_profile`, `story_albums`, `delete_story` | none | none | irreversible (delete) | exists |
| Viewers (StoriesUI `StoryViewersModalController`) | `story_viewers` | none | none | privacy | exists |
| Stealth mode (StoriesUI `StoryStealthModeController`) | `story_stealth` | none | none | - | exists |
| Story search by hashtag or place (StoriesUI `StoryFoundListController`) | `search_stories` (hashtag or cashtag, optionally in one chat, or the place of a story's location sticker by `story_id`; `read_stories` shows each story's place) | none | none | - | exists |
| Live streams in stories, star messages (StoriesUI `StoryLiveStreamInputView`, `StoryStreamStarMessageController`) | nothing | `story_stream_comment`: comment on a live story (free) | none | money (star messages) | doubt: paid messages excluded |
| Story alerts (SharedNotificationManager `startStoryNotifyListener`) | `chat_settings story_alerts`, `story_posted` observe (people and channels in the story bar or the chats listed, rate-limited per chat) | none | none | spam/loop | exists |

## 9. Calls and voice chats (CallsUI, GroupCallScreenUI, PushToTalk)

| Screen/feature | Agent can do now | Missing actions | Hook ideas | Risk | Status |
|---|---|---|---|---|---|
| One-to-one call window (CallsUI) | `call` (dial only) | `call_control`: mute or unmute, camera, screen share, hang up | `call_ended` observe (follow-up from the transcript) | privacy | exists: `call_state`, `call_control`, `end_call`, `call_ended` |
| Incoming call (CallsUI) | nothing | `answer_call` / `decline_call` | `incoming_call` observe: post caller context to the assistant chat; never delays ringing | privacy | doubt: answering without the user; observe is `later` |
| Call history (CallsUI `RecentCallsViewController`) | `recent_calls`, `clear_call_history` | none | none | irreversible | exists |
| Call rating and feedback (CallsUI `CallRatingModalViewController`, `CallFeedbackController`) | nothing | none | none | - | doubt: no value |
| Call settings (CallsUI `CallSettingsController`) | `app_settings calls.*` | none | none | - | exists |
| Group call / voice chat window (GroupCallScreenUI `GroupCallUIController`, `GroupCallDisplayAsController`, `GroupCallInviteLinkController`) | `voice_chat`, `join_voice_chat`, `start_voice_chat` | `voice_chat_control`: mute self, raise hand, leave, end (admin); `voice_chat_participants`: list, mute others (admin) | `voice_chat_started` observe in listed chats | privacy | exists: `voice_chat_state`, `voice_chat_control`, `leave_voice_chat` |
| RTMP live stream (GroupCallScreenUI `RTMPStartController`) | `start_voice_chat live_stream` | none | none | privacy (stream key) | doubt: never return the stream key |
| Call transcripts (LocalAgent `AIAssistantCallRecorder`) | reaches the assistant | none | none | privacy | exists |
| Push to talk hotkey (PushToTalk, HotKey) | nothing | none | none | - | doubt: hardware key, user only |

## 10. Media, files and viewers (GalleryUI, AudioPlayerUI, InstantPageUI, ImageCanvasUI, LocationUI, CalendarUI, ChatExportUI, QrStudioUI, TranslateUI, MediaRecorderUI)

| Screen/feature | Agent can do now | Missing actions | Hook ideas | Risk | Status |
|---|---|---|---|---|---|
| Media viewer (GalleryUI `GalleryPageController`, `GalleryRecognition`) | `download_media`, `save_media`, `open_media` (shows one message's photo or video), `recognize_text` (on-device text and QR codes of a photo); both seen working in the app on 2026-11-02 | nothing | none | privacy | exists |
| Picture in picture (GalleryUI `PIPVideoWindow`) | nothing | none | none | - | doubt: no use |
| Audio player and playlist (AudioPlayerUI `PlayerListController`, `InlineAudioPlayerView`) | nothing | `player_control`: play, pause, next, seek, speed of voice and music; current track | none | - | exists: `player_state`, `player_control` |
| Instant View pages (InstantPageUI) | `mini_apps`, `mini_app_read`, `mini_app_scroll` | none | none | - | exists |
| Photo and video editor (ImageCanvasUI) | nothing | none | none | - | doubt: agents edit in the VM and `send_file` |
| Round video recorder (MediaRecorderUI) | nothing | none | none | privacy (camera) | doubt: user only |
| Location picker and live location (LocationUI) | `send_location`, `share_live_location`, `live_locations`, `my_location` | none | none | privacy | exists |
| Calendar and date jump (CalendarUI) | `read_messages date` | `open_chat_at_date` (see Chat screen); clearing a day range | none | irreversible (range delete) | doubt: range delete must keep confirm |
| Chat export (ChatExportUI `ChatExportController`, `FullExportController`) | `export_chat` (Markdown or JSON, 5000 messages, no media), `export_chat_html` (the app's own HTML export into Downloads with media, a size limit and dates; confirmed, foreground only; the progress banner and Finder reveal are the app's) | none (the full account export stays in Data and Storage) | none | privacy | exists |
| QR Studio (QrStudioUI) | `qr_code` (sends a QR photo), `open_qr_studio` (seen in the app) | nothing | none | - | exists |
| Translate modal and AI styles (TranslateUI `TranslateModalController`, `AIStyleModalController`) | `translate` | `ai_style_rewrite`: Telegram's own tone rewrite | none | - | doubt: Premium server feature; agent can rewrite itself |
| Chat import (Telegram-Mac, LocalAgent `ChatImportActions`) | `import_chat` | none | none | - | exists |

## 11. Bots, mini apps and web (WebAppUI, SelectPeersUI)

| Screen/feature | Agent can do now | Missing actions | Hook ideas | Risk | Status |
|---|---|---|---|---|---|
| Mini app window and tabs (WebAppUI `WebappBrowserController`, `TabsController`) | `mini_apps`, `mini_app_read`, `mini_app_click`, `mini_app_type`, `mini_app_scroll`, `mini_app_button`, `mini_app_script`, `close_mini_app` (a mini app that asks before closing still asks the user) | none | none | money (in-app buys) | exists |
| Web games (WebAppUI `WebGameViewController`) | `mini_app_click` by point | none | none | - | exists |
| In-app browser (WebAppUI `WebsiteController`) | `mini_apps`, `mini_app_read` | none | `link_opened` observe | privacy | exists |
| Bot share-message and emoji-set prompts (WebAppUI `WebbotShareMessageModal`, `WebbotEmojisetModal`) | nothing | none | none | spam/loop | doubt: bot-driven sends must stay user-confirmed |
| Bot data transfer (WebAppUI `WebappTransferDataController`) | nothing | none | none | privacy | doubt: not agent business |
| Bot asks for a chat (SelectPeersUI `SelectBotRequestChat`) | nothing | none | none | privacy | doubt: picks which chat a bot gets |
| Peer pickers (SelectPeersUI `SelectPeersController`) | every action takes `chat` | none | none | - | exists |

## 12. Money: Stars, gifts, Premium, payments, wallet (StarsUI, PremiumUI, PaymentsUI, WalletUI, AddTonBalanceUI, GiftCraftingUI, CubeUI)

| Screen/feature | Agent can do now | Missing actions | Hook ideas | Risk | Status |
|---|---|---|---|---|---|
| Stars balance and history (StarsUI `Star_ListScreen`, `Star_Transaction`; MonetizationUI for bots and channels) | `stars_balance`, `stars_history` (the user's, or an owned bot's, channel's or group's; direction, dates, pages, TON), `export_stars_history` (CSV in Downloads) | none | none | money | exists |
| Stars subscriptions (StarsUI `Star_Subscription`) | `stars_subscriptions` (read-only: chat, price, period, renews or ends, missing balance) | nothing; cancel and renew stay in the app on purpose | none | money | exists |
| Buy Stars (StarsUI `Star_PurchaseInApp`, `StarPurchaseSession`) | nothing | none, excluded on purpose | none | money | doubt: excluded |
| Paid reactions (StarsUI `Star_ReactionsController`) | nothing | none, excluded on purpose | none | money | doubt: excluded |
| Send a gift (StarsUI `GiftingController`, `PremiumGiftingController`, `SelectGiftsModalController`) | nothing | `gift_catalog`: read-only prices and availability | none | money | doubt: only useful with sending, which is excluded |
| Received gifts (StarsUI `PreviewStarGiftController`, `PeerMediaGiftsController`) | `profile_gifts`, `arrange_profile_gift` | none (convert, upgrade, transfer excluded) | `gift_received` (exists) | money | exists |
| Gift marketplace, auctions, offers (StarsUI `StarGift_MarketplaceController`, `Star_Auction*`, `StarGift_OfferController`) | nothing | none, excluded on purpose | none | money | doubt: excluded |
| Gift crafting (GiftCraftingUI, CubeUI) | nothing | none, excluded on purpose | none | money, irreversible | doubt: excluded |
| Premium purchase and gifting (PremiumUI `PremiumBoardingController`, `PremiumLimitController`) | nothing | none (read-only `premium_features` in Settings) | none | money | doubt: excluded |
| Bot payments checkout (PaymentsUI `PaymentsCheckoutController`) | `open_invoice_checkout` (user pays) | none | `before_payment` gate | money | doubt: has its own confirmations (APP-HOOKS) |
| Payment receipts (PaymentsUI `PaymentsReceiptController`) | `payment_receipt` (read-only) | nothing | none | money | exists |
| TON wallet (WalletUI) | nothing | none, excluded on purpose | none | money | doubt: excluded |
| Add TON balance (AddTonBalanceUI) | nothing | none, excluded on purpose | none | money | doubt: excluded |

## 13. Assistant and Dictator (AIAssistantUI, LocalAgent)

| Screen/feature | Agent can do now | Missing actions | Hook ideas | Risk | Status |
|---|---|---|---|---|---|
| Assistant tab and floating assistant (AIAssistantUI `AIAssistantTabController`, `AIFloatingAssistant`) | the agent runs here; `batch` runs up to 10 actions | none | none | - | exists |
| Shortcuts and chips (AIAssistantUI `AIShortcutLibraryController`, `AIShortcutEditorController`) | `list_shortcuts`, `save_shortcut`, `pin_shortcut`, `delete_shortcut`, `shortcut_screen`, `run_shortcut` | none | none | - | exists |
| Hooks, watches, schedules (harness `create_hook`, `list_hooks`, `pause_hook`, `remove_hook`) | harness tools | none | every row above | spam/loop | exists |
| Agent access list and activity (AIAssistantUI `AIAgentAccessListController`, `AIAgentActivityController`) | nothing | none | none | privacy | doubt: an agent must never widen its own access |
| Safety, model picker, connect (AIAssistantUI `AIAssistantSafetyController`, `AIAssistantModelPicker`, `AIAssistantConnectController`) | nothing | none | none | privacy | doubt: user only |

## 14. Account, login and security (excluded set)

| Screen/feature | Agent can do now | Missing actions | Hook ideas | Risk | Status |
|---|---|---|---|---|---|
| Login (AuthUI, PhoneInputUI) | nothing | none, excluded on purpose | none | privacy | doubt: excluded |
| Log in to websites with Telegram (AuthUI `LoginWidgetConfirmationController`) | nothing | none, excluded on purpose | none | privacy | doubt: excluded |
| Passcode lock (PasscodeUI) | nothing | none, excluded on purpose | none | privacy | doubt: excluded |
| Passkeys, login email, frozen account, suspicious sessions (PasskeysUI) | nothing | none, excluded on purpose | none | privacy | doubt: excluded |
| Change phone number (ChangePhoneNumberUI) | nothing | none, excluded on purpose | none | irreversible | doubt: excluded |
| Proxies (ProxyUI) | nothing | none, excluded on purpose | none | privacy | doubt: excluded |
| Passport (PassportUI) | nothing | none, excluded on purpose | none | privacy | doubt: excluded |
| Age verification (VerifyAgeUI) | nothing | none, excluded on purpose | none | privacy | doubt: excluded |
| Switch and add accounts (SettingsUI, Telegram-Mac) | `switch_account` | none (adding an account is login) | none | privacy | exists |

## 15. System surfaces (Telegram-Mac)

| Screen/feature | Agent can do now | Missing actions | Hook ideas | Risk | Status |
|---|---|---|---|---|---|
| Notification banners (`Telegram-Mac/account/SharedNotificationManager.swift`) | `mute_chat`, `notification_settings`, `chat_settings` | none | `notification` gate (show or stay quiet) | privacy | doubt: must answer within the notification delay (APP-HOOKS) |
| Notification quick reply (`Telegram-Mac/utils/UNUserNotifications.swift`) | nothing | none | `before_send` + `message_sent` (see Send paths) | spam/loop | exists |
| Menu bar icon (`SharedAccountContext` `statusItem`: Activate/Hide, Quit) | `set_app_settings app.menu_bar_icon` | none | none | - | doubt: adding assistant items changes the UI |
| Dock badge (GeneralRows `GlobalBadgeNode` `dockTile`) | `unread_count` | none | none | - | exists |
| Dock menu | nothing (the app has no dock menu) | none | none | - | doubt: would change the UI |
| Main menu bar (`MMMenuItem`, MainMenu.xib) | nothing | none | none | - | doubt: everything there has an action already |
| Keyboard shortcuts (assistant Cmd+J local monitor in `AIFloatingAssistant`) | nothing | none | none | - | doubt: a global assistant hotkey is a UI change |
| App Intents and Shortcuts.app (`Telegram-Mac/app/AgentScripting.swift`: Ask agent, Open chat, Draft message, Unread count, Unread chats, Send message; 2 App Shortcuts) | 6 intents via `LocalAgentScripting.perform`; Unread Chats returns the chats and their latest messages as text; Send Message goes through `send_message` with the app's confirmation | `MuteAllIntent` for Focus filters | none | spam/loop (send) | doubt: a Focus filter (`SetFocusFilterIntent`) must decide what to mute and undo it when Focus ends; the two new intents haven't been run in Shortcuts.app yet |
| Spotlight (`Telegram-Mac/utils/Spotlight.swift`, peers indexed) | nothing | none | none | privacy | doubt: no agent use |
| Links funnel (`ChatHistoryUIHooksInstall.executeLink`, `InAppLinks.swift`) | `open_in_app`, `resolve_link` | none | `link_opened` observe; `before_open_link` gate with the source chat | privacy | doubt: `before_open_link` needs sub-second answer; `link_opened` exists |
| Share extension (TelegramShare) | nothing | none | none | privacy | doubt: separate process, no LocalAgent |
| Crash recovery screen (CrashRecoveryUI) | nothing | none | none | - | doubt: no user action |
| Window and current screen (Telegram-Mac `MainViewController`) | `current_screen`, `screenshot`, `open_in_app`, `open_chat` | none | none | privacy | exists |
| Any screen's controls through accessibility (`AgentAccessibility`, app hook `uiRoots`) | `ui_snapshot`, `ui_press`, `ui_action`, `ui_set_value`, `ui_scroll`, `ui_focus` | none | none | privacy, safety (refused: send, delete, leave, block, report, payments, Stars, wallet, passwords, passcode, login, sessions, exports; protected screens and password fields are never read; other presses ask) | exists |

## 16. Components with no screen of their own

| Screen/feature | Agent can do now | Missing actions | Hook ideas | Risk | Status |
|---|---|---|---|---|---|
| TGUIKit (views, tables, modals, windows) | n/a | none | none | - | doubt: no user action here |
| InputDataUI (form and list screens) | n/a | none | none | - | doubt: no user action here |
| ComponentsUI (send clock, duration badges) | n/a | none | none | - | doubt: no user action here |
| AlertsUI (`alert`, `verifyAlert` confirms) | n/a | none | none | - | doubt: no user action here |
| AvatarUI (avatar views) | n/a | none | none | - | doubt: no user action here |
| GraphUI (charts for StatisticsUI) | n/a | none | none | - | doubt: no user action here |
| CubeUI (gift crafting animation) | n/a | none | none | - | doubt: no user action here |
| DateSelectorUI (date and time pickers) | n/a | none | none | - | doubt: no user action here |
| SelectCountryUI (country picker) | n/a | none | none | - | doubt: no user action here |
| ModelPreviewUI (3D model viewer for files) | n/a | none | none | - | doubt: no user action here |
| RichTextEditorUI (rich text editor engine) | n/a | none (see Send paths) | none | - | doubt: no user action here |
| AboutFeatureUI (feature intro modals) | n/a | none | none | - | doubt: no user action here |

## Top 15 next

Ranked by user value divided by risk and effort.

1. ~~Notification quick reply runs `before_send` and `message_sent`~~ done (a947a06e3).
2. ~~App-side batching for `message_received` in busy groups~~ done (29dd65fd1).
3. Loop check and their own Ask rule for replies sent by `message_received` hooks: the per-chat cap (6 an hour) and the Ask rule (writes from hook runs always ask) are done.
4. ~~`mention_received` observe, rate-limited per chat~~ done (7d333a9f4, 29dd65fd1).
5. ~~Formatting-preserving rewrite~~ done for `before_send`/`before_edit`/`before_caption`.
6. ~~`search_settings`: find a setting by words and open its screen~~ done with `open_setting`; it reuses the Settings search, so it finds what that finds.
7. ~~More `set_app_settings` keys from General~~ done: send with Enter or Cmd+Enter, spelling and grammar, emoji replacement, in-app sounds, copy formatting, peer IDs, Force Touch, chat previews, large photos. Accept secret chats is left out on purpose.
8. ~~`player_control`: play, pause, next, seek and speed for voice and music~~ done with `player_state`.
9. ~~`call_control`~~ done: `call_state`, `call_control` (mute, camera, screen), `end_call` (confirm).
10. ~~`voice_chat_control`~~ done: `voice_chat_state`, `voice_chat_control` (mute, raise hand), `leave_voice_chat` (confirm); admin actions on others are not offered.
11. ~~`downloads`~~ done: finished downloads, `in_progress` with progress, and `download_control` (pause, resume, cancel). Reveal in Finder and starting a download are left for later.
12. ~~`reply_story`: send a reply message to a person's story~~ done (text replies; it asks like `send_message`, without the draft hand-off).
13. ~~`stars_subscriptions`: read-only list of paid subscriptions with price and renewal date~~ done; no cancel or renew.
14. ~~`call_ended` observe~~ done (7a3a2e1cb, 53edff52e); the transcript is not included.
15. ~~`before_story_post` transform~~ done.
