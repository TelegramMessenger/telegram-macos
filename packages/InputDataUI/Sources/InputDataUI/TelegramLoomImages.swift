import ColorPalette
import Colors
import Foundation
import FoundationUtils
import LoomCore
import LoomUI
import PlatformServices
import TelegramIconsTheme
import TelegramTheme

public enum TelegramLoomImages {
    private static let themePrefix = "theme:"
    private static let grayPrefix = "gray:"

    public enum Tint {
        case none, fixed(PlatformColor), palette(KeyPath<ColorPalette, PlatformColor>), alpha(KeyPath<ColorPalette, PlatformColor>, CGFloat), derived((ColorPalette) -> PlatformColor)

        public func resolve(_ colors: ColorPalette) -> PlatformColor? {
            switch self {
            case .none: return nil
            case let .fixed(color): return color
            case let .derived(color): return color(colors)
            case let .palette(path): return colors[keyPath: path]
            case let .alpha(path, alpha): return colors[keyPath: path].withAlphaComponent(alpha)
            }
        }
    }

    public enum Spec {
        case icon(TelegramIconsTheme.Key), uprightIcon(TelegramIconsTheme.Key), rowsFlippedIcon(TelegramIconsTheme.Key)
        case highlightIcon(TelegramIconsTheme.Key, KeyPath<ColorPalette, PlatformColor>), dimIcon(TelegramIconsTheme.Key), darkOrTextIcon(TelegramIconsTheme.Key)
        case themeImage(TelegramThemeImage, Tint), namedAsset(String, Tint), notifySettings(TelegramThemeImage), made((ColorPalette) -> LoomPixelImage?)
    }

    public struct Host {
        let specs: [String: Spec], fallbacks: (TelegramPresentationTheme, TelegramIconsTheme) -> [[String: () -> LoomPixelImage?]]
        let custom: (String, TelegramPresentationTheme) -> LoomPixelImage?, symbol: (String, ColorPalette) -> LoomPixelImage?

        public init(specs: [String: Spec] = [:], fallbacks: @escaping (TelegramPresentationTheme, TelegramIconsTheme) -> [[String: () -> LoomPixelImage?]] = { _, _ in [] },
                    custom: @escaping (String, TelegramPresentationTheme) -> LoomPixelImage? = { _, _ in nil }, symbol: @escaping (String, ColorPalette) -> LoomPixelImage? = { _, _ in nil }) {
            (self.specs, self.fallbacks, self.custom, self.symbol) = (specs, fallbacks, custom, symbol)
        }
    }

    public static func flipped(_ image: LoomPixelImage) -> LoomPixelImage {
        let source = PlatformImage(image), row = source.width * 4
        guard let pixels = source.pixels, pixels.premultipliedRGBA.count == row * source.height else { return image }
        let bytes = [UInt8](pixels.premultipliedRGBA), rows = (0 ..< source.height).reversed().flatMap { bytes[$0 * row ..< ($0 + 1) * row] }
        return PlatformImage(width: source.width, height: source.height, pixels: PlatformPixels(premultipliedRGBA: Data(rows), colorSpace: pixels.colorSpace))?.cgImage ?? image
    }

    public static func next(_ colors: ColorPalette) -> LoomPixelImage {
        TelegramThemeHooks.shared.image(.iconGeneralNext).precomposed(colors.grayText.withAlphaComponent(0.5))
    }

    public static func resolver(_ presentation: TelegramPresentationTheme, host: Host) -> (String) -> LoomPixelImage? {
        let colors = presentation.colors, imageScale = System.backingScale, icons = presentation.icons.atScale(imageScale)
        let check = generateCheckSelected(foregroundColor: colors.accent, backgroundColor: colors.underSelectedColor)
        var fallbacks = named(check: check, icons: icons)
        for source in host.fallbacks(presentation, icons) { fallbacks.merge(source) { $1 } }
        if #unavailable(macOS 11.0) {
            fallbacks["symbol:pin.fill:12:gray"] = fallbacks["icon.chatListPinned"]
            fallbacks["symbol:bell.slash.fill:11:gray"] = fallbacks["icon.chatListMuted"]
        }
        var cache = ["icon.peerCheck": TelegramThemeHooks.shared.image(.iconUsernameAvailability).precomposed(colors.accent)]
        func resolve(_ name: String) -> LoomPixelImage? {
            if let hit = cache[name] { return hit }
            let resolved: LoomPixelImage?
            if let spec = host.specs[name] ?? specs[name] {
                switch spec {
                case let .icon(key): resolved = icons[key]
                case let .uprightIcon(key): resolved = flipped(icons[key])
                case let .rowsFlippedIcon(key): resolved = flipped(icons[key])
                case let .highlightIcon(key, path): resolved = LoomImageTransform.tinted(icons[key], color: colors[keyPath: path].cgColor, space: deviceColorSpace)
                case let .dimIcon(key): resolved = LoomImage(icons[key]).precomposed(PlatformColor.white.withAlphaComponent(0.7))
                case let .darkOrTextIcon(key): resolved = colors.isDark ? icons[key] : LoomImage(icons[key]).precomposed(colors.text)
                case let .themeImage(image, tint): resolved = TelegramThemeHooks.shared.image(image).precomposed(tint.resolve(colors))
                case let .namedAsset(asset, tint): resolved = TelegramVectorIcons.named(asset)?.precomposed(tint.resolve(colors))
                case let .notifySettings(image):
                    let generated = generateSettingsIcon(TelegramThemeHooks.shared.image(image).precomposed(flipVertical: true, scale: imageScale), scale: imageScale)
                    resolved = flipped(colors.parent.isMonochrome ? monochromeIcon(generated) : generated)
                case let .made(make): resolved = make(colors)
                }
            } else if name.hasPrefix(themePrefix) {
                resolved = themed(name, colors: colors)
            } else if name.hasPrefix(grayPrefix) {
                resolved = resolve(String(name.dropFirst(grayPrefix.count))).map(monochromeIcon)
            } else if let custom = host.custom(name, presentation) {
                resolved = custom
            } else { return fallbacks[name]?() ?? host.symbol(name, colors) }
            if let resolved { cache[name] = resolved }
            return resolved
        }
        return resolve
    }

    public static func named(check: LoomPixelImage?, icons: TelegramIconsTheme) -> [String: () -> LoomPixelImage?] {
        var result: [String: () -> LoomPixelImage?] = [
            "check": { check },
            "icon.messagePriceStar": { TelegramThemeHooks.shared.image(.iconStarCurrency).precomposed(zoom: 0.75) },
            "icon.boostLightning": { (TelegramVectorIcons.named("Icon_Boost_Lighting") ?? LoomImage(size: .zero)).precomposed() },
            "icon.dataStorageUsage": { flipped(TelegramThemeHooks.shared.image(.iconStorageUsage).precomposed(flipVertical: true)) },
            "icon.dataNetworkUsage": { flipped(TelegramThemeHooks.shared.image(.iconNetworkUsage).precomposed(flipVertical: true)) },
            "icon.communityAvatarStack": { TelegramVectorIcons.named("Icon_Community_AvatarStack")?.precomposed() },
        ]
        for (name, key) in directIcons { result[name] = { icons[key] } }
        for (name, key) in uprightIcons { result[name] = { flipped(icons[key]) } }
        for (name, image) in assets { result[name] = { TelegramThemeHooks.shared.image(image).precomposed() } }
        return result
    }

    private static func themed(_ name: String, colors: ColorPalette) -> LoomPixelImage? {
        let parts = name.dropFirst(themePrefix.count).split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        guard let asset = parts.first, !asset.isEmpty else { return nil }
        guard let image = TelegramThemeImage(rawValue: asset).map(TelegramThemeHooks.shared.image) ?? TelegramVectorIcons.named(asset) else { return nil }
        guard parts.count > 1 else { return image.precomposed() }
        guard var tint = colors.documentColors[parts[1]] ?? (parts[1].hasPrefix("#") ? PlatformColor(hexString: parts[1]) : nil) else { return nil }
        if parts.count == 3 {
            guard let alpha = Double(parts[2]), alpha >= 0, alpha <= 1 else { return nil }
            tint = tint.withAlphaComponent(CGFloat(alpha))
        }
        return image.precomposed(tint)
    }

    private static let directIcons: [(String, TelegramIconsTheme.Key)] = [
        ("icon.tabContacts", .tab_contacts), ("icon.tabContactsActive", .tab_contacts_active),
        ("icon.installedStickersReactions", .installed_stickers_reactions), ("icon.emojiPredictionDisable", .disableEmojiPrediction),
        ("icon.ivAudioPlay", .ivAudioPlay), ("icon.ivAudioPause", .ivAudioPause), ("icon.chatMapPin", .chatMapPin), ("icon.chatNavigation.scroller", .chatScrollUp), ("icon.chatNavigation.mentions", .chatMention), ("icon.chatNavigation.reactions", .chat_reactions_badge), ("icon.chatNavigation.pollVotes", .chat_poll_votes_badge),
        ("icon.reactionsShowMore", .reactions_show_more),
        ("icon.premiumLockGray", .premium_lock_gray), ("icon.premiumLock", .premium_lock), ("icon.settingsQrCode", .wallet_qr), ("icon.generalSelect", .generalSelect),
        ("icon.widgetPeers.favorite", .widget_peers_favorite), ("icon.widgetPeers.favorite.active", .widget_peers_favorite_active), ("icon.widgetPeers.recent", .widget_peers_recent), ("icon.widgetPeers.recent.active", .widget_peers_recent_active),
        ("icon.widgetPeers.both", .widget_peers_both), ("icon.widgetPeers.both.active", .widget_peers_both_active), ("icon.fastCopyLink", .fast_copy_link),
        ("icon.widgetAppearance.system", .empty_chat_system), ("icon.widgetAppearance.system.active", .empty_chat_system_active), ("icon.widgetAppearance.dark", .empty_chat_dark), ("icon.widgetAppearance.dark.active", .empty_chat_dark_active),
        ("icon.widgetAppearance.light", .empty_chat_light), ("icon.widgetAppearance.light.active", .empty_chat_light_active), ("icon.widgetStickers.none", .empty_chat_stickers_none), ("icon.widgetStickers.none.active", .empty_chat_stickers_none_active),
        ("icon.widgetStickers.mysets", .empty_chat_stickers_mysets), ("icon.widgetStickers.mysets.active", .empty_chat_stickers_mysets_active), ("icon.widgetStickers.allsets", .empty_chat_stickers_allsets), ("icon.widgetStickers.allsets.active", .empty_chat_stickers_allsets_active),
        ("icon.boostPerk.story", .channel_feature_stories), ("icon.boostPerk.reaction", .channel_feature_reaction), ("icon.boostPerk.nameColor", .channel_feature_name_color), ("icon.boostPerk.profileColor", .channel_feature_cover_color),
        ("icon.boostPerk.profileIcon", .channel_feature_cover_icon), ("icon.boostPerk.linkColor", .channel_feature_link_color), ("icon.boostPerk.linkIcon", .channel_feature_link_icon), ("icon.boostPerk.emojiStatus", .channel_feature_status),
        ("icon.boostPerk.wallpaper", .channel_feature_background), ("icon.boostPerk.customWallpaper", .channel_feature_background_photo), ("icon.boostPerk.audioTranscription", .channel_feature_voice_to_text), ("icon.boostPerk.emojiPack", .channel_feature_emoji_pack),
        ("icon.boostPerk.noAds", .channel_feature_no_ads), ("icon.boostPerk.autoTranslation", .channel_feature_autotranslate), ("icon.scam", .scam), ("icon.fake", .fake),
        ("icon.verifyDialog", .verifyDialog), ("icon.chatAttachLocation", .chatAttachLocation), ("icon.locationPin", .locationPin), ("icon.locationMapLocated", .locationMapLocated),
        ("icon.locationMapPin", .locationMapPin), ("icon.locationMapLocate", .locationMapLocate), ("icon.emptySearch", .emptySearch), ("icon.groupStickerNotFound", .groupStickerNotFound),
        ("icon.stickerPackDelete", .stickerPackDelete), ("icon.chatSearch", .chatSearch), ("icon.emojiSmileTab", .emojiSmileTab), ("icon.chatActions", .chatActions),
        ("icon.chatActionInfo", .chatActionInfo), ("icon.chatActionsActive", .chatActionsActive), ("icon.composeNewChat", .composeNewChat), ("icon.chatListContactsAdd", .contactsNewContact),
        ("icon.chatListBack", .chatNavigationBack), ("icon.chatListProxyOff", .proxyEnable), ("icon.chatListProxyOnline", .proxyEnabled), ("icon.chatListProxyConnecting", .proxyState),
        ("icon.instantViewActions", .instantViewActions), ("icon.instantViewActionsActive", .instantViewActionsActive), ("icon.instantViewBack", .instantViewBack), ("icon.instantViewSafari", .instantViewSafari),
        ("icon.instantViewShare", .instantViewShare), ("icon.channelStatsLikes", .channel_stats_likes), ("icon.channelStatsShares", .channel_stats_shares), ("icon.storageMusicPlay", .storage_music_play),
        ("icon.storageMusicPause", .storage_music_pause), ("icon.storageMediaPlay", .storage_media_play), ("icon.chatToggleSelected", .chatToggleSelected), ("icon.chatToggleUnselected", .chatToggleUnselected),
        ("icon.peerMediaDownloadFileStart", .peerMediaDownloadFileStart), ("icon.peerMediaDownloadFilePause", .peerMediaDownloadFilePause), ("icon.chatInstantView", .chatInstantView), ("icon.deleteItem", .deleteItem), ("icon.newChatCamera", .newChatCamera),
        ("icon.deleteItemDisabled", .deleteItemDisabled), ("icon.resort", .resort), ("icon.recentDismiss", .recentDismiss), ("icon.statisticsReactions", .channel_stats_likes),
        ("icon.chatGroupToggleSelected", .chatGroupToggleSelected), ("icon.chatGroupToggleUnselected", .chatGroupToggleUnselected), ("icon.generalCheck", .generalCheck), ("icon.profileEditPhoto", .profile_edit_photo),
        ("icon.proxyConnectedListItem", .proxyConnectedListItem), ("icon.proxyNextWaitingListItem", .proxyNextWaitingListItem), ("icon.proxyInfoListItem", .proxyInfoListItem), ("icon.proxyDeleteListItem", .proxyDeleteListItem),
        ("icon.pollAddOption", .pollAddOption), ("icon.pollSelected", .poll_selected), ("icon.sendMessageLarge", .send_message_large),
        ("icon.chatOverlayVoiceRecording", .chatOverlayVoiceRecording), ("icon.chatOverlayVideoRecording", .chatOverlayVideoRecording), ("icon.chatInputRecordVoice", .chat_input_record_voice), ("icon.chatInputRecordVideo", .chat_input_record_video),
        ("icon.chatEntertainment", .chatEntertainment), ("icon.chatInlineDismiss", .chatInlineDismiss), ("icon.chatInputStar", .chat_input_star), ("icon.twoStepVerificationCreateIntro", .twoStepVerificationCreateIntro),
        ("icon.chatEntertainmentSticker", .chatEntertainmentSticker), ("icon.chatActiveReplyMarkup", .chatActiveReplyMarkup), ("icon.chatDisabledReplyMarkup", .chatDisabledReplyMarkup), ("icon.inputChannelMute", .inputChannelMute),
        ("icon.inputChannelUnmute", .inputChannelUnmute), ("icon.chatInputSendGift", .chat_input_send_gift), ("icon.chatInputSuggestPost", .chat_input_suggest_post), ("icon.chatInputScheduled", .chatInputScheduled), ("icon.chatSecretTimer", .chatSecretTimer),
        ("icon.chatInputAttach", .chat_input_attach), ("icon.chatInputAi", .chat_input_ai), ("icon.disableEmojiPrediction", .disableEmojiPrediction),
        ("icon.chatHeaderDone", .chat_header_done),
        ("icon.profile_message", .profile_message), ("icon.profile_call", .profile_call), ("icon.profile_video_call", .profile_video_call), ("icon.profile_mute", .profile_mute), ("icon.profile_unmute", .profile_unmute),
        ("icon.profile_report", .profile_report), ("icon.profile_secret_chat", .profile_secret_chat), ("icon.profile_share", .profile_share), ("icon.profile_unblock", .profile_unblock), ("icon.profile_block", .profile_block),
        ("icon.profile_more", .profile_more), ("icon.profile_add_member", .profile_add_member), ("icon.profile_boost", .profile_boost), ("icon.profile_archive", .profile_archive), ("icon.profile_voice_chat", .profile_voice_chat),
        ("icon.profile_stats", .profile_stats), ("icon.profile_leave", .profile_leave), ("icon.profile_join_channel", .profile_join_channel), ("icon.profile_translate", .profile_translate), ("icon.profile_search", .profile_search),
    ]

    private static let uprightIcons: [(String, TelegramIconsTheme.Key)] = [
        ("icon.contactSetPhoto", .contact_set_photo), ("icon.settingsNotifications", .settingsNotifications), ("icon.create_new_message_general", .create_new_message_general), ("icon.chat_filter_add", .chat_filter_add),
        ("icon.notificationSoundAdd", .notification_sound_add), ("icon.settingsPrivacy", .settingsSecurity), ("icon.settingsStorage", .settingsStorage), ("icon.settingsLanguage", .settingsLanguage),
        ("icon.settingsAppearance", .settingsAppearance), ("icon.settingsStickers", .settingsStickers), ("icon.settingsProfile", .settingsProfile), ("icon.settingsProxy", .settingsProxy),
        ("icon.settingsAskQuestion", .settingsAskQuestion), ("icon.settingsFaq", .settingsFaq), ("icon.logoutOptionAddAccount", .logoutOptionAddAccount), ("icon.logoutOptionSetPasscode", .logoutOptionSetPasscode),
        ("icon.logoutOptionClearCache", .logoutOptionClearCache), ("icon.logoutOptionChangePhoneNumber", .logoutOptionChangePhoneNumber), ("icon.logoutOptionContactSupport", .logoutOptionContactSupport), ("icon.chatListPinned", .pinnedImage),
        ("icon.chatListMuted", .dialogMuteImage), ("icon.stickersAddFeatured", .stickersAddFeatured), ("icon.stickersAddedFeatured", .stickersAddedFeatured), ("icon.installedStickersSuggest", .installed_stickers_suggest),
        ("icon.installedStickersLoop", .installed_stickers_loop), ("icon.installedStickersTrending", .installed_stickers_trending), ("icon.installedStickersArchive", .installed_stickers_archive), ("icon.installedStickersCustomEmoji", .installed_stickers_custom_emoji),
        ("icon.installedStickersDynamicOrder", .installed_stickers_dynamic_order), ("icon.statisticsShares", .channel_stats_shares), ("icon.clearChatHistory", .destruct_clear_history),
        ("icon.proxyAddProxy", .proxyAddProxy), ("icon.generalDelete", .general_delete), ("icon.peerInfoAddMember", .peerInfoAddMember), ("icon.profile_removed", .profile_removed),
        ("icon.chatSearchUp", .chatSearchUp), ("icon.chatSearchUpDisabled", .chatSearchUpDisabled), ("icon.chatSearchDown", .chatSearchDown), ("icon.chatFilterAdd", .chat_filter_add),
        ("icon.settingsGeneral", .settingsGeneral), ("icon.settingsStories", .settingsStories), ("icon.settingsSessions", .settingsSessions), ("icon.settingsPassport", .settingsPassport),
        ("icon.settingsBusiness", .settingsBusiness), ("icon.settingsWallet", .settingsWallet), ("icon.settingsFilters", .settingsFilters), ("icon.settingsUpdate", .settingsUpdate),
        ("icon.settingsGeneralActive", .settingsGeneralActive), ("icon.settingsStoriesActive", .settingsStoriesActive), ("icon.settingsProxyActive", .settingsProxyActive), ("icon.settingsStickersActive", .settingsStickersActive),
        ("icon.settingsNotificationsActive", .settingsNotificationsActive), ("icon.settingsLanguageActive", .settingsLanguageActive), ("icon.settingsAppearanceActive", .settingsAppearanceActive), ("icon.settingsPrivacyActive", .settingsSecurityActive),
        ("icon.settingsStorageActive", .settingsStorageActive), ("icon.settingsSessionsActive", .settingsSessionsActive), ("icon.settingsPassportActive", .settingsPassportActive), ("icon.settingsBusinessActive", .settingsBusinessActive),
        ("icon.settingsWalletActive", .settingsWalletActive), ("icon.settingsFaqActive", .settingsFaqActive), ("icon.settingsAskQuestionActive", .settingsAskQuestionActive), ("icon.settingsFiltersActive", .settingsFiltersActive),
        ("icon.settingsUpdateActive", .settingsUpdateActive), ("icon.settingsPremium", .settingsPremium), ("icon.settingsGiftPremium", .settingsGiftPremium), ("icon.settingsStars", .settingsStars),
        ("icon.account_set_status", .account_set_status), ("icon.account_change_status", .account_change_status), ("icon.account_settings_set_password", .account_settings_set_password), ("icon.account_add_account", .account_add_account),
        ("icon.headerNext", .generalNext),
    ]

    private static let assets: [(String, TelegramThemeImage)] = [
        ("icon.starCurrency", .iconStarCurrency), ("icon.chatAdmins", .iconChatAdmins), ("icon.liteMode.video", .iconLiteModeVideos), ("icon.liteMode.gif", .iconLiteModeGifs),
        ("icon.liteMode.stickers", .iconLiteModeStickers), ("icon.liteMode.emoji", .iconLiteModeEmoji), ("icon.liteMode.emoji_effects", .iconLiteModeEmojiEffects), ("icon.liteMode.animations", .iconLiteModeEffects),
        ("icon.liteMode.blur", .iconLiteModeBlur), ("icon.liteMode.menu_animations", .iconLiteModeMenu),
    ]

    private static let specs: [String: Spec] = {
        var table: [String: Spec] = [:]
        let directIcons: [(String, TelegramIconsTheme.Key)] = [
            ("icon.emptyChat", .chatEmpty), ("icon.newsFeedbackDislike", .msg_emoji_dislike), ("icon.newsThumbPlay", .chat_list_thumb_play), ("icon.chatHeaderDismiss", .chat_header_dismiss),
            ("icon.chatAttachCamera", .chatAttachCamera), ("icon.chatHeaderTranslate", .chat_header_translate), ("icon.chatHeaderTranslateActions", .chat_header_translate_actions), ("icon.chatHeaderBotSettings", .chat_header_bot_settings),
            ("icon.affiliateNext", .generalNext), ("icon.calendarBack", .calendarBack), ("icon.calendarBackDisabled", .calendarBackDisabled), ("icon.calendarNext", .calendarNext),
            ("icon.calendarNextDisabled", .calendarNextDisabled), ("icon.storySearchLivePhoto", .livePhotoBadge), ("icon.peerMediaEmpty", .mediaEmptyShared), ("icon.storySearchPin", .locationPin),
            ("icon.premiumGiftingPerkNext", .premium_boarding_feature_next), ("icon.stickersRemove", .stickersRemove), ("icon.glassClose", .glass_close), ("icon.passcodeLogin", .passcodeLogin),
            ("icon.starReactionAnonymous", .chat_hidden_author), ("icon.starsPurchaseSubscription", .avatar_star_badge_large_gray), ("icon.videoPlayerPlay", .videoPlayerPlay), ("icon.videoPlayerPause", .videoPlayerPause),
            ("icon.videoPlayerRewind15Forward", .videoPlayerRewind15Forward), ("icon.videoPlayerRewind15Backward", .videoPlayerRewind15Backward), ("icon.videoPlayerVolume", .videoPlayerVolume), ("icon.videoPlayerVolumeOff", .videoPlayerVolumeOff),
            ("icon.videoPlayerPIPIn", .videoPlayerPIPIn), ("icon.videoPlayerPIPOut", .videoPlayerPIPOut), ("icon.videoPlayerEnterFullScreen", .videoPlayerEnterFullScreen), ("icon.videoPlayerExitFullScreen", .videoPlayerExitFullScreen),
            ("icon.videoPlayerClose", .videoPlayerClose), ("icon.galleryPipPlay", .gallery_pip_play), ("icon.galleryPipPause", .gallery_pip_pause), ("icon.galleryPipMuted", .gallery_pip_muted),
            ("icon.galleryPipUnmuted", .gallery_pip_unmuted), ("icon.galleryPipOut", .gallery_pip_out), ("icon.galleryPipClose", .gallery_pip_close), ("icon.storyMediaPin", .chatSwiping_pin),
            ("icon.avatarStarBadgeLarge", .avatar_star_badge_large_gray), ("icon.peerVerified", .verifyDialog), ("icon.premiumRequiredForward", .premium_required_forward), ("icon.peerVerifiedActive", .verifyDialogActive),
            ("icon.peerScam", .scam), ("icon.peerScamActive", .scamActive), ("icon.peerFake", .fake), ("icon.peerFakeActive", .fakeActive),
            ("icon.sentFailed", .sentFailed), ("icon.storyViewers.view", .story_view_read), ("icon.audioPlaceholder", .playerMusicPlaceholder), ("icon.playlist.previous", .playlist_prev),
            ("icon.playlist.previousLocked", .playlist_prev_locked), ("icon.playlist.next", .playlist_next), ("icon.playlist.nextLocked", .playlist_next_locked), ("icon.playlist.order.normal", .playlist_order_normal),
            ("icon.playlist.order.reversed", .playlist_order_reversed), ("icon.playlist.order.random", .playlist_order_random), ("icon.playlist.repeat.none", .playlist_repeat_none), ("icon.playlist.repeat.one", .playlist_repeat_one),
            ("icon.playlist.repeat.circle", .playlist_repeat_circle), ("icon.audioPlay", .chatMusicPlay), ("icon.audioPause", .chatMusicPause), ("icon.stickerPanelClear", .wallpaper_color_close), ("icon.wallpaperColorAdd", .wallpaper_color_add),
            ("icon.shareModalClose", .modalClose), ("icon.chatNavigationBack", .chatNavigationBack), ("icon.modalShare", .modalShare), ("icon.chatSendMessage", .chatSendMessage),
            ("icon.callBarMuted", .callInlineMuted), ("icon.callBarUnmuted", .callInlineUnmuted), ("icon.callBarEnd", .callInlineDecline),
        ]
        for (name, key) in directIcons { table[name] = .icon(key) }
        for (name, key) in [("icon.joinGroupCallClose", TelegramIconsTheme.Key.glass_close), ("icon.quickSwitcherAddAccount", TelegramIconsTheme.Key.account_add_account), ("icon.callOutgoing", TelegramIconsTheme.Key.callOutgoing)] { table[name] = .uprightIcon(key) }
        for (name, key) in [("icon.folderShareCreate", TelegramIconsTheme.Key.group_invite_via_link), ("icon.folderShareLink", TelegramIconsTheme.Key.folder_invite_link), ("icon.folderShareRevokedLink", TelegramIconsTheme.Key.folder_invite_link_revoked),
                            ("icon.privacy.twoStep", TelegramIconsTheme.Key.privacySettings_twoStep), ("icon.privacy.passcode", TelegramIconsTheme.Key.privacySettings_passcode),
                            ("icon.privacy.blocked", TelegramIconsTheme.Key.privacySettings_blocked), ("icon.privacy.autoDelete", TelegramIconsTheme.Key.privacy_settings_autodelete)] { table[name] = .rowsFlippedIcon(key) }
        for (name, key, path) in [("icon.chatListComposeOptions", TelegramIconsTheme.Key.chatActions, \ColorPalette.accent), ("icon.authProxyEnable", TelegramIconsTheme.Key.proxyEnable, \ColorPalette.text), ("icon.authProxyEnabled", TelegramIconsTheme.Key.proxyEnabled, \ColorPalette.text), ("icon.authProxyState", TelegramIconsTheme.Key.proxyState, \ColorPalette.text), ("icon.chatEntertainment.hover", TelegramIconsTheme.Key.chatEntertainment, \ColorPalette.accent), ("icon.chatEntertainmentSticker.hover", TelegramIconsTheme.Key.chatEntertainmentSticker, \ColorPalette.accent)] { table[name] = .highlightIcon(key, path) }
        for (name, key) in [("icon.galleryShare", TelegramIconsTheme.Key.galleryShare), ("icon.galleryMore", TelegramIconsTheme.Key.galleryMore), ("icon.galleryZoomIn", TelegramIconsTheme.Key.galleryZoomIn), ("icon.galleryZoomOut", TelegramIconsTheme.Key.galleryZoomOut), ("icon.galleryRotate", TelegramIconsTheme.Key.galleryRotate), ("icon.galleryFastSave", TelegramIconsTheme.Key.galleryFastSave)] { table[name] = .icon(key); table[name + "Dim"] = .dimIcon(key) }
        let darkOrText: [(String, TelegramIconsTheme.Key)] = [
            ("icon.gifPanelRecent", .gif_recent), ("icon.gifPanelRecentActive", .gif_recent_active), ("icon.gifPanelTrending", .gif_trending), ("icon.gifPanelTrendingActive", .gif_trending_active),
            ("icon.stickerPanelFavorite", .stickers_favorite), ("icon.stickerPanelFavoriteActive", .stickers_favorite_active), ("icon.stickerPanelRecent", .emojiRecentTab), ("icon.stickerPanelRecentActive", .emojiRecentTabActive),
            ("icon.stickerPanelFeatured", .stickers_add_featured), ("icon.stickerPanelFeaturedUnread", .stickers_add_featured_unread),
        ]
        for (name, key) in darkOrText { table[name] = .darkOrTextIcon(key) }
        let themeGroups: [(Tint, [(String, TelegramThemeImage)])] = [
            (.none, [("icon.statusPremium", .iconPeerPremium), ("icon.statusPremiumLarge", .iconPremiumStickerPack)]),
            (.palette(\.darkGrayText), [("icon.instantViewFavicon", .iconInstantViewFavicon)]),
            (.palette(\.accent), [("icon.chatSearchToken", .iconSearchInputTag), ("icon.auctionTopBidders", .iconAuctionInfoOption1), ("icon.auctionBidCarryover", .iconAuctionInfoOption2), ("icon.auctionMissedBidders", .iconAuctionInfoOption3)]),
            (.fixed(.white), [("icon.monoforumAll", .iconSidebarAllChats), ("icon.monoforumNew", .iconNewThreadSmall), ("icon.monoforumToggle", .iconMonoforumToggle), ("icon.monoforumPin", .iconMonoforumPin), ("icon.monoforumLock", .iconMonoforumLock), ("icon.mediaSensitive", .iconMediaSensitiveContent)]),
            (.palette(\.grayIcon), [("icon.searchField", .iconSearchField), ("icon.searchClear", .iconSearchClear)]),
            (.palette(\.underSelectedColor), [("icon.premiumLock", .iconPremiumLock)]),
            (.palette(\.greenUI), [("icon.storyViewers.repost", .iconStoryRepostFrom), ("icon.storyViewers.forward", .iconStoryForwarded)]),
            (.alpha(\.grayText, 0.75), [("icon.menuLock", .iconEmojiLock)]),
            (.alpha(\.accent, 0.2), [("icon.chatSearchTagPremium", .iconSavedMessagesPremiumTag)]),
            (.alpha(\.accent, 0.6), [("icon.chatSearchTagSelected", .iconSavedMessagesPremiumTag)]),
            (.alpha(\.listBackground, 0.25), [("icon.chatSearchTag", .iconSavedMessagesPremiumTag)]),
        ]
        for (tint, entries) in themeGroups { for (name, image) in entries { table[name] = .themeImage(image, tint) } }
        table["icon.optionLock"] = .themeImage(.iconOptionLock, .none)
        let namedGroups: [(Tint, [(String, String)])] = [
            (.none, [("icon.walletQrGram", "Wallet_QrGram"), ("icon.walletTopGram", "Wallet_TopGram"), ("icon.walletSwap", "Wallet_Swap"), ("icon.walletTon", "Wallet_Ton"), ("icon.quote", "Icon_Quote"), ("icon.copyCode", "Icon_CopyCode"), ("icon.walletTransactionGram", "Wallet_TransactionGram"), ("icon.walletPathGram", "Wallet_PathGram"), ("icon.statusStarParticle", "particle")]),
            (.palette(\.text), [("icon.modalClose", "Icon_Pip_Close"), ("icon.navigationBack", "Icon_NavigationBack"), ("icon.menuMore", "Icon_Menu_More"), ("icon.menuSelected", "Icon_Menu_Selected"), ("icon.videoCaptions", "menu_captions")]),
            (.fixed(.white), [("icon.videoSettings", "Icon_VideoSettings"), ("icon.secretTimer", "Icon_SecretTimer")]),
            (.palette(\.revealAction_accent_foreground), [("icon.newsInteresting", "NewsInteresting"), ("icon.newsExpanded", "NewsExpanded"), ("icon.newsCompact", "NewsCompact")]),
            (.alpha(\.text, 0.5), [("icon.walletPathUser", "Wallet_PathUser"), ("icon.walletPathGift", "Wallet_PathGift"), ("icon.walletPathSettings", "Wallet_PathSettings")]),
            (.fixed(PlatformColor(rgb: 0x087cff)), [("icon.walletReceiveCopy", "Wallet_ReceiveCopy"), ("icon.walletReceiveBuy", "Wallet_ButtonBuy")]),
        ]
        for (tint, entries) in namedGroups { for (name, asset) in entries { table[name] = .namedAsset(asset, tint) } }
        let namedAssets: [(String, String, Tint)] = [
            ("icon.chatListSearchAddPeer", "Icon_SearchFilter_AddPeer", .palette(\.grayIcon)), ("icon.chatListSearchAddPeerActive", "Icon_SearchFilter_AddPeer", .palette(\.underSelectedColor)), ("icon.fragmentAds", "Icon_Fragment_Ads", .palette(\.accent)),
            ("icon.fragmentTonPayment", "Icon_Fragment_TonPayment", .palette(\.accent)), ("icon.starsWithdrawLock", "Icon_Fragment_Lock", .palette(\.underSelectedColor)),
            ("icon.fragmentAdsLock", "Icon_Fragment_Lock", .palette(\.accent)), ("icon.fragmentWithdrawLock", "Icon_Fragment_Lock", .palette(\.underSelectedColor)),
            ("icon.fragmentSplitRevenue", "Icon_Fragment_SplitRevenue", .palette(\.accent)), ("icon.fragmentAdsRevenue", "Icon_Fragment_SplitRevenue", .palette(\.accent)),
            ("icon.fragmentMonetization", "Icon_Fragment_Monetization", .palette(\.underSelectedColor)),
            ("icon.appUpdate.white", "Icon_AppUpdate", .fixed(PlatformColor(0xffffff))), ("icon.appUpdate.black", "Icon_AppUpdate", .fixed(PlatformColor(0x000000))),
        ]
        for (name, asset, tint) in namedAssets { table[name] = .namedAsset(asset, tint) }
        let walletAssets: [(String, Tint)] = [
            ("Wallet_TransactionArrow", .none), ("Wallet_TransactionGram", .none), ("Wallet_TransactionGramHighlight", .none), ("Wallet_AccountProtection", .none),
            ("Wallet_MoveToGifts", .none), ("Wallet_Ton", .none), ("Wallet_TransactionUsdt", .none), ("Wallet_TransactionCollectible", .none),
            ("Wallet_TransactionGram.gray", .palette(\.grayText)), ("Wallet_TransactionUsdt.gray", .palette(\.grayText)), ("Wallet_TransactionCollectible.gray", .palette(\.grayText)),
            ("Wallet_TransactionGram.red", .palette(\.redUI)), ("Wallet_TransactionUsdt.red", .palette(\.redUI)), ("Wallet_TransactionCollectible.red", .palette(\.redUI)),
            ("Wallet_TransactionCollectible.green", .palette(\.greenUI)), ("Wallet_TransactionCollectible.text", .palette(\.text)), ("Wallet_TransactionCollectibleLarge.gray", .palette(\.grayText)),
            ("Wallet_TransactionContract.white", .fixed(.white)), ("Wallet_TransactionCard.white", .fixed(.white)), ("Wallet_TransactionWalt.white", .fixed(.white)), ("Icon_SecretTimer.white", .fixed(.white)),
        ]
        for (name, tint) in walletAssets { table["icon." + name] = .namedAsset(String(name.prefix { $0 != "." }), tint) }
        for side in 1...6 { table["diceStake:side:\(side)"] = .namedAsset("dice_\(side)", .none) }
        for brand in ["unknown", "visa", "mastercard", "amex", "diners", "discover", "jcb"] {
            table["icon.paymentCard." + brand] = .namedAsset("stp_card_" + brand, .none)
        }
        for (key, img) in [("privateChats", TelegramThemeImage.iconSettingsNotifyPrivateChats), ("groupChats", .iconSettingsNotifyGroupChats), ("channels", .iconSettingsNotifyChannels), ("stories", .iconSettingsNotifyStories), ("reactions", .iconSettingsNotifyReactions)] {
            table["icon.notify." + key] = .notifySettings(img)
        }
        for index in 2 ... 4 { table["icon.groupCallRecordAvatar\(index)"] = .namedAsset("Icon_GroupCall_Record_Avatar\(index)", .none) }
        table["icon.settingsMoney"] = .namedAsset("Icon_SettingsMoney", .none)
        return table
    }()
}
