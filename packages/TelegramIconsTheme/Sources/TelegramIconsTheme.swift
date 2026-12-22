import SwiftSignalKit
import Foundation
import CoreGraphics

private final class IconSlotCache {
    var items: [CGImage?]
    init(count: Int) {
        self.items = Array(repeating: nil, count: count)
    }
}

public final class TelegramIconsTheme {
    public enum Key: Int, CaseIterable {
        case dialogMuteImage, dialogMuteImageSelected, outgoingMessageImage, readMessageImage, outgoingMessageImageSelected, readMessageImageSelected
        case sendingImage, sendingImageSelected, secretImage, secretImageSelected, pinnedImage, pinnedImageSelected
        case errorImage, errorImageSelected, chatSearch, chatActions, chatToggleSelected, chatToggleUnselected
        case chatMusicPlay, chatMusicPlayBubble_incoming, chatMusicPlayBubble_outgoing, chatMusicPause, chatMusicPauseBubble_incoming, chatMusicPauseBubble_outgoing
        case chatGradientBubble_incoming, chatGradientBubble_outgoing, composeNewChat, contactsNewContact, chatReadMarkInBubble1_outgoing, chatReadMarkInBubble2_outgoing
        case chatReadMarkOutBubble1, chatReadMarkOutBubble2, chatReadMarkOverlayBubble1, chatReadMarkOverlayBubble2, sentFailed, chatChannelViewsInBubble_incoming
        case chatChannelViewsInBubble_outgoing, chatChannelViewsOutBubble, chatChannelViewsOverlayBubble, chatPaidMessageInBubble_incoming, chatPaidMessageInBubble_outgoing, chatDiceStakeInBubble_incoming
        case chatDiceStakeInBubble_outgoing, chatDiceStakeOutBubble, chatDiceStakeOverlayBubble, chatNavigationBack, peerInfoAddMember, chatSearchUp
        case chatSearchUpDisabled, chatSearchDown, chatScrollUp, chatScrollUpActive, chatScrollDown, chatScrollDownActive
        case chatSendMessage, chatEntertainment, chatInlineDismiss, chatActiveReplyMarkup, chatDisabledReplyMarkup, chatSecretTimer
        case chatDeleteMessagesActive, generalNext, generalSelect, chatVoiceRecording, chatVideoRecording, chatRecord
        case deleteItem, deleteItemDisabled, chatAttachCamera, chatAttachLocation, mediaEmptyShared, mediaEmptyFiles
        case mediaEmptyMusic, mediaEmptyLinks, stickersAddFeatured, stickersAddedFeatured, stickersRemove, peerMediaDownloadFileStart
        case peerMediaDownloadFilePause, emojiRecentTab, emojiSmileTab, emojiNatureTab, emojiFoodTab, emojiSportTab
        case emojiCarTab, emojiObjectsTab, emojiSymbolsTab, emojiFlagsTab, emojiRecentTabActive, emojiSmileTabActive
        case emojiNatureTabActive, emojiFoodTabActive, emojiSportTabActive, emojiCarTabActive, emojiObjectsTabActive, emojiSymbolsTabActive
        case emojiFlagsTabActive, chatSendingInFrame_incoming, chatSendingInHour_incoming, chatSendingInMin_incoming, chatSendingInFrame_outgoing, chatSendingInHour_outgoing
        case chatSendingInMin_outgoing, chatSendingOutFrame, chatSendingOutHour, chatSendingOutMin, chatSendingOverlayFrame, chatSendingOverlayHour
        case chatSendingOverlayMin, chatActionUrl, callInlineDecline, callInlineMuted, callInlineUnmuted
        case chatFileThumb, chatFileThumbBubble_incoming, chatFileThumbBubble_outgoing, chatSecretThumb, chatSecretThumbSmall, chatMapPin
        case emptySearch, calendarBack, calendarNext, calendarBackDisabled, calendarNextDisabled, newChatCamera
        case callOutgoing, recentDismiss, chatSearchCancel, callSettings, chatActionInfo, dismissPinned
        case chatActionsActive, chatEntertainmentSticker, chatEmpty, stickerPackDelete, modalShare, modalClose
        case glass_close, chatListMention, chatListMentionActive, chatListMentionArchived, chatListMentionArchivedActive, chatListPollBadge
        case chatListPollBadgeActive, chatListPollBadgeArchived, chatListPollBadgeArchivedActive, chatMention, chatMentionActive, chatInstantView
        case chatInstantViewBubble_incoming, chatInstantViewBubble_outgoing, instantViewShare, instantViewActions, instantViewActionsActive, instantViewSafari
        case instantViewBack, groupStickerNotFound, settingsAskQuestion, settingsFaq, settingsStories, settingsGeneral
        case settingsLanguage, settingsNotifications, settingsSecurity, settingsStickers, settingsStorage, settingsSessions
        case settingsProxy, settingsAppearance, settingsPassport, settingsWallet, settingsUpdate, settingsFilters
        case settingsPremium, settingsGiftPremium, settingsAskQuestionActive, settingsFaqActive, settingsStoriesActive, settingsGeneralActive
        case settingsLanguageActive, settingsNotificationsActive, settingsSecurityActive, settingsStickersActive, settingsStorageActive, settingsSessionsActive
        case settingsProxyActive, settingsAppearanceActive, settingsPassportActive, settingsWalletActive, settingsUpdateActive, settingsFiltersActive
        case settingsProfile, settingsBusiness, settingsBusinessActive, settingsStars, generalCheck, settingsLogout
        case inputChannelMute, inputChannelUnmute, previewSenderDeleteFile, chatGroupToggleSelected, chatGroupToggleUnselected, successModalProgress
        case transparentBackground, passcodeTouchId, passcodeLogin, twoStepVerificationCreateIntro, ivAudioPlay, ivAudioPause
        case proxyEnable, proxyEnabled, proxyState, proxyDeleteListItem, proxyInfoListItem, proxyConnectedListItem
        case proxyAddProxy, proxyNextWaitingListItem, chatOverlayVoiceRecording, chatOverlayVideoRecording, chatOverlaySendRecording, chatOverlayLockArrowRecording
        case locationPin, locationMapPin, locationMapLocate, locationMapLocated, playerMusicPlaceholder, chatMusicPlaceholder
        case searchSaved, archivedChats, chatSwiping_delete, chatSwiping_pin, galleryPrev, galleryNext
        case galleryMore, galleryShare, galleryFastSave, galleryRotate, galleryZoomIn, galleryZoomOut
        case videoPlayerPlay, videoPlayerPause, videoPlayerEnterFullScreen, videoPlayerExitFullScreen, videoPlayerPIPIn, videoPlayerPIPOut
        case videoPlayerRewind15Forward, videoPlayerRewind15Backward, videoPlayerVolume, videoPlayerVolumeOff, videoPlayerClose, streamingVideoDownload
        case videoCompactFetching, compactStreamingFetchingCancel, pollAddOption, resort, chatPollVoteUnselected, chatPollVoteUnselectedBubble_incoming
        case chatPollVoteUnselectedBubble_outgoing, peerInfoAdmins, peerInfoRecentActions, peerInfoPermissions, peerInfoBanned, peerInfoMembers
        case peerInfoStarsBalance, peerInfoBalance, peerInfoTonBalance, peerInfoBotUsername, appUpdate, logoutOptionAddAccount
        case logoutOptionSetPasscode, logoutOptionClearCache, logoutOptionChangePhoneNumber, logoutOptionContactSupport, disableEmojiPrediction, scam
        case scamActive, fake, fakeActive, privacySettings_blocked, privacySettings_passcode, privacySettings_twoStep
        case privacy_settings_autodelete, deletedAccount, verifyDialog, verifyDialogActive, verify_dialog_left, verify_dialog_active_left
        case chatInputScheduled, appearanceAddPlatformTheme, wallet_qr, wallpaper_color_close, wallpaper_color_add, wallpaper_color_rotate
        case wallpaper_color_play, login_qr_cap, login_qr_empty_cap, chat_failed_scroller, chat_failed_scroller_active, poll_selected
        case poll_selection, poll_selected_correct, poll_selected_incorrect, poll_selected_incoming, poll_selection_incoming, poll_selected_correct_incoming
        case poll_selected_incorrect_incoming, poll_selected_outgoing, poll_selection_outgoing, poll_selected_correct_outgoing, poll_selected_incorrect_outgoing, poll_square_unselected
        case poll_square_unselected_incoming, poll_square_unselected_outgoing, poll_square_selected, poll_square_selected_incoming, poll_square_selected_outgoing, poll_square_selection
        case poll_square_selection_incoming, poll_square_selection_outgoing, chat_filter_add, chat_filter_bots, chat_filter_channels, chat_filter_custom
        case chat_filter_groups, chat_filter_muted, chat_filter_private_chats, chat_filter_unmuted, chat_filter_unread, chat_filter_non_contacts
        case chat_filter_bots_avatar, chat_filter_channels_avatar, chat_filter_muted_avatar, chat_filter_private_chats_avatar, chat_filter_read_avatar, chat_filter_large_groups_avatar
        case chat_filter_non_contacts_avatar, chat_filter_archive_avatar, chat_filter_new_chats, chat_filter_existing_chats, group_invite_via_link, tab_contacts
        case tab_contacts_active, tab_calls, tab_calls_active, tab_chats, tab_chats_active, tab_settings
        case tab_settings_active, profile_add_member, profile_call, profile_video_call, profile_leave, profile_message
        case profile_more, profile_mute, profile_unmute, profile_search, profile_secret_chat, profile_edit_photo
        case profile_block, profile_report, profile_share, profile_stats, profile_unblock, profile_translate
        case profile_join_channel, profile_boost, profile_archive, stats_boost_boost, stats_boost_giveaway, stats_boost_info
        case chat_quiz_explanation, chat_quiz_explanation_bubble_incoming, chat_quiz_explanation_bubble_outgoing, stickers_add_featured, stickers_add_featured_unread, stickers_favorite
        case stickers_favorite_active, channel_info_promo, channel_info_promo_bubble_incoming, channel_info_promo_bubble_outgoing, chat_share_message, chat_goto_message
        case chat_swipe_reply, gif_trending, gif_trending_active, gif_recent, gif_recent_active, chat_list_thumb_play
        case channel_comments_bubble, channel_comments_bubble_next, channel_comments_overlay, chat_replies_avatar, chat_pinned_message, chat_pinned_message_bubble_incoming
        case chat_pinned_message_bubble_outgoing, chat_pinned_message_overlay_bubble, profile_voice_chat, editor_draw, editor_delete, editor_crop
        case fast_copy_link, profile_channel_type, profile_group_type, profile_group_topics, profile_group_welcome, profile_group_discussion
        case profile_requests, profile_reactions, profile_channel_color, profile_channel_stats, profile_removed, profile_links
        case destruct_clear_history, chat_gigagroup_info, playlist_next, playlist_prev, playlist_next_locked, playlist_prev_locked
        case playlist_order_normal, playlist_order_reversed, playlist_order_random, playlist_repeat_none, playlist_repeat_circle, playlist_repeat_one
        case empty_chat_system, empty_chat_dark, empty_chat_light, empty_chat_system_active, empty_chat_dark_active, empty_chat_light_active
        case empty_chat_stickers_none, empty_chat_stickers_mysets, empty_chat_stickers_allsets, empty_chat_stickers_none_active, empty_chat_stickers_mysets_active, empty_chat_stickers_allsets_active
        case widget_peers_favorite, widget_peers_recent, widget_peers_both, widget_peers_favorite_active, widget_peers_recent_active, widget_peers_both_active
        case reactions_badge, reactions_badge_active, reactions_badge_archive, reactions_badge_archive_active, reactions_show_more, chat_reactions_badge
        case chat_reactions_badge_active, gallery_pip_close, gallery_pip_muted, gallery_pip_unmuted, gallery_pip_out, gallery_pip_pause
        case gallery_pip_play, notification_sound_add, premium_lock, premium_lock_gray, premium_plus, premium_account
        case premium_account_active, premium_boarding_feature_next, premium_emoji_lock, account_add_account, account_set_status, account_change_status
        case extend_content_lock, chatlist_forum_closed_topic, chatlist_forum_closed_topic_active, chatlist_arrow, chatlist_arrow_active, contact_set_photo
        case contact_suggest_photo, general_delete, storage_music_play, storage_music_pause, storage_media_play, general_chevron_up
        case general_chevron_down, account_settings_set_password, select_peer_create_channel, select_peer_create_group, msg_emoji_activities, msg_emoji_angry
        case msg_emoji_bath, msg_emoji_busy, msg_emoji_dislike, msg_emoji_food, msg_emoji_haha, msg_emoji_heart
        case msg_emoji_hi2, msg_emoji_home, msg_emoji_like, msg_emoji_neutral, msg_emoji_omg, msg_emoji_party
        case msg_emoji_sad, msg_emoji_sleep, msg_emoji_tongue, msg_emoji_vacation, msg_emoji_what, msg_emoji_work
        case msg_emoji_premium, installed_stickers_archive, installed_stickers_custom_emoji, installed_stickers_dynamic_order, installed_stickers_loop, installed_stickers_reactions
        case installed_stickers_suggest, installed_stickers_trending, folder_invite_link, folder_invite_link_revoked, folders_sidebar_edit, story_view_read
        case story_chatlist_reply, story_chatlist_reply_active, message_quote_accent, message_quote_bubble_incoming, message_quote_bubble_outgoing, channel_stats_likes
        case channel_stats_shares, channel_feature_background, channel_feature_background_photo, channel_feature_cover_color, channel_feature_cover_icon, channel_feature_link_color
        case channel_feature_link_icon, channel_feature_name_color, channel_feature_reaction, channel_feature_status, channel_feature_stories, channel_feature_emoji_pack
        case channel_feature_voice_to_text, channel_feature_no_ads, channel_feature_autotranslate, chat_hidden_author, chat_my_notes, premium_required_forward
        case create_new_message_general, avatar_star_badge_active, avatar_star_badge_large_gray, chatlist_apps, chat_input_send_gift, chat_input_suggest_post
        case todo_selection, todo_selected, todo_selection_other_incoming, todo_selection_other_outgoing, todo_selected_other_incoming, todo_selected_other_outgoing
        case send_message_large, chat_poll_votes_badge, chat_poll_votes_badge_active, chat_header_close, chat_header_back, chat_header_search
        case chat_header_voice_call, chat_header_call, chat_header_actions, chat_header_done, chat_header_secret_lock, chat_input_ai
        case chat_header_dismiss, chat_header_pinned_list, chat_header_translate, chat_header_translate_actions, chat_header_bot_settings, chat_header_story_close
        case chat_input_attach, chat_input_star, chat_search_next, chat_search_prev, chat_search_calendar, chat_search_cancel
        case chat_search_from, chat_search_premium_lock, chat_search_chevron, chat_search_next_disabled, chat_search_prev_disabled, chat_action_gigagroup_info
        case chat_action_monoforum, chat_action_gift, chat_input_record_voice, chat_input_record_video, livePhotoBadge, galleryLivePhotoPlay
        case galleryLivePhotoPlaying, chat_unsupported_papercut
    }

    private let cached = Atomic(value: IconSlotCache(count: Key.allCases.count))
    private let resolve: (Key) -> CGImage
    private let scaled: (CGFloat) -> TelegramIconsTheme?

    public init(resolve: @escaping (Key) -> CGImage) {
        self.resolve = resolve
        self.scaled = { _ in nil }
    }

    public init(scale: CGFloat, resolve: @escaping (Key, CGFloat) -> CGImage) {
        self.resolve = { resolve($0, scale) }
        self.scaled = { $0 == scale ? nil : TelegramIconsTheme(scale: $0, resolve: resolve) }
    }

    public func atScale(_ scale: CGFloat) -> TelegramIconsTheme { scaled(scale) ?? self }

    public subscript(_ key: Key) -> CGImage {
        let index = key.rawValue
        if let image = cached.with({ $0.items[index] }) {
            return image
        }
        let image = TelegramIconsDisplay.prepare(resolve(key))
        return cached.with { store in
            if let existing = store.items[index] {
                return existing
            }
            store.items[index] = image
            return image
        }
    }
}
