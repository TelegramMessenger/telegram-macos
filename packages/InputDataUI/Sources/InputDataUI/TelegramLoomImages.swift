import ColorPalette
import Colors
import Foundation
import FoundationUtils
import LoomApp
import LoomUI
import PlatformServices
import TelegramIconsTheme
import TelegramTheme

public enum TelegramLoomImages {
    private static let themePrefix = "theme:"
    private static let grayPrefix = "gray:"

    public enum Spec {
        case icon(TelegramIconsTheme.Key), uprightIcon(TelegramIconsTheme.Key)
        case highlightIcon(TelegramIconsTheme.Key, KeyPath<ColorPalette, PlatformColor>), dimIcon(TelegramIconsTheme.Key), darkOrTextIcon(TelegramIconsTheme.Key)
        case themed(String), zoomedImage(TelegramThemeImage, CGFloat), namedAsset(String, (ColorPalette) -> PlatformColor), notifySettings(TelegramThemeImage), made((ColorPalette) -> LoomPixelImage?)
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
        themeImage(.iconGeneralNext).precomposed(colors.grayText.withAlphaComponent(0.5))
    }

    public static func resolver(_ presentation: TelegramPresentationTheme, host: Host) -> (String) -> LoomPixelImage? {
        let colors = presentation.colors, imageScale = System.backingScale, icons = presentation.icons.atScale(imageScale)
        var fallbacks: [String: () -> LoomPixelImage?] = [:], cache: [String: LoomPixelImage] = [:]
        lazy var named = colors.documentColors
        for source in host.fallbacks(presentation, icons) { fallbacks.merge(source) { $1 } }
        func icon(_ key: TelegramIconsTheme.Key) -> LoomPixelImage { upsideDown.contains(key) ? flipped(icons[key]) : icons[key] }
        func resolve(_ name: String) -> LoomPixelImage? {
            if let hit = cache[name] { return hit }
            let resolved: LoomPixelImage?
            if let spec = host.specs[name] ?? specs[name] {
                switch spec {
                case let .icon(key): resolved = icon(key)
                case let .uprightIcon(key): resolved = flipped(icons[key])
                case let .highlightIcon(key, path): resolved = LoomImageTransform.tinted(icons[key], color: colors[keyPath: path].cgColor, space: deviceColorSpace)
                case let .dimIcon(key): resolved = LoomImage(icons[key]).precomposed(PlatformColor.white.withAlphaComponent(0.7), scale: imageScale)
                case let .darkOrTextIcon(key): resolved = colors.isDark ? icons[key] : LoomImage(icons[key]).precomposed(colors.text, scale: imageScale)
                case let .themed(name): resolved = themed(name, colors: named, scale: imageScale)
                case let .zoomedImage(image, zoom): resolved = themeImage(image).precomposed(scale: imageScale, zoom: zoom)
                case let .namedAsset(asset, tint): resolved = TelegramVectorIcons.named(asset)?.precomposed(tint(colors), scale: imageScale)
                case let .notifySettings(image):
                    let generated = generateSettingsIcon(themeImage(image).precomposed(flipVertical: true, scale: imageScale), scale: imageScale)
                    resolved = flipped(colors.parent.isMonochrome ? monochromeIcon(generated) : generated)
                case let .made(make): resolved = make(colors)
                }
            } else if name.hasPrefix(themePrefix) {
                resolved = themed(String(name.dropFirst(themePrefix.count)), colors: named, scale: imageScale)
            } else if name.hasPrefix(grayPrefix) {
                resolved = resolve(String(name.dropFirst(grayPrefix.count))).map(monochromeIcon)
            } else if let custom = host.custom(name, presentation) {
                resolved = custom
            } else if let fallback = fallbacks[name] {
                return fallback()
            } else if name.hasPrefix("icon."), let key = keys[plain(String(name.dropFirst(5)))] {
                resolved = icon(key)
            } else { return host.symbol(name, colors) }
            if let resolved { cache[name] = resolved }
            return resolved
        }
        return resolve
    }

    private static func themed(_ name: String, colors: [String: PlatformColor], scale: CGFloat) -> LoomPixelImage? {
        let parts = name.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        guard let asset = parts.first, !asset.isEmpty else { return nil }
        guard let image = TelegramThemeImage(rawValue: asset).map(themeImage) ?? TelegramVectorIcons.named(asset) else { return nil }
        guard parts.count > 1 else { return image.precomposed(scale: scale) }
        guard var tint = colors[parts[1]] ?? (parts[1].hasPrefix("#") ? PlatformColor(hexString: parts[1]) : nil) else { return nil }
        if parts.count == 3 {
            guard let alpha = Double(parts[2]), alpha >= 0, alpha <= 1 else { return nil }
            tint = tint.withAlphaComponent(CGFloat(alpha))
        }
        return image.precomposed(tint, scale: scale)
    }

    private static let keys = Dictionary(TelegramIconsTheme.Key.allCases.map { (plain("\($0)"), $0) }, uniquingKeysWith: { first, _ in first })
    private static func plain(_ name: String) -> String { String(decoding: name.utf8.filter { $0 != 0x5F && $0 != 0x2E }, as: UTF8.self).lowercased() }

    private static let upsideDown: Set<TelegramIconsTheme.Key> = [
        .contact_set_photo, .settingsNotifications, .create_new_message_general, .chat_filter_add, .notification_sound_add, .settingsSecurity, .settingsStorage, .settingsLanguage,
        .settingsAppearance, .settingsStickers, .settingsProfile, .settingsProxy, .settingsAskQuestion, .settingsFaq, .logoutOptionAddAccount, .logoutOptionSetPasscode, .logoutOptionClearCache,
        .logoutOptionChangePhoneNumber, .logoutOptionContactSupport, .pinnedImage, .stickersAddFeatured, .installed_stickers_suggest, .installed_stickers_loop, .installed_stickers_trending,
        .installed_stickers_archive, .installed_stickers_custom_emoji, .installed_stickers_dynamic_order, .destruct_clear_history, .proxyAddProxy, .general_delete, .peerInfoAddMember,
        .profile_removed, .chatSearchUp, .chatSearchUpDisabled, .chatSearchDown, .settingsGeneral, .settingsStories, .settingsSessions, .settingsPassport, .settingsBusiness, .settingsWallet,
        .settingsFilters, .settingsUpdate, .settingsGeneralActive, .settingsStoriesActive, .settingsProxyActive, .settingsStickersActive, .settingsNotificationsActive, .settingsLanguageActive,
        .settingsAppearanceActive, .settingsSecurityActive, .settingsStorageActive, .settingsSessionsActive, .settingsPassportActive, .settingsBusinessActive, .settingsWalletActive,
        .settingsFaqActive, .settingsAskQuestionActive, .settingsFiltersActive, .settingsUpdateActive, .settingsPremium, .settingsStars, .account_set_status, .account_change_status,
        .account_settings_set_password, .account_add_account, .callOutgoing, .group_invite_via_link, .folder_invite_link, .folder_invite_link_revoked, .privacySettings_twoStep,
        .privacySettings_passcode, .privacySettings_blocked, .privacy_settings_autodelete,
    ]

    private static let otherNames: [(String, TelegramIconsTheme.Key)] = [
        ("chatListMuted", .dialogMuteImage), ("statisticsShares", .channel_stats_shares), ("emojiPredictionDisable", .disableEmojiPrediction), ("chatNavigation.scroller", .chatScrollUp),
        ("chatNavigation.mentions", .chatMention), ("chatNavigation.reactions", .chat_reactions_badge), ("chatNavigation.pollVotes", .chat_poll_votes_badge), ("settingsQrCode", .wallet_qr),
        ("widgetAppearance.system", .empty_chat_system), ("widgetAppearance.system.active", .empty_chat_system_active), ("widgetAppearance.dark", .empty_chat_dark),
        ("widgetAppearance.dark.active", .empty_chat_dark_active), ("widgetAppearance.light", .empty_chat_light), ("widgetAppearance.light.active", .empty_chat_light_active),
        ("widgetStickers.none", .empty_chat_stickers_none), ("widgetStickers.none.active", .empty_chat_stickers_none_active), ("widgetStickers.mysets", .empty_chat_stickers_mysets),
        ("widgetStickers.mysets.active", .empty_chat_stickers_mysets_active), ("widgetStickers.allsets", .empty_chat_stickers_allsets),
        ("widgetStickers.allsets.active", .empty_chat_stickers_allsets_active), ("boostPerk.story", .channel_feature_stories), ("boostPerk.reaction", .channel_feature_reaction),
        ("boostPerk.nameColor", .channel_feature_name_color), ("boostPerk.profileColor", .channel_feature_cover_color), ("boostPerk.profileIcon", .channel_feature_cover_icon),
        ("boostPerk.linkColor", .channel_feature_link_color), ("boostPerk.linkIcon", .channel_feature_link_icon), ("boostPerk.emojiStatus", .channel_feature_status),
        ("boostPerk.wallpaper", .channel_feature_background), ("boostPerk.customWallpaper", .channel_feature_background_photo), ("boostPerk.audioTranscription", .channel_feature_voice_to_text),
        ("boostPerk.emojiPack", .channel_feature_emoji_pack), ("boostPerk.noAds", .channel_feature_no_ads), ("boostPerk.autoTranslation", .channel_feature_autotranslate),
        ("chatListContactsAdd", .contactsNewContact), ("chatListBack", .chatNavigationBack), ("chatListProxyOff", .proxyEnable), ("chatListProxyOnline", .proxyEnabled),
        ("chatListProxyConnecting", .proxyState), ("statisticsReactions", .channel_stats_likes), ("emptyChat", .chatEmpty), ("newsFeedbackDislike", .msg_emoji_dislike),
        ("newsThumbPlay", .chat_list_thumb_play), ("affiliateNext", .generalNext), ("storySearchLivePhoto", .livePhotoBadge), ("peerMediaEmpty", .mediaEmptyShared), ("storySearchPin", .locationPin),
        ("premiumGiftingPerkNext", .premium_boarding_feature_next), ("starReactionAnonymous", .chat_hidden_author), ("starsPurchaseSubscription", .avatar_star_badge_large_gray),
        ("avatarStarBadgeLarge", .avatar_star_badge_large_gray), ("peerVerified", .verifyDialog), ("peerVerifiedActive", .verifyDialogActive), ("peerScam", .scam), ("peerScamActive", .scamActive),
        ("peerFake", .fake), ("peerFakeActive", .fakeActive), ("storyViewers.view", .story_view_read), ("audioPlaceholder", .playerMusicPlaceholder), ("audioPlay", .chatMusicPlay),
        ("audioPause", .chatMusicPause), ("stickerPanelClear", .wallpaper_color_close), ("shareModalClose", .modalClose), ("callBarMuted", .callInlineMuted), ("callBarUnmuted", .callInlineUnmuted),
        ("callBarEnd", .callInlineDecline), ("settingsPrivacy", .settingsSecurity), ("chatListPinned", .pinnedImage), ("clearChatHistory", .destruct_clear_history),
        ("settingsPrivacyActive", .settingsSecurityActive), ("quickSwitcherAddAccount", .account_add_account), ("folderShareCreate", .group_invite_via_link), ("folderShareLink", .folder_invite_link),
        ("folderShareRevokedLink", .folder_invite_link_revoked), ("privacy.twoStep", .privacySettings_twoStep), ("privacy.passcode", .privacySettings_passcode),
        ("privacy.blocked", .privacySettings_blocked), ("privacy.autoDelete", .privacy_settings_autodelete),
    ]

    public static var names: [String] { Array(specs.keys) + TelegramIconsTheme.Key.allCases.map { "icon.\($0)" } }

    private static let specs: [String: Spec] = {
        var table: [String: Spec] = [
            "check": .made { generateCheckSelected(foregroundColor: $0.accent, backgroundColor: $0.underSelectedColor) },
            "icon.headerNext": .uprightIcon(.generalNext), "icon.messagePriceStar": .zoomedImage(.iconStarCurrency, 0.75),
        ]
        for (name, key) in otherNames { table["icon." + name] = .icon(key) }
        for (name, key, path) in [("icon.chatListComposeOptions", TelegramIconsTheme.Key.chatActions, \ColorPalette.accent), ("icon.authProxyEnable", TelegramIconsTheme.Key.proxyEnable, \ColorPalette.text), ("icon.authProxyEnabled", TelegramIconsTheme.Key.proxyEnabled, \ColorPalette.text), ("icon.authProxyState", TelegramIconsTheme.Key.proxyState, \ColorPalette.text), ("icon.chatEntertainment.hover", TelegramIconsTheme.Key.chatEntertainment, \ColorPalette.accent), ("icon.chatEntertainmentSticker.hover", TelegramIconsTheme.Key.chatEntertainmentSticker, \ColorPalette.accent)] { table[name] = .highlightIcon(key, path) }
        for (name, key) in [("icon.galleryShare", TelegramIconsTheme.Key.galleryShare), ("icon.galleryMore", TelegramIconsTheme.Key.galleryMore), ("icon.galleryZoomIn", TelegramIconsTheme.Key.galleryZoomIn), ("icon.galleryZoomOut", TelegramIconsTheme.Key.galleryZoomOut), ("icon.galleryRotate", TelegramIconsTheme.Key.galleryRotate), ("icon.galleryFastSave", TelegramIconsTheme.Key.galleryFastSave)] { table[name] = .icon(key); table[name + "Dim"] = .dimIcon(key) }
        let darkOrText: [(String, TelegramIconsTheme.Key)] = [
            ("icon.gifPanelRecent", .gif_recent), ("icon.gifPanelRecentActive", .gif_recent_active), ("icon.gifPanelTrending", .gif_trending), ("icon.gifPanelTrendingActive", .gif_trending_active),
            ("icon.stickerPanelFavorite", .stickers_favorite), ("icon.stickerPanelFavoriteActive", .stickers_favorite_active), ("icon.stickerPanelRecent", .emojiRecentTab), ("icon.stickerPanelRecentActive", .emojiRecentTabActive),
            ("icon.stickerPanelFeatured", .stickers_add_featured), ("icon.stickerPanelFeaturedUnread", .stickers_add_featured_unread),
        ]
        for (name, key) in darkOrText { table[name] = .darkOrTextIcon(key) }
        let pictures = [
            ("icon.statusPremium", "Icon_Peer_Premium"), ("icon.statusPremiumLarge", "Icon_Premium_StickerPack"), ("icon.starCurrency", "Icon_Star_Currency"),
            ("icon.liteMode.video", "Icon_LiteMode_Videos"), ("icon.liteMode.gif", "Icon_LiteMode_Gifs"), ("icon.liteMode.stickers", "Icon_LiteMode_Stickers"),
            ("icon.liteMode.emoji", "Icon_LiteMode_Emoji"), ("icon.liteMode.emoji_effects", "Icon_LiteMode_Emoji_Effects"), ("icon.liteMode.animations", "Icon_LiteMode_Effects"),
            ("icon.liteMode.blur", "Icon_LiteMode_Blur"), ("icon.liteMode.menu_animations", "Icon_LiteMode_Menu"), ("icon.dataStorageUsage", "Icon_StorageUsage"),
            ("icon.dataNetworkUsage", "Icon_NetworkUsage"), ("icon.instantViewFavicon", "Icon_InstantView_Favicon:darkGrayText"), ("icon.peerCheck", "Icon_UsernameAvailability:accent"),
            ("icon.auctionTopBidders", "Icon_Auction_Info_Option1:accent"), ("icon.auctionBidCarryover", "Icon_Auction_Info_Option2:accent"),
            ("icon.auctionMissedBidders", "Icon_Auction_Info_Option3:accent"), ("icon.monoforumAll", "Icon_Sidebar_AllChats:white"), ("icon.monoforumNew", "Icon_NewThread_Small:white"),
            ("icon.mediaSensitive", "Icon_Media_SensitiveContent:white"), ("icon.searchField", "Icon_SearchField:grayIcon"), ("icon.searchClear", "Icon_SearchClear:grayIcon"),
            ("icon.premiumLock", "Icon_Premium_Lock:accentText"), ("icon.storyViewers.repost", "Icon_StoryRepostFrom:green"), ("icon.storyViewers.forward", "Icon_Story_Forwarded:green"),
            ("icon.menuLock", "Icon_EmojiLock:secondary:0.75"), ("icon.walletTon", "Wallet_Ton"), ("icon.quote", "Icon_Quote"), ("icon.copyCode", "Icon_CopyCode"),
            ("icon.walletTransactionGram", "Wallet_TransactionGram"), ("icon.statusStarParticle", "particle"), ("icon.boostLightning", "Icon_Boost_Lighting"),
            ("icon.modalClose", "Icon_Pip_Close:text"), ("icon.navigationBack", "Icon_NavigationBack:text"), ("icon.menuMore", "Icon_Menu_More:text"),
            ("icon.menuSelected", "Icon_Menu_Selected:text"), ("icon.secretTimer", "Icon_SecretTimer:white"), ("icon.walletReceiveBuy", "Wallet_ButtonBuy:#087cff"),
            ("icon.Wallet_TransactionArrow", "Wallet_TransactionArrow"), ("icon.Wallet_TransactionGram", "Wallet_TransactionGram"),
            ("icon.Wallet_TransactionGramHighlight", "Wallet_TransactionGramHighlight"), ("icon.Wallet_AccountProtection", "Wallet_AccountProtection"),
            ("icon.Wallet_MoveToGifts", "Wallet_MoveToGifts"), ("icon.Wallet_Ton", "Wallet_Ton"), ("icon.Wallet_TransactionUsdt", "Wallet_TransactionUsdt"),
            ("icon.Wallet_TransactionCollectible", "Wallet_TransactionCollectible"), ("icon.Wallet_TransactionGram.gray", "Wallet_TransactionGram:secondary"),
            ("icon.Wallet_TransactionUsdt.gray", "Wallet_TransactionUsdt:secondary"), ("icon.Wallet_TransactionCollectible.gray", "Wallet_TransactionCollectible:secondary"),
            ("icon.Wallet_TransactionGram.red", "Wallet_TransactionGram:redUI"), ("icon.Wallet_TransactionUsdt.red", "Wallet_TransactionUsdt:redUI"),
            ("icon.Wallet_TransactionCollectible.red", "Wallet_TransactionCollectible:redUI"), ("icon.Wallet_TransactionCollectible.green", "Wallet_TransactionCollectible:green"),
            ("icon.Wallet_TransactionCollectible.text", "Wallet_TransactionCollectible:text"), ("icon.Wallet_TransactionCollectibleLarge.gray", "Wallet_TransactionCollectibleLarge:secondary"),
            ("icon.Wallet_TransactionContract.white", "Wallet_TransactionContract:white"), ("icon.Wallet_TransactionCard.white", "Wallet_TransactionCard:white"),
            ("icon.Wallet_TransactionWalt.white", "Wallet_TransactionWalt:white"), ("icon.Icon_SecretTimer.white", "Icon_SecretTimer:white"),
        ]
        for (name, picture) in pictures { table[name] = .themed(picture) }
        for (name, asset) in [("icon.newsInteresting", "NewsInteresting"), ("icon.newsExpanded", "NewsExpanded"), ("icon.newsCompact", "NewsCompact")] { table[name] = .namedAsset(asset, \.revealAction_accent_foreground) }
        for side in 1...6 { table["diceStake:side:\(side)"] = .themed("dice_\(side)") }
        for brand in ["unknown", "visa", "mastercard", "amex", "diners", "discover", "jcb"] {
            table["icon.paymentCard." + brand] = .themed("stp_card_" + brand)
        }
        for (key, img) in [("privateChats", TelegramThemeImage.iconSettingsNotifyPrivateChats), ("groupChats", .iconSettingsNotifyGroupChats), ("channels", .iconSettingsNotifyChannels), ("stories", .iconSettingsNotifyStories), ("reactions", .iconSettingsNotifyReactions)] {
            table["icon.notify." + key] = .notifySettings(img)
        }
        for index in 2 ... 4 { table["icon.groupCallRecordAvatar\(index)"] = .themed("Icon_GroupCall_Record_Avatar\(index)") }
        if #unavailable(macOS 11.0) {
            table["symbol:pin.fill:12:gray"] = table["icon.chatListPinned"]
            table["symbol:bell.slash.fill:11:gray"] = table["icon.chatListMuted"]
        }
        return table
    }()
}
