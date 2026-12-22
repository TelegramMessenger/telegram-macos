import Cocoa
import Svg
import LoomAppKit; import Colors; import ColorEquality; import FoundationUtils
import TelegramCore
import InAppSettings
import SwiftSignalKit
import Postbox
import TelegramIconsTheme
import ColorPalette
import ThemeSettings
import LoomUI
import ThemeInk

private func themeAssetImage(_ name: String) -> NSImage? {
    #if SHARE
    return LoomImageNames.named(name)
    #else
    return TelegramVectorIcons.named(name)
    #endif
}

private func generateAvatarStarBadge(color: NSColor, large: Bool = false) -> CGImage {
    let star = (large ? TelegramThemeHooks.shared.image(.iconStarCurrencyBigSize) : TelegramThemeHooks.shared.image(.iconStarCurrency)).precomposed()
    let outline = (large ? TelegramThemeHooks.shared.image(.iconStarOutlineBigSize) : TelegramThemeHooks.shared.image(.iconStarOutline)).precomposed()
    let size = outline.backingSize
    return renderThemeArtwork(size, [.mask(outline), .fill(color.cgColor), .image(star, size.bounds.focus(star.backingSize))])
}

public func generateLiveStreamBadge(fontSize: CGFloat = .small, outerColor: NSColor? = nil) -> CGImage {
    let colors = theme.colors
    var palette = colors.isDark ? LoomTheme.dark : .light
    palette.colors["accent"] = colors.accent.cgColor
    palette.colors["accentText"] = colors.underSelectedColor.cgColor
    palette.colors["badgeFill"] = NSColor(rgb: 0xFF3777).cgColor
    palette.colors["badgeRim"] = outerColor?.cgColor
    return ThemeInk.badge.image(state: ["kind": .string("live"), "fontSize": .double(fontSize), "rim": .bool(outerColor != nil),
                                        "monochrome": .bool(colors.parent.isMonochrome)],
                                theme: palette, scale: System.backingScale, space: deviceColorSpace)
}

private func generateGradientBubble(_ colors: [NSColor]) -> CGImage {
    var colors = colors
    if !System.supportsTransparentFontDrawing {
        let blended = colors.reduce(colors.first!) { $0.blended(withFraction: 0.5, of: $1)! }
        colors = Array(repeating: blended, count: colors.count)
    }
    let size = CGSize(width: 32, height: 32)
    if colors.count > 2 {
        return LoomWallpaperGradient.preview(size: size, colors: colors, flipVertical: true)
    }
    if colors.count == 2 {
        let gradient = CGGradient(colorsSpace: deviceColorSpace, colors: colors.map(\.cgColor) as CFArray, locations: nil)!
        return renderThemeArtwork(size, [.gradient(gradient, cornerRadius: nil, ellipseClip: false, horizontal: false)], rotated: true, scale: 1)
    }
    return renderThemeArtwork(size, colors.map { .fill($0.cgColor) }, scale: 1)
}

enum ThemeGlyph {
    private static func template(_ width: Int, height: Int? = nil, _ artwork: StaticString) -> NSImage {
        let height = height ?? width
        let source = #"<svg xmlns='http://www.w3.org/2000/svg' width="\#(width * 2)" height="\#(height * 2)" viewBox="0 0 \#(width) \#(height)">\#(artwork)</svg>"#
        let data = Data(source.utf8)
        let mask = NSImage(data: data)?._cgImage ?? drawSvgImageNano(data, CGSize(width: width * 2, height: height * 2), nil)!._cgImage!
        return NSImage(cgImage: mask, size: CGSize(width: width, height: height))
    }

    static let checkerboard = checkerboardTile(scale: 1)
    static let retinaCheckerboard = checkerboardTile(scale: 2)

    private static func checkerboardTile(scale: Int) -> CGImage {
        let side = 20 * scale
        let source = ##"<svg xmlns='http://www.w3.org/2000/svg' width="\##(side)" height="\##(side)" viewBox="0 0 20 20"><rect width="20" height="20" fill="#fdfdfd"/><path fill="#cbcbcb" d="M0 10h10v10H0z M10 0h10v10H10z"/></svg>"##
        let size = CGSize(width: 20, height: 20)
        if let tile = NSImage(data: Data(source.utf8))?._cgImage, tile.width == side, tile.height == side {
            return tile
        }
        let mask = #"<svg xmlns='http://www.w3.org/2000/svg' width="20" height="20"><path d="M0 0h10v10H0z M10 10h10v10H10z"/></svg>"#
        return drawSvgImage(Data(mask.utf8), size, NSColor(0xfdfdfd), NSColor(0xcbcbcb), CGFloat(scale), true)!._cgImage!
    }

    static let pinTip = template(12, height: 10, #"<path d="M0 0H12L6 10z"/>"#)
    static let todo = template(19, #"<circle cx="10" cy="10" r="3"/>"#)
    static let pollOutline = template(19, #"<rect x="1" y="1" width="17" height="17" rx="4" fill="none" stroke="black"/>"#)
    static let pause = template(11, #"<path d="M2 1h2v10H2z M6 1h2v10H6z"/>"#)
    static let clockHand = template(10, #"<rect x="4.5" y="4.5" width="4" height="1"/>"#)
    static let scroll = template(38, #"<path d="M9.5 16l9 9 9-9" fill="none" stroke="black"/>"#)
    static let play = template(40, #"<path d="M14 10v20l15-10z"/>"#)
}

private enum PollMark {
    case circle, incorrect, square
}

private func generatePollIcon(_ mark: PollMark, background: NSColor) -> CGImage {
    let image = TelegramThemeHooks.shared.image(mark == .incorrect ? .iconPollSelectedIncorrect : .iconPollSelected).cgImage(forProposedRect: nil, context: nil, hints: nil)!
    let size = NSMakeSize(19, 19)
    let white = NSColor(0xffffff)
    let square = mark == .square
    var layers: [ThemeArtworkLayer] = [.clip(square ? #"<rect width="19" height="19" rx="5"/>"# : #"<rect width="19" height="19" rx="9.5"/>"#)]
    if background != white {
        layers.append(.shape(square ? #"<rect width="19" height="19"/>"# : #"<circle cx="9.5" cy="9.5" r="9.5"/>"#, white, copy: true))
    }
    layers.append(.shape(square ? #"<rect x="1" y="1" width="17" height="17" rx="4"/>"# : #"<circle cx="9.5" cy="9.5" r="8.5"/>"#, background, copy: true))
    layers.append(background == white ? .imageCutout(image, size.bounds) : .image(image, size.bounds.focus(image.backingSize)))
    return renderThemeArtwork(size, layers)
}

private func generateSecretThumb(_ image: CGImage, small: Bool = false) -> CGImage {
    let size = small ? NSMakeSize(floor(image.size.width * 0.7), floor(image.size.height * 0.7)) : image.size
    return renderThemeArtwork(size, [.mask(image), .blend(.difference), .fill(.white), .image(image, size.bounds)], scale: 1)
}

public func avatarBackdropImage(size: CGSize, letters: [String], colors: (top: NSColor, bottom: NSColor), scale: CGFloat) -> CGImage? {
    var palette = LoomTheme.light
    palette.colors["avatarTop"] = colors.top.cgColor
    palette.colors["avatarBottom"] = colors.bottom.cgColor
    return ThemeInk.avatar.renderIfPossible(state: [
        "letters": .list(letters.map { .string($0) }), "width": .double(size.width), "height": .double(size.height), "backing": .double(scale)
    ], theme: palette, size: size) { $0.renderedImage(scale: scale, colorSpace: deviceColorSpace) }
}

private func textBadge(_ label: String, kind: String, foreground: NSColor, background: NSColor) -> CGImage {
    var palette = LoomTheme.light
    palette.colors["badgeInk"] = foreground.cgColor
    palette.colors["badgeFill"] = background.cgColor
    return ThemeInk.badge.image(state: ["kind": .string(kind), "label": .string(label)], theme: palette, scale: System.backingScale, space: deviceColorSpace)
}

public func generateTextIcon_NewBadge(bgColor: NSColor, textColor: NSColor) -> CGImage {
    textBadge(L.badge.new, kind: "new", foreground: textColor, background: bgColor)
}

private func generateScamIconReversed(foregroundColor: NSColor, backgroundColor: NSColor) -> CGImage {
    textBadge(L.mark.scam, kind: "warning", foreground: foregroundColor, background: backgroundColor)
}

private func generateFakeIconReversed(foregroundColor: NSColor, backgroundColor: NSColor) -> CGImage {
    textBadge(L.mark.fake, kind: "warning", foreground: foregroundColor, background: backgroundColor)
}

private func generateLocationMapPinIcon(_ background: NSColor, foreground: NSColor) -> CGImage {
    let scale = System.backingScale
    let icon = TelegramThemeHooks.shared.image(.iconLocationPin).precomposed(foreground)
    let iconRect = NSMakeRect(floorToScreenPixels(scale, (40 - icon.backingSize.width) / 2), floorToScreenPixels(scale, (46 - icon.backingSize.height) / 2) + 3, icon.backingSize.width, icon.backingSize.height)
    let tip = ThemeGlyph.pinTip.precomposed(background)
    let tipRect = NSMakeRect(floorToScreenPixels(scale, (40 - tip.backingSize.width) / 2), 0, tip.backingSize.width, tip.backingSize.height)
    return renderThemeArtwork(NSMakeSize(40, 46), [.shape(#"<circle cx="20" cy="20" r="20"/>"#, background), .image(icon, iconRect), .image(tip, tipRect)])
}

private func deleteItemIcon(_ color: NSColor, _ foreground: NSColor) -> CGImage {
    renderThemeArtwork(NSMakeSize(24, 24), [.shape(#"<circle cx="12" cy="12" r="12"/>"#, color), .shape(#"<path d="M6 11h12v2H6z"/>"#, foreground)])
}

public func generateSendingFrame(_ color: NSColor) -> CGImage {
    generateShapeImage(NSMakeSize(12, 12), fill: .strokedCircle(color))
}

public func generateClockMinImage(_ color: NSColor) -> CGImage {
    ThemeGlyph.clockHand.precomposed(color)
}

private enum IconTint {
    case none, fixed(NSColor), palette(KeyPath<ColorPalette, NSColor>)
    case alpha(KeyPath<ColorPalette, NSColor>, CGFloat), darkerGrayIcon, selectedBadgeBg

    func resolve(_ p: ColorPalette) -> NSColor? {
        switch self {
        case .none: return nil
        case let .fixed(color): return color
        case let .palette(path): return p[keyPath: path]
        case let .alpha(path, alpha): return p[keyPath: path].withAlphaComponent(alpha)
        case .darkerGrayIcon: return p.grayIcon.darker()
        case .selectedBadgeBg: return p.hasSubtleListSelection ? p.badge : p.underSelectedColor
        }
    }
}

private enum IconRecipe {
    case asset(TelegramThemeImage, IconTint, flipV: Bool = false, flipH: Bool = false, zoom: CGFloat = 1.0)
    case settings(TelegramThemeImage), settingsActive(TelegramThemeImage), profile(TelegramThemeImage)
    case poll(PollMark, KeyPath<ColorPalette, NSColor>), pollSquareUnselected(KeyPath<ColorPalette, NSColor>)
    case scroller(TelegramThemeImage, IconTint), sendingFrame(IconTint), sendingClock(IconTint)
    case todoSelection(KeyPath<ColorPalette, NSColor>), todoSelected(KeyPath<ColorPalette, NSColor>), custom((ColorPalette) -> CGImage)

    func warmShapeMasks(scale: CGFloat) {
        guard case let .profile(image) = self else { return }
        warmThemeShapeMasks(.circle(.black, inset: 2), size: TelegramThemeHooks.shared.image(image).size, scale: scale)
    }

    func render(_ palette: ColorPalette, role: PaletteColor?, scale: CGFloat, replacement: NSImage? = nil) -> CGImage {
        let hooks = TelegramThemeHooks.shared
        switch self {
        case let .asset(image, tint, flipV, flipH, zoom):
            return (replacement ?? hooks.image(image)).precomposed(role.map { palette[$0] } ?? tint.resolve(palette), flipVertical: flipV, flipHorizontal: flipH, scale: scale, zoom: zoom)
        case let .settings(image):
            if let replacement {
                return replacement.precomposed(role.map { palette[$0] } ?? palette.text, flipVertical: true)
            }
            let icon = generateSettingsIcon(hooks.image(image).precomposed(flipVertical: true))
            return palette.parent.isMonochrome ? monochromeIcon(icon) : icon
        case let .settingsActive(image):
            return generateSettingsIcon(hooks.image(image).precomposed(palette.underSelectedColor, flipVertical: true), background: palette.accentSelect)
        case let .profile(image):
            let mask = hooks.image(image).precomposed(palette.accentIcon)
            return generateShapeImage(mask.backingSize, fill: .circle(palette.accent, inset: 2, cutout: mask))
        case let .poll(mark, color): return generatePollIcon(mark, background: palette[keyPath: color])
        case let .pollSquareUnselected(color): return ThemeGlyph.pollOutline.precomposed(palette[keyPath: color].withAlphaComponent(0.35))
        case let .scroller(image, tint): return generateShapeImage(NSMakeSize(38, 38), icon: hooks.image(image).precomposed(tint.resolve(palette)!), placement: .pixelCentered)
        case let .sendingFrame(tint): return generateSendingFrame(tint.resolve(palette)!)
        case let .sendingClock(tint): return generateClockMinImage(tint.resolve(palette)!)
        case let .todoSelection(color): return ThemeGlyph.todo.precomposed(palette[keyPath: color])
        case let .todoSelected(color): return generateShapeImage(NSMakeSize(19, 19), icon: hooks.image(.iconTodoOtherCheck).precomposed(palette[keyPath: color]))
        case let .custom(make): return make(palette)
        }
    }
}

private let themeIconRecipes: [IconRecipe] = {
    typealias Key = TelegramIconsTheme.Key
    var map: [Key: IconRecipe] = [:]
    let assetGroups: [(IconTint, Bool, [(Key, TelegramThemeImage)])] = [
        (.palette(\.accentIcon), false, [
            (.composeNewChat, .iconNewMessage), (.contactsNewContact, .iconNewContact), (.chatReadMarkOutBubble1, .iconMessageCheckMark1), (.chatReadMarkOutBubble2, .iconMessageCheckmark2),
            (.chatNavigationBack, .iconChatNavigationBack), (.chatSearchUp, .iconSearchArrow), (.chatSendMessage, .iconSendMessage), (.chatActiveReplyMarkup, .iconReplyMarkupButton),
            (.generalSelect, .iconUsernameAvailability), (.chatVoiceRecording, .iconRecordingVoice), (.chatVideoRecording, .iconRecordVideoMessage), (.chatAttachCamera, .iconAttachCamera),
            (.chatAttachLocation, .iconAttachLocation), (.stickersAddFeatured, .iconGroupInfoAddMember), (.peerMediaDownloadFileStart, .iconMediaDownload), (.calendarBack, .iconNavigationBack),
            (.chatSearchCancel, .iconChatSearchCancel), (.callSettings, .iconCallDeviceSettings), (.chatActionInfo, .iconChatActionInfo), (.dismissPinned, .iconChatSearchCancel),
            (.stickerPackDelete, .iconMessageActionPanelDelete), (.modalShare, .iconShareStickerPack), (.modalClose, .iconChatSearchCancel), (.instantViewShare, .iconShareStickerPack),
            (.instantViewActions, .iconChatActions), (.instantViewActionsActive, .iconChatActionsActive), (.instantViewSafari, .iconInstantViewSafari), (.instantViewBack, .iconInstantViewBack),
            (.generalCheck, .iconCheck), (.previewSenderDeleteFile, .iconPreviewSenderDelete), (.proxyDeleteListItem, .iconMessageActionPanelDelete), (.proxyInfoListItem, .iconDetailedInfo),
            (.proxyConnectedListItem, .iconUsernameAvailability), (.locationMapLocated, .iconMapLocate), (.wallet_qr, .iconWalletQR), (.login_qr_cap, .iconLoginQRCap),
            (.chat_filter_add, .iconFilterAdd), (.chat_filter_bots, .iconFilterBots), (.chat_filter_channels, .iconFilterChannels), (.chat_filter_custom, .iconFilterCustom),
            (.chat_filter_groups, .iconFilterGroups), (.chat_filter_muted, .iconFilterMuted), (.chat_filter_private_chats, .iconFilterPrivateChats), (.chat_filter_unmuted, .iconFilterUnmuted),
            (.chat_filter_unread, .iconFilterUnread), (.chat_filter_non_contacts, .iconFilterNonContacts), (.group_invite_via_link, .iconInviteViaLink), (.tab_contacts_active, .iconTabContacts),
            (.tab_calls_active, .iconTabRecentCalls), (.tab_chats_active, .iconTabChatList), (.tab_settings_active, .iconTabSettings), (.chat_quiz_explanation, .iconQuizExplanation),
            (.chat_goto_message, .iconChatGoMessage), (.chat_pinned_message, .iconChatPinnedMessage), (.appearanceAddPlatformTheme, .iconAppearanceAddTheme),
        ]),
        (.palette(\.grayIcon), false, [
            (.dialogMuteImage, .iconDialogMute), (.chatChannelViewsOutBubble, .iconChannelViews), (.chatSearchUpDisabled, .iconSearchArrow), (.chatRecord, .iconRecordVoice),
            (.mediaEmptyShared, .iconEmptySharedMedia), (.mediaEmptyMusic, .iconEmptySharedMusic), (.mediaEmptyLinks, .iconEmptySharedLinks), (.mediaEmptyFiles, .iconEmptySharedFiles), (.stickersAddedFeatured, .iconUsernameAvailability),
            (.stickersRemove, .iconInlineResultCancel), (.emptySearch, .iconEmptySearchResults), (.calendarBackDisabled, .iconNavigationBack), (.newChatCamera, .iconAttachCamera),
            (.recentDismiss, .iconSearchRemoveRecent), (.groupStickerNotFound, .iconGroupStickerNotFound), (.successModalProgress, .iconProgressWindowCheck), (.proxyNextWaitingListItem, .iconUsernameAvailability),
            (.locationMapLocate, .iconMapLocate), (.disableEmojiPrediction, .iconCallWindowClose), (.wallpaper_color_close, .iconGradientClose), (.wallpaper_color_add, .iconGradientAdd),
            (.tab_contacts, .iconTabContacts), (.tab_calls, .iconTabRecentCalls), (.tab_chats, .iconTabChatList), (.tab_settings, .iconTabSettings),
            (.channel_info_promo, .iconChannelPromoInfo), (.premium_lock_gray, .iconPremiumLock), (.premium_boarding_feature_next, .premiumBoardingFeatureNext), (.premium_emoji_lock, .iconEmojiLock),
            (.general_chevron_down, .iconHorizontalChevron), (.msg_emoji_activities, .msgEmojiActivities), (.msg_emoji_angry, .msgEmojiAngry), (.msg_emoji_bath, .msgEmojiBath),
            (.msg_emoji_busy, .msgEmojiBusy), (.msg_emoji_dislike, .msgEmojiDislike), (.msg_emoji_food, .msgEmojiFood), (.msg_emoji_haha, .msgEmojiHaha),
            (.msg_emoji_heart, .msgEmojiHeart), (.msg_emoji_hi2, .msgEmojiHi2), (.msg_emoji_home, .msgEmojiHome), (.msg_emoji_like, .msgEmojiLike),
            (.msg_emoji_neutral, .msgEmojiNeutral), (.msg_emoji_omg, .msgEmojiOmg), (.msg_emoji_party, .msgEmojiParty), (.msg_emoji_sad, .msgEmojiSad),
            (.msg_emoji_sleep, .msgEmojiSleep), (.msg_emoji_tongue, .msgEmojiTongue), (.msg_emoji_vacation, .msgEmojiVacation), (.msg_emoji_what, .msgEmojiWhat),
            (.msg_emoji_work, .msgEmojiWork), (.msg_emoji_premium, .msgEmojiPremium), (.story_view_read, .iconStoryViewRead), (.story_chatlist_reply, .iconStoryReply),
            (.channel_stats_likes, .iconChannelStatsLikes), (.channel_stats_shares, .iconChannelStatsShares),
        ]),
        (.fixed(.white), false, [
            (.reactions_show_more, .iconReactionsShowMore),
            (.chatReadMarkOverlayBubble1, .iconMessageCheckMark1), (.chatReadMarkOverlayBubble2, .iconMessageCheckmark2), (.chatChannelViewsOverlayBubble, .iconChannelViews), (.callInlineDecline, .iconCallDeclineInline),
            (.callInlineMuted, .iconCallMuteInline), (.callInlineUnmuted, .iconCallUnmutedInline), (.chatOverlaySendRecording, .iconChatOverlayRecordingSend), (.searchSaved, .iconSearchSaved),
            (.archivedChats, .iconArchiveAvatar), (.chatSwiping_delete, .iconChatSwipingDelete), (.chatSwiping_pin, .iconChatSwipingPin), (.galleryPrev, .iconGalleryPrev),
            (.galleryNext, .iconGalleryNext), (.galleryMore, .iconGalleryMore), (.galleryShare, .iconGalleryShare), (.galleryFastSave, .iconGalleryFastSave),
            (.galleryRotate, .iconGalleryRotate), (.galleryZoomIn, .iconGalleryZoomIn), (.galleryZoomOut, .iconGalleryZoomOut), (.videoPlayerPlay, .iconVideoPlayerPlay),
            (.videoPlayerPause, .iconVideoPlayerPause), (.videoPlayerEnterFullScreen, .iconVideoPlayerEnterFullScreen), (.videoPlayerExitFullScreen, .iconVideoPlayerExitFullScreen), (.videoPlayerPIPIn, .iconVideoPlayerPIPIN),
            (.videoPlayerPIPOut, .iconVideoPlayerPIPOUT), (.videoPlayerRewind15Forward, .iconVideoPlayerRewind15Forward), (.videoPlayerRewind15Backward, .iconVideoPlayerRewind15Backward), (.videoPlayerVolume, .iconVideoPlayerVolume),
            (.videoPlayerVolumeOff, .iconVideoPlayerVolumeOff), (.videoPlayerClose, .iconVideoPlayerClose), (.streamingVideoDownload, .iconStreamingDownload), (.videoCompactFetching, .iconVideoCompactFetching),
            (.compactStreamingFetchingCancel, .iconCompactStreamingFetchingCancel), (.wallpaper_color_rotate, .iconGradientRotate), (.wallpaper_color_play, .iconChatMusicPlay), (.chat_filter_bots_avatar, .iconFilterBots),
            (.chat_filter_channels_avatar, .iconFilterChannels), (.chat_filter_muted_avatar, .iconFilterMuted), (.chat_filter_private_chats_avatar, .iconFilterPrivateChats), (.chat_filter_read_avatar, .iconFilterRead),
            (.chat_filter_large_groups_avatar, .iconFilterLargeGroups), (.chat_filter_non_contacts_avatar, .iconFilterNonContacts), (.chat_filter_archive_avatar, .iconFilterArchive), (.chat_filter_new_chats, .iconFilterNewChats),
            (.chat_filter_existing_chats, .iconFilterExistingChats), (.profile_edit_photo, .iconProfileEditPhoto), (.chat_pinned_message_overlay_bubble, .iconChatPinnedMessage), (.extend_content_lock, .iconPremiumLock),
            (.chat_hidden_author, .iconAuthorHidden), (.chat_my_notes, .iconMyNotes), (.livePhotoBadge, .iconLivePhotoBadge), (.galleryLivePhotoPlay, .iconGalleryLivePhotoPlay),
            (.galleryLivePhotoPlaying, .iconGalleryLivePhotoPlaying),
        ]),
        (.palette(\.text), false, [
            (.chatSearch, .iconSearchChatMessages), (.chatActions, .iconChatActionsActive), (.chatActionUrl, .iconInlineBotUrl), (.glass_close, .iconPipClose),
            (.editor_draw, .iconEditorPaint), (.editor_delete, .iconEditorDelete), (.editor_crop, .iconEditorCrop), (.playlist_next, .iconPlayListNext),
            (.playlist_order_normal, .iconPlayListOrder), (.playlist_repeat_none, .iconPlayListRepeat), (.empty_chat_system, .iconEmptyChatSystem), (.empty_chat_dark, .iconEmptyChatDark),
            (.empty_chat_light, .iconEmptyChatLight), (.empty_chat_stickers_none, .iconEmptyChatStickersNone), (.empty_chat_stickers_mysets, .iconEmptyChatStickersMySets), (.empty_chat_stickers_allsets, .iconEmptyChatStickersAllSets),
            (.widget_peers_favorite, .iconWidgetPeersFavorite), (.widget_peers_recent, .iconWidgetPeersRecent), (.widget_peers_both, .iconWidgetPeersBoth), (.chatlist_arrow, .iconChatListArrow),
            (.chat_header_close, .iconPipClose), (.chat_header_back, .iconChatNavigationBack), (.chat_header_search, .iconSearchChatMessages), (.chat_header_voice_call, .iconVoiceChatTitle),
            (.chat_header_call, .iconCallNavigationHeader), (.chat_header_actions, .iconChatActions), (.chat_header_secret_lock, .iconSecretChatLock), (.chat_input_ai, .iconAiInput),
            (.chat_header_dismiss, .iconBrowserClose), (.chat_header_pinned_list, .iconChatPinnedList), (.chat_header_translate, .iconChatTranslate), (.chat_header_translate_actions, .iconChatActionsActive),
            (.chat_header_bot_settings, .iconBotManagerSettings), (.chat_header_story_close, .iconStoryClose), (.chat_input_attach, .iconChatAttach), (.chat_search_prev, .iconSearchArrow),
            (.chat_search_calendar, .iconCalendar), (.chat_search_cancel, .iconPipClose), (.chat_search_from, .iconChatSearchFrom), (.chat_action_gigagroup_info, .iconGigagroupInfo),
            (.chat_action_monoforum, .iconChatInputMessageSuggestion), (.chat_action_gift, .iconChannelGift), (.chat_input_record_voice, .iconRecordVoice), (.chat_input_record_video, .iconRecordVideoMessage),
        ]),
        (.palette(\.accent), false, [
            (.proxyEnable, .iconProxyEnable), (.proxyEnabled, .iconProxyEnabled), (.proxyState, .iconProxyState), (.chat_share_message, .iconChannelShare),
            (.channel_comments_overlay, .iconChannelCommentsBubble), (.fast_copy_link, .iconFastCopyLink), (.chat_gigagroup_info, .iconGigagroupInfo), (.playlist_order_reversed, .iconPlayListOrder),
            (.playlist_order_random, .iconPlayListRandom), (.playlist_repeat_circle, .iconPlayListRepeat), (.playlist_repeat_one, .iconPlayListRepeatOne), (.empty_chat_system_active, .iconEmptyChatSystem),
            (.empty_chat_dark_active, .iconEmptyChatDark), (.empty_chat_light_active, .iconEmptyChatLight), (.empty_chat_stickers_none_active, .iconEmptyChatStickersNone), (.empty_chat_stickers_mysets_active, .iconEmptyChatStickersMySets),
            (.empty_chat_stickers_allsets_active, .iconEmptyChatStickersAllSets), (.widget_peers_favorite_active, .iconWidgetPeersFavorite), (.widget_peers_recent_active, .iconWidgetPeersRecent), (.widget_peers_both_active, .iconWidgetPeersBoth),
            (.message_quote_accent, .iconQuote), (.channel_feature_background, .iconChannelFeatureBackground), (.channel_feature_background_photo, .iconChannelFeatureBackgroundPhoto), (.channel_feature_cover_color, .iconChannelFeatureCover),
            (.channel_feature_cover_icon, .iconChannelFeatureCoverIcon), (.channel_feature_link_color, .iconChannelFeatureLink), (.channel_feature_link_icon, .iconChannelFeatureLinkIcon), (.channel_feature_name_color, .iconChannelFeatureName),
            (.channel_feature_reaction, .iconChannelFeatureReaction), (.channel_feature_status, .iconChannelFeatureStatus), (.channel_feature_stories, .iconChannelFeatureStories), (.channel_feature_emoji_pack, .iconChannelFeatureEmojiPack),
            (.channel_feature_voice_to_text, .iconChannelFeatureVoiceToText), (.channel_feature_no_ads, .iconFragmentNoAds), (.channel_feature_autotranslate, .iconBoostTranslation), (.chatlist_apps, .iconChatListApps),
            (.chat_search_premium_lock, .iconPremiumLock),
        ]),
        (.none, true, [
            (.errorImage, .iconMessageSentFailed), (.errorImageSelected, .iconDialogSendingError), (.chatFileThumb, .iconMessageFile), (.peerInfoAdmins, .iconChatAdmins),
            (.peerInfoRecentActions, .iconProfileRecentLog), (.peerInfoPermissions, .iconChatPermissions), (.peerInfoBanned, .iconChatBanned), (.peerInfoMembers, .iconChatMembers),
            (.peerInfoStarsBalance, .iconPeerInfoStarsBalance), (.peerInfoBalance, .iconPeerInfoBalance), (.peerInfoTonBalance, .iconPeerInfoTonBalance), (.peerInfoBotUsername, .iconPeerInfoBotUsername),
            (.profile_channel_type, .iconProfileChannelType), (.profile_group_type, .iconProfileGroupType), (.profile_group_topics, .iconProfileTopics),
            (.profile_group_discussion, .iconProfileDiscussion), (.profile_reactions, .iconPeerInfoReactions), (.profile_channel_color, .iconPeerInfoChannel), (.profile_channel_stats, .iconProfileChannelStats),
            (.profile_removed, .iconProfileRemoved), (.profile_links, .iconProfileLinks), (.installed_stickers_archive, .iconInstalledStickersArchive), (.installed_stickers_custom_emoji, .iconInstalledStickersCustomEmoji),
            (.installed_stickers_dynamic_order, .iconInstalledStickersDynamicOrder), (.installed_stickers_loop, .iconInstalledStickersLoop), (.installed_stickers_suggest, .iconInstalledStickersSuggest), (.installed_stickers_trending, .iconInstalledStickersTrending),
        ]),
        (.palette(\.accent), true, [
            (.secretImage, .iconSecretChatLock), (.profile_requests, .iconProfileRequests), (.notification_sound_add, .iconNotificationAdd), (.account_add_account, .iconAccountAddAccount),
            (.account_set_status, .iconAccountSetStatus), (.account_change_status, .iconAccountChangeStatus), (.contact_set_photo, .iconPhotoCameraPlus), (.contact_suggest_photo, .iconPhotoCameraSuggest),
            (.account_settings_set_password, .iconSettingsAddPassword), (.select_peer_create_channel, .iconCreateChannel), (.select_peer_create_group, .iconCreateGroup), (.create_new_message_general, .iconNewMessage),
        ]),
        (.none, false, [
            (.chatMapPin, .iconMapPinned), (.twoStepVerificationCreateIntro, .iconTwoStepVerificationCreate),
            (.appUpdate, .iconAppUpdate), (.deletedAccount, .iconDeletedAccount), (.chat_list_thumb_play, .iconChatListThumbPlay), (.chat_replies_avatar, .iconRepliesChat),
            (.installed_stickers_reactions, .iconInstalledStickersReaction), (.premium_required_forward, .iconPremiumRequiredForward),
        ]),
        (.palette(\.darkGrayText), false, [
            (.chatEntertainment, .iconEntertainments), (.chatInlineDismiss, .iconInlineResultCancel), (.chatDisabledReplyMarkup, .iconReplyMarkupButton), (.chatSecretTimer, .iconSecretTimer),
            (.chatEntertainmentSticker, .iconChatEntertainmentSticker), (.inputChannelMute, .iconInputChannelMute), (.inputChannelUnmute, .iconInputChannelUnmute), (.chatInputScheduled, .iconChatInputScheduled),
            (.chat_input_send_gift, .iconChannelGift), (.chat_input_suggest_post, .iconInputSuggestPost),
        ]),
        (.palette(\.accentIcon), true, [
            (.outgoingMessageImage, .iconMessageCheckMark1), (.readMessageImage, .iconMessageCheckmark2), (.peerInfoAddMember, .iconNewContact), (.chatSearchDown, .iconSearchArrow),
            (.proxyAddProxy, .iconGroupInfoAddMember), (.chatOverlayLockArrowRecording, .iconDropdownArrow), (.channel_comments_bubble, .iconChannelCommentsBubble), (.channel_comments_bubble_next, .iconChannelCommentsNext),
        ]),
        (.fixed(NSColor(0xffffff)), false, [
            (.gallery_pip_close, .iconPipClose), (.gallery_pip_muted, .iconPipMuted), (.gallery_pip_unmuted, .iconPipUnmuted), (.gallery_pip_out, .iconPipOut),
            (.gallery_pip_pause, .iconPipPause), (.gallery_pip_play, .iconPipPlay), (.premium_plus, .iconPremiumPlus),
        ]),
        (.palette(\.underSelectedColor), false, [
            (.passcodeTouchId, .iconTouchId), (.passcodeLogin, .iconPasscodeLogin), (.chatOverlayVoiceRecording, .iconRecordingVoice), (.chatOverlayVideoRecording, .iconRecordVideoMessage),
            (.send_message_large, .iconSendMessageLarge), (.chat_header_done, .iconChatDoneCheckbox), (.chat_input_star, .starSmall),
        ]),
        (.palette(\.listSelectionText), true, [
            (.outgoingMessageImageSelected, .iconMessageCheckMark1), (.readMessageImageSelected, .iconMessageCheckmark2), (.sendingImageSelected, .iconChatStateSending), (.secretImageSelected, .iconSecretChatLock),
            (.pinnedImageSelected, .iconChatListPinned), (.chatlist_forum_closed_topic_active, .iconForumClosedTopic),
        ]),
        (.selectedBadgeBg, false, [
            (.chatListMentionActive, .iconChatListMention), (.chatListMentionArchivedActive, .iconChatListMention), (.chatListPollBadgeActive, .iconChatListPollBadge), (.chatListPollBadgeArchivedActive, .iconChatListPollBadge),
            (.reactions_badge_active, .iconReactionBadge), (.reactions_badge_archive_active, .iconReactionBadge),
        ]),
        (.palette(\.grayIcon), true, [
            (.sendingImage, .iconChatStateSending), (.pinnedImage, .iconChatListPinned), (.callOutgoing, .iconCallOutgoing), (.chatlist_forum_closed_topic, .iconForumClosedTopic),
            (.general_chevron_up, .iconHorizontalChevron),
        ]),
        (.palette(\.accentIconBubble_outgoing), false, [
            (.chatReadMarkInBubble1_outgoing, .iconMessageCheckMark1), (.chatReadMarkInBubble2_outgoing, .iconMessageCheckmark2), (.chat_quiz_explanation_bubble_outgoing, .iconQuizExplanation),
        ]),
        (.palette(\.badgeMuted), false, [
            (.chatListMentionArchived, .iconChatListMention), (.chatListPollBadgeArchived, .iconChatListPollBadge), (.reactions_badge_archive, .iconReactionBadge),
        ]),
        (.palette(\.grayIconBubble_incoming), false, [
            (.chatChannelViewsInBubble_incoming, .iconChannelViews), (.chatPaidMessageInBubble_incoming, .iconPaidMessageStatus), (.chat_pinned_message_bubble_incoming, .iconChatPinnedMessage),
        ]),
        (.palette(\.grayIconBubble_outgoing), false, [
            (.chatChannelViewsInBubble_outgoing, .iconChannelViews), (.chatPaidMessageInBubble_outgoing, .iconPaidMessageStatus), (.chat_pinned_message_bubble_outgoing, .iconChatPinnedMessage),
        ]),
        (.palette(\.listSelectionText), false, [
            (.dialogMuteImageSelected, .iconDialogMute), (.chatlist_arrow_active, .iconChatListArrow), (.story_chatlist_reply_active, .iconStoryReply),
        ]),
        (.palette(\.redUI), false, [
            (.chatDeleteMessagesActive, .iconMessageActionPanelDelete), (.settingsLogout, .iconSettingsLogout), (.reactions_badge, .iconReactionBadge),
        ]),
    ]
    for (tint, flipV, entries) in assetGroups {
        for (key, image) in entries { map[key] = .asset(image, tint, flipV: flipV) }
    }
    let singleAssets: [(Key, TelegramThemeImage, IconTint, Bool, Bool, CGFloat)] = [
        (.stickers_add_featured, .iconAddFeaturedStickers, .alpha(\.grayIcon, 0.8), false, false, 1.0), (.stickers_add_featured_unread, .iconAddFeaturedStickers, .alpha(\.grayIcon, 0.8), false, false, 1.0),
        (.calendarNext, .iconNavigationBack, .palette(\.accentIcon), false, true, 1.0), (.chat_swipe_reply, .iconChannelShare, .palette(\.accentIcon), false, true, 1.0),
        (.chatListMention, .iconChatListMention, .palette(\.badge), false, false, 1.0), (.chatListPollBadge, .iconChatListPollBadge, .palette(\.badge), false, false, 1.0),
        (.chatMusicPlay, .iconChatMusicPlay, .palette(\.fileActivityForeground), false, false, 1.0), (.chatMusicPause, .iconChatMusicPause, .palette(\.fileActivityForeground), false, false, 1.0),
        (.chatMusicPlayBubble_incoming, .iconChatMusicPlay, .palette(\.fileActivityForegroundBubble_incoming), false, false, 1.0), (.chatMusicPauseBubble_incoming, .iconChatMusicPause, .palette(\.fileActivityForegroundBubble_incoming), false, false, 1.0),
        (.chatMusicPlayBubble_outgoing, .iconChatMusicPlay, .palette(\.fileActivityForegroundBubble_outgoing), false, false, 1.0), (.chatMusicPauseBubble_outgoing, .iconChatMusicPause, .palette(\.fileActivityForegroundBubble_outgoing), false, false, 1.0),
        (.destruct_clear_history, .iconClearChat, .palette(\.redUI), true, false, 1.0), (.general_delete, .iconMessageActionPanelDelete, .palette(\.redUI), true, false, 1.0),
        (.storage_music_play, .iconPipPlay, .palette(\.underSelectedColor), false, false, 0.8), (.storage_music_pause, .iconPipPause, .palette(\.underSelectedColor), false, false, 0.8),
        (.generalNext, .iconGeneralNext, .alpha(\.grayIcon, 0.5), false, false, 1.0), (.resort, .iconResort, .alpha(\.grayIcon, 0.6), false, false, 1.0),
        (.chatPollVoteUnselected, .iconSelectionUncheck, .alpha(\.grayText, 0.3), false, false, 1.0), (.chatPollVoteUnselectedBubble_incoming, .iconSelectionUncheck, .alpha(\.grayTextBubble_incoming, 0.3), false, false, 1.0),
        (.chatPollVoteUnselectedBubble_outgoing, .iconSelectionUncheck, .alpha(\.grayTextBubble_outgoing, 0.3), false, false, 1.0), (.chat_search_prev_disabled, .iconSearchArrow, .alpha(\.text, 0.3), false, false, 1.0),
        (.chat_search_next_disabled, .iconSearchArrow, .alpha(\.text, 0.3), true, false, 1.0), (.chat_search_chevron, .iconGeneralNext, .alpha(\.text, 0.5), false, false, 1.0),
        (.playlist_next_locked, .iconPlayListNext, .alpha(\.text, 0.6), false, false, 1.0), (.playlist_prev_locked, .iconPlayListNext, .alpha(\.text, 0.6), false, true, 1.0),
        (.folders_sidebar_edit, .iconLeftSidebarEditFolders, .alpha(\.text, 0.75), true, false, 1.0), (.chatDiceStakeOverlayBubble, .iconTonCurrency, .fixed(.white), false, false, 0.8),
        (.chat_quiz_explanation_bubble_incoming, .iconQuizExplanation, .palette(\.accentIconBubble_incoming), false, false, 1.0), (.message_quote_bubble_incoming, .iconQuote, .palette(\.chatReplyTitleBubble_incoming), false, false, 1.0),
        (.message_quote_bubble_outgoing, .iconQuote, .palette(\.chatReplyTitleBubble_outgoing), false, false, 1.0), (.chatFileThumbBubble_incoming, .iconMessageFile, .palette(\.fileActivityForegroundBubble_incoming), true, false, 1.0),
        (.chatFileThumbBubble_outgoing, .iconMessageFile, .palette(\.fileActivityForegroundBubble_outgoing), true, false, 1.0), (.chatEmpty, .iconEmptyChat, .palette(\.grayForeground), false, false, 1.0),
        (.chatDiceStakeOutBubble, .iconTonCurrency, .palette(\.grayIcon), false, false, 0.8), (.calendarNextDisabled, .iconNavigationBack, .palette(\.grayIcon), false, true, 1.0),
        (.chatDiceStakeInBubble_incoming, .iconTonCurrency, .palette(\.grayIconBubble_incoming), false, false, 0.8), (.chatDiceStakeInBubble_outgoing, .iconTonCurrency, .palette(\.grayIconBubble_outgoing), false, false, 0.8),
        (.channel_info_promo_bubble_incoming, .iconChannelPromoInfo, .palette(\.grayTextBubble_incoming), false, false, 1.0), (.channel_info_promo_bubble_outgoing, .iconChannelPromoInfo, .palette(\.grayTextBubble_outgoing), false, false, 1.0),
        (.playlist_prev, .iconPlayListNext, .palette(\.text), false, true, 1.0), (.chat_search_next, .iconSearchArrow, .palette(\.text), true, false, 1.0),
        (.storage_media_play, .iconPipPlay, .palette(\.underSelectedColor), false, false, 0.6), (.chatInstantView, .iconChatIV, .palette(\.webPreviewActivity), false, false, 1.0),
        (.chatInstantViewBubble_incoming, .iconChatIV, .palette(\.webPreviewActivityBubble_incoming), false, false, 1.0), (.chatInstantViewBubble_outgoing, .iconChatIV, .palette(\.webPreviewActivityBubble_outgoing), false, false, 1.0),
    ]
    for (key, image, tint, flipV, flipH, zoom) in singleAssets {
        map[key] = .asset(image, tint, flipV: flipV, flipH: flipH, zoom: zoom)
    }
    let grayTabPairs: [(Key, Key, TelegramThemeImage)] = [
        (.emojiRecentTab, .emojiRecentTabActive, .iconEmojiTabRecent), (.gif_recent, .gif_recent_active, .iconEmojiTabRecent), (.emojiSmileTab, .emojiSmileTabActive, .iconEmojiTabSmiles),
        (.emojiNatureTab, .emojiNatureTabActive, .iconEmojiTabNature), (.emojiFoodTab, .emojiFoodTabActive, .iconEmojiTabFood),
        (.emojiSportTab, .emojiSportTabActive, .iconEmojiTabSports), (.emojiCarTab, .emojiCarTabActive, .iconEmojiTabCar),
        (.emojiObjectsTab, .emojiObjectsTabActive, .iconEmojiTabObjects), (.emojiSymbolsTab, .emojiSymbolsTabActive, .iconEmojiTabSymbols),
        (.emojiFlagsTab, .emojiFlagsTabActive, .iconEmojiTabFlag), (.stickers_favorite, .stickers_favorite_active, .iconFaveStickers),
        (.gif_trending, .gif_trending_active, .iconGifTrending),
    ]
    for (normal, active, image) in grayTabPairs {
        map[normal] = .asset(image, .alpha(\.grayIcon, 0.8))
        map[active] = .asset(image, .darkerGrayIcon)
    }
    let settingsPaired: [(Key, Key, TelegramThemeImage)] = [
        (.settingsAskQuestion, .settingsAskQuestionActive, .iconSettingsAskQuestion), (.settingsFaq, .settingsFaqActive, .iconSettingsFaq),
        (.settingsStories, .settingsStoriesActive, .iconSettingsStories), (.settingsGeneral, .settingsGeneralActive, .iconSettingsGeneral),
        (.settingsLanguage, .settingsLanguageActive, .iconSettingsLanguage), (.settingsNotifications, .settingsNotificationsActive, .iconSettingsNotifications),
        (.settingsSecurity, .settingsSecurityActive, .iconSettingsSecurity), (.settingsStickers, .settingsStickersActive, .iconSettingsStickers),
        (.settingsStorage, .settingsStorageActive, .iconSettingsStorage), (.settingsSessions, .settingsSessionsActive, .iconPrivacySettingsActiveSessions),
        (.settingsProxy, .settingsProxyActive, .iconSettingsProxy), (.settingsAppearance, .settingsAppearanceActive, .iconAppearanceSettings),
        (.settingsPassport, .settingsPassportActive, .iconSettingsSecurity), (.settingsWallet, .settingsWalletActive, .iconSettingsWallet),
        (.settingsUpdate, .settingsUpdateActive, .iconSettingsUpdate), (.settingsFilters, .settingsFiltersActive, .iconSettingsFilters),
        (.settingsBusiness, .settingsBusinessActive, .iconSettingsBusiness),
    ]
    for (normal, active, image) in settingsPaired {
        map[normal] = .settings(image)
        map[active] = .settingsActive(image)
    }
    let settingsSolo: [(Key, TelegramThemeImage)] = [
        (.settingsGiftPremium, .iconSettingsGiftPremium), (.settingsProfile, .iconSettingsProfile), (.settingsStars, .iconSettingsStars),
        (.logoutOptionAddAccount, .iconLogoutOptionAddAccount), (.logoutOptionSetPasscode, .iconLogoutOptionSetPasscode), (.logoutOptionClearCache, .iconLogoutOptionClearCache),
        (.logoutOptionChangePhoneNumber, .iconLogoutOptionChangePhoneNumber), (.logoutOptionContactSupport, .iconLogoutOptionContactSupport), (.privacySettings_blocked, .iconPrivacySettingsBlocked),
        (.privacySettings_twoStep, .iconPrivacySettingsTwoStep), (.privacy_settings_autodelete, .iconPrivacySettingsAutoDelete),
    ]
    for (key, image) in settingsSolo { map[key] = .settings(image) }
    let profileIcons: [(Key, TelegramThemeImage)] = [
        (.profile_add_member, .iconProfileAddMember), (.profile_call, .iconProfileCallNew), (.profile_video_call, .iconProfileVideoCall), (.profile_leave, .iconProfileLeave),
        (.profile_message, .iconProfileMessage), (.profile_more, .iconProfileMore), (.profile_mute, .iconProfileMute), (.profile_unmute, .iconProfileUnmute),
        (.profile_search, .iconProfileSearch), (.profile_secret_chat, .iconProfileSecretChat), (.profile_block, .iconProfileBlock), (.profile_report, .iconProfileReport),
        (.profile_share, .iconProfileShare), (.profile_stats, .iconProfileStats), (.profile_unblock, .iconProfileUnblock), (.profile_translate, .iconProfileTranslate),
        (.profile_join_channel, .iconProfileJoinChannel), (.profile_boost, .iconProfileBoost), (.profile_archive, .iconProfileArchive), (.stats_boost_boost, .iconBoostBoost),
        (.stats_boost_giveaway, .iconBoostGift), (.stats_boost_info, .iconBoostInfo), (.profile_voice_chat, .iconProfileVoiceChat),
    ]
    for (key, image) in profileIcons { map[key] = .profile(image) }
    let selections: [(Key, Key, Key, Key, Key, Key, KeyPath<ColorPalette, NSColor>)] = [
        (.poll_selected, .poll_selection, .poll_square_selected, .poll_square_selection, .todo_selection, .todo_selected, \.webPreviewActivity),
        (.poll_selected_incoming, .poll_selection_incoming, .poll_square_selected_incoming, .poll_square_selection_incoming, .todo_selection_other_incoming, .todo_selected_other_incoming, \.webPreviewActivityBubble_incoming),
        (.poll_selected_outgoing, .poll_selection_outgoing, .poll_square_selected_outgoing, .poll_square_selection_outgoing, .todo_selection_other_outgoing, .todo_selected_other_outgoing, \.webPreviewActivityBubble_outgoing),
    ]
    for (circle, selection, square, squareSelection, todo, todoSelected, color) in selections {
        map[circle] = .poll(.circle, color)
        map[selection] = map[circle]
        map[square] = .poll(.square, color)
        map[squareSelection] = map[square]
        map[todo] = .todoSelection(color)
        map[todoSelected] = .todoSelected(color)
    }
    map[.poll_selected_correct] = .poll(.circle, \.greenUI)
    map[.poll_selected_correct_incoming] = .poll(.circle, \.greenBubble_incoming)
    map[.poll_selected_correct_outgoing] = .poll(.circle, \.greenBubble_outgoing)
    map[.poll_selected_incorrect] = .poll(.incorrect, \.redUI)
    map[.poll_selected_incorrect_incoming] = .poll(.incorrect, \.redBubble_incoming)
    map[.poll_selected_incorrect_outgoing] = .poll(.incorrect, \.redBubble_outgoing)
    map[.poll_square_unselected] = .pollSquareUnselected(\.grayText)
    map[.poll_square_unselected_incoming] = .pollSquareUnselected(\.grayTextBubble_incoming)
    map[.poll_square_unselected_outgoing] = .pollSquareUnselected(\.grayTextBubble_outgoing)
    let scrollers: [(Key, TelegramThemeImage, IconTint)] = [
        (.chatMention, .iconChatMention, .palette(\.text)), (.chatMentionActive, .iconChatMention, .palette(\.text)),
        (.chat_failed_scroller, .iconDialogSendingError, .palette(\.redUI)), (.chat_failed_scroller_active, .iconDialogSendingError, .palette(\.text)),
        (.chat_reactions_badge, .iconReactionButton, .palette(\.text)), (.chat_reactions_badge_active, .iconReactionButton, .fixed(.text)),
        (.chat_poll_votes_badge, .iconChatListPollBadge, .palette(\.text)), (.chat_poll_votes_badge_active, .iconChatListPollBadge, .palette(\.text)),
    ]
    for (key, image, tint) in scrollers { map[key] = .scroller(image, tint) }
    for (key, tint) in [(Key.chatSendingInFrame_incoming, IconTint.palette(\.grayIconBubble_incoming)), (Key.chatSendingInFrame_outgoing, IconTint.palette(\.grayIconBubble_outgoing)), (Key.chatSendingOutFrame, IconTint.palette(\.grayIcon)), (Key.chatSendingOverlayFrame, IconTint.fixed(.white))] { map[key] = .sendingFrame(tint) }
    for (key, tint) in [(Key.chatSendingInHour_incoming, IconTint.palette(\.grayIconBubble_incoming)), (Key.chatSendingInMin_incoming, IconTint.palette(\.grayIconBubble_incoming)), (Key.chatSendingInHour_outgoing, IconTint.palette(\.grayIconBubble_outgoing)), (Key.chatSendingInMin_outgoing, IconTint.palette(\.grayIconBubble_outgoing)), (Key.chatSendingOutHour, IconTint.palette(\.grayIcon)), (Key.chatSendingOutMin, IconTint.palette(\.grayIcon)), (Key.chatSendingOverlayHour, IconTint.fixed(.white)), (Key.chatSendingOverlayMin, IconTint.fixed(.white))] { map[key] = .sendingClock(tint) }
    let toggleSelected: IconRecipe = .custom { generateChatGroupToggleSelected(foregroundColor: $0.accentIcon, backgroundColor: $0.underSelectedColor) }
    let toggleUnselected: IconRecipe = .custom { generateChatGroupToggleUnselected(foregroundColor: $0.grayIcon.withAlphaComponent(0.6), backgroundColor: NSColor.black.withAlphaComponent(0.01)) }
    let scrollUp: IconRecipe = .custom { ThemeGlyph.scroll.precomposed($0.text) }
    let scrollDown: IconRecipe = .custom { ThemeGlyph.scroll.precomposed($0.text, flipVertical: true) }
    func verifyRecipe(active: Bool, left: Bool) -> IconRecipe {
        .custom {
            let bg = active ? ($0.hasSubtleListSelection ? $0.onFillColor($0.listSelectionText) : $0.accentIcon) : $0.onFillColor($0.basicAccent)
            let fg = active ? ($0.hasSubtleListSelection ? $0.listSelectionText : $0.underSelectedColor) : $0.basicAccent
            let image = TelegramThemeHooks.shared.image(left ? .iconVerifiedTelegram : .iconVerifyDialog).precomposed(fg)
            return generateShapeImage(NSMakeSize(16, 16), fill: .circle(bg, inset: 4), icon: image, placement: .fill)
        }
    }
    let custom: [Key: IconRecipe] = [
        .chatToggleSelected: toggleSelected, .chatGroupToggleSelected: toggleSelected,
        .chatToggleUnselected: toggleUnselected, .chatGroupToggleUnselected: toggleUnselected,
        .chatGradientBubble_incoming: .custom { generateGradientBubble([$0.bubbleBackground_incoming]) },
        .chatGradientBubble_outgoing: .custom { generateGradientBubble($0.bubbleBackground_outgoing) },
        .sentFailed: .custom { _ in generateShapeImage(NSMakeSize(13, 13), icon: TelegramThemeHooks.shared.image(.iconMessageSentFailed).precomposed(), placement: .fill) },
        .chatScrollUp: scrollUp, .chatScrollUpActive: scrollUp, .chatScrollDown: scrollDown, .chatScrollDownActive: scrollDown,
        .deleteItem: .custom { deleteItemIcon($0.redUI, .white) },
        .deleteItemDisabled: .custom { deleteItemIcon($0.grayText, $0.parent.isMonochrome ? $0.background : .white) },
        .peerMediaDownloadFilePause: .custom { ThemeGlyph.pause.precomposed($0.accentIcon) },
        .chatSecretThumb: .custom { _ in generateSecretThumb(TelegramThemeHooks.shared.image(.iconSecretAutoremoveMedia).precomposed(.black, flipVertical: true)) },
        .chatSecretThumbSmall: .custom { _ in generateSecretThumb(TelegramThemeHooks.shared.image(.iconSecretAutoremoveMedia).precomposed(.black, flipVertical: true), small: true) },
        .chatActionsActive: .custom { generateShapeImage(NSMakeSize(36, 36), icon: TelegramThemeHooks.shared.image(.iconChatActionsActive).precomposed($0.accentIcon)) },
        .settingsPremium: .custom {
            let mask = TelegramThemeHooks.shared.image(.iconPremiumSettings).precomposed(flipVertical: true)
            let star = generateMaskedFillImage(mask.backingSize, mask: mask, color: .white)
            let icon = generateShapeImage(NSMakeSize(24, 24), fill: .gradient(colors: premiumGradient, cornerRadius: 5, horizontal: true), icon: star)
            return $0.parent.isMonochrome ? monochromeIcon(icon) : icon
        },
        .transparentBackground: .custom { _ in System.backingScale == 1 ? ThemeGlyph.checkerboard : ThemeGlyph.retinaCheckerboard },
        .ivAudioPlay: .custom { generateShapeImage(NSMakeSize(40, 40), fill: .strokedCircle($0.text, lineWidth: 3, inset: 2), icon: TelegramThemeHooks.shared.image(.iconChatMusicPlay).precomposed($0.text), placement: .pixelCentered) },
        .ivAudioPause: .custom { generateShapeImage(NSMakeSize(40, 40), fill: .strokedCircle($0.text, lineWidth: 3, inset: 2), icon: TelegramThemeHooks.shared.image(.iconChatMusicPause).precomposed($0.text), placement: .pixelCentered) },

        .locationPin: .custom { generateShapeImage(NSMakeSize(40, 40), fill: .circle($0.accentIcon, clipRound: true), icon: TelegramThemeHooks.shared.image(.iconLocationPin).precomposed($0.underSelectedColor), placement: .pixelCentered) },
        .locationMapPin: .custom { generateLocationMapPinIcon($0.accentIcon, foreground: $0.underSelectedColor) },
        .playerMusicPlaceholder: .custom { generateShapeImage(NSMakeSize(40, 40), fill: .roundedRect($0.listBackground, radius: .cornerRadius), icon: TelegramThemeHooks.shared.image(.iconMusicPlayerSmallAlbumArtPlaceholder).precomposed($0.listGrayText), placement: .pixelCentered) },
        .chatMusicPlaceholder: .custom { generateShapeImage(NSMakeSize(40, 40), fill: .roundedRect($0.fileActivityBackground, radius: 20), icon: TelegramThemeHooks.shared.image(.iconMusicPlayerSmallAlbumArtPlaceholder).precomposed($0.fileActivityForeground), placement: .pixelCentered) },
        .pollAddOption: .custom {
            let icon = TelegramThemeHooks.shared.image(.iconPollAddOption).precomposed($0.accentIcon)
            return generateShapeImage(icon.backingSize, fill: .circle($0.underSelectedColor), icon: icon, placement: .fill)
        },
        .scam: .custom { generateScamIconReversed(foregroundColor: $0.redUI, backgroundColor: .clear) },
        .scamActive: .custom { generateScamIconReversed(foregroundColor: $0.listSelectionText, backgroundColor: .clear) },
        .fake: .custom { generateFakeIconReversed(foregroundColor: $0.redUI, backgroundColor: .clear) },
        .fakeActive: .custom { generateFakeIconReversed(foregroundColor: $0.listSelectionText, backgroundColor: .clear) },
        .privacySettings_passcode: .custom { generateSettingsIcon(TelegramThemeHooks.shared.image(.iconSettingsSecurity).precomposed($0.parent.isMonochrome ? $0.grayIcon : $0.greenUI, flipVertical: true)) },
        .verifyDialog: verifyRecipe(active: false, left: false), .verifyDialogActive: verifyRecipe(active: true, left: false),
        .verify_dialog_left: verifyRecipe(active: false, left: true), .verify_dialog_active_left: verifyRecipe(active: true, left: true),
        .login_qr_empty_cap: .custom { _ in generateShapeImage(NSMakeSize(60, 60)) },
        .profile_group_welcome: .custom { _ in themeAssetImage("Icon_GroupInfo_Welcome")!.precomposed(flipVertical: true) },
        .premium_lock: .custom { TelegramThemeHooks.shared.image(.iconPremiumLock).precomposed(.white.withAlphaComponent($0.accent.alphaComponent)) },
        .premium_account: .custom { generatePremium(false, color: $0.accent) },
        .premium_account_active: .custom { generatePremium(false, color: $0.listSelectionText) },
        .folder_invite_link: .custom { generateShapeImage(NSMakeSize(35, 35), fill: .circle($0.accent), icon: TelegramThemeHooks.shared.image(.iconInviteViaLink).precomposed($0.underSelectedColor), placement: .focused(NSMakeSize(25, 25))) },
        .folder_invite_link_revoked: .custom { generateShapeImage(NSMakeSize(35, 35), fill: .circle($0.redUI), icon: TelegramThemeHooks.shared.image(.iconInviteViaLink).precomposed($0.underSelectedColor), placement: .focused(NSMakeSize(25, 25))) },
        .chat_unsupported_papercut: .custom {
            let background = TelegramThemeHooks.shared.image(.iconUnsupportedBackground).precomposed($0.accent)
            let plane = TelegramThemeHooks.shared.image(.iconUnsupportedForeground).precomposed($0.underSelectedColor)
            let size = background.backingSize
            return renderThemeArtwork(size, [.image(background, size.bounds), .image(plane, size.bounds)], rotated: true)
        },
        .avatar_star_badge_active: .custom { generateAvatarStarBadge(color: $0.listSelectionBackground) },
        .avatar_star_badge_large_gray: .custom { generateAvatarStarBadge(color: $0.listBackground, large: true) },
    ]
    for (key, recipe) in custom { map[key] = recipe }
    return Key.allCases.map { map[$0]! }
}()

public enum ThemeIconRoles {
    private static let lock = NSLock()
    private static var roles: [Int: PaletteColor] = [:]
    private static var revision = 0

    private static let keys: [String: TelegramIconsTheme.Key] = Dictionary(uniqueKeysWithValues: TelegramIconsTheme.Key.allCases.map { ("\($0)", $0) })
    static let names: [String] = TelegramIconsTheme.Key.allCases.map { "\($0)" }
    private static let colors: [String: PaletteColor] = Dictionary(uniqueKeysWithValues: PaletteColor.allCases.map { ($0.stringValue, $0) })

    public static var generation: Int {
        lock.lock()
        defer { lock.unlock() }
        return revision
    }

    #if !SHARE
    public static func apply(_ named: [String: String], icons: LoomIconSet?) {
        apply(named, replaced: TelegramVectorIcons.apply(skin: icons))
    }
    #endif

    static func apply(_ named: [String: String], replaced: Bool) {
        var resolved: [Int: PaletteColor] = [:]
        for (icon, role) in named {
            guard let key = keys[icon], let color = colors[role] else { continue }
            switch themeIconRecipes[key.rawValue] {
            case .asset, .settings: resolved[key.rawValue] = color
            default: continue
            }
        }
        lock.lock()
        if resolved != roles || replaced {
            roles = resolved
            revision += 1
        }
        lock.unlock()
    }

    static var current: [Int: PaletteColor] {
        lock.lock()
        defer { lock.unlock() }
        return roles
    }
}

#if !SHARE
public func generateBundledIcons(from palette: ColorPalette, bubbled _: Bool) -> TelegramIconsTheme {
    let roles = ThemeIconRoles.current
    return TelegramIconsTheme(scale: System.backingScale) { key, scale in TelegramVectorIcons.bundled { themeIconRecipes[key.rawValue].render(palette, role: roles[key.rawValue], scale: scale) } }
}
#endif

public func generateIcons(from palette: ColorPalette, bubbled _: Bool) -> TelegramIconsTheme {
    let roles = ThemeIconRoles.current
    #if !SHARE
    if let skin = TelegramVectorIcons.skin {
        return TelegramIconsTheme(scale: System.backingScale) { key, scale in
            TelegramVectorIcons.drawing(with: skin) {
                themeIconRecipes[key.rawValue].render(palette, role: roles[key.rawValue], scale: scale, replacement: skin.image(named: ThemeIconRoles.names[key.rawValue]))
            }
        }
    }
    #endif
    return TelegramIconsTheme(scale: System.backingScale) { themeIconRecipes[$0.rawValue].render(palette, role: roles[$0.rawValue], scale: $1) }
}

#if !SHARE
private let shapeMaskQueue = DispatchQueue(label: "telegram.theme.shapeMasks", qos: .utility)
private var shapeMasksWarmedScales: Set<CGFloat> = []

private func warmShapeMasks() {
    let scale = System.backingScale
    guard shapeMasksWarmedScales.insert(scale).inserted else { return }
    shapeMaskQueue.async { themeIconRecipes.forEach { $0.warmShapeMasks(scale: scale) } }
}
#endif

private extension ThemeFontFamily {
    static let registerOpenSans: Void = {
        guard let directory = Bundle.main.resourceURL?.appendingPathComponent("OfficialSkins/Fonts") else { return }
        for face in ["Regular", "Italic", "SemiBold", "SemiBoldItalic"] {
            CTFontManagerRegisterFontsForURL(directory.appendingPathComponent("OpenSans-\(face).ttf") as CFURL, .process, nil)
        }
    }()

    var loom: LoomFontFamily {
        switch self {
        case .system: return .system
        case .rounded: return .rounded
        case .serif: return .serif
        case .monospaced: return .monospaced
        case .helveticaNeue:
            return .init(id: rawValue, postScriptName: "HelveticaNeue", styles: [(.ultraLight, "UltraLight"), (.thin, "Thin"), (.light, "Light"), (.regular, ""), (.medium, "Medium"), (.semibold, "Bold")])
        case .avenirNext:
            return .init(id: rawValue, postScriptName: "AvenirNext", styles: [(.ultraLight, "UltraLight"), (.regular, "Regular"), (.medium, "Medium"), (.semibold, "DemiBold"), (.bold, "Bold"), (.heavy, "Heavy")])
        case .openSans:
            _ = Self.registerOpenSans
            return .init(id: rawValue, postScriptName: "OpenSans", styles: [(.medium, "SemiBold")])
        }
    }
}

public func generateTheme(palette: ColorPalette, cloudTheme: TelegramTheme?, bubbled: Bool, fontSize: CGFloat, wallpaper: ThemeWallpaper, backgroundSize: NSSize = NSMakeSize(1040, 1580), liquidGlass: Bool = System.liquidGlass, scaleFactor: CGFloat = System.backingScale, contentFilter: ContentFilter = .none, fontFamily: ThemeFontFamily = .system) -> TelegramPresentationTheme {
    
    TelegramPresentationTheme(colors: palette, cloudTheme: cloudTheme, search: SearchTheme(palette.grayBackground, TelegramThemeHooks.shared.image(.iconSearchField).precomposed(palette.grayIcon), TelegramThemeHooks.shared.image(.iconSearchClear).precomposed(palette.grayIcon), { L.searchField.search }, palette.text, palette.grayText), chatList: TelegramChatListTheme(palette: palette), tabBar: TelegramTabBarTheme(), icons: generateIcons(from: palette, bubbled: bubbled), bubbled: bubbled, fontSize: fontSize, wallpaper: wallpaper, generated: true, backgroundSize: backgroundSize, liquidGlass: liquidGlass, scaleFactor: scaleFactor, contentFilter: contentFilter, fonts: fontFamily.loom)
}


public final class LaunchThemeSettings {
    private let entry: PreferencesEntry?
    public let settings: ThemePaletteSettings

    public init(_ entry: PreferencesEntry?) {
        self.entry = entry
        self.settings = entry?.get(ThemePaletteSettings.self) ?? .defaultTheme
    }

    public static func resolve(_ entry: PreferencesEntry?, initial: inout LaunchThemeSettings?) -> ThemePaletteSettings {
        defer { initial = nil }
        if let initial, initial.entry == entry {
            return initial.settings
        }
        return entry?.get(ThemePaletteSettings.self) ?? .defaultTheme
    }
}

public func updateTheme(with settings: ThemePaletteSettings, resolvedSystemPalette: ColorPalette? = nil, scaleFactor: CGFloat = System.backingScale) -> TelegramPresentationTheme {
    let palette: ColorPalette
    switch TelegramBuiltinTheme(paletteName: settings.palette.name) {
    case .day?:
        palette = settings.palette == whitePalette ? whitePalette : settings.palette
    case .dark?:
        palette = settings.palette == darkPalette ? darkPalette : settings.palette
    case .dayClassic?:
        palette = settings.palette == dayClassicPalette ? dayClassicPalette : settings.palette
    case .nightAccent?:
        palette = settings.palette == nightAccentPalette ? nightAccentPalette : settings.palette
    case .system?:
        palette = resolvedSystemPalette ?? systemPalette.withUpdatedName(systemPalette.name)
    case .monochrome? where settings.palette.isNative && settings.cloudTheme == nil:
        palette = monochromePalette
    case .monochromeDark? where settings.palette.isNative && settings.cloudTheme == nil:
        palette = monochromeDarkPalette
    default:
        palette = settings.palette
    }
    let contentFilter = palette.parent.isMonochrome ? settings.contentFilter : .none
    return generateTheme(palette: palette, cloudTheme: settings.cloudTheme, bubbled: settings.bubbled, fontSize: settings.fontSize, wallpaper: settings.wallpaper, scaleFactor: scaleFactor, contentFilter: contentFilter, fontFamily: settings.fontFamily)
}

private func appearanceReveal(_ window: Window, animated: Bool, dark: Bool, bubbled: Bool?) -> (() -> Void)? {
    let interrupted = TelegramThemeHooks.cancelThemeTransition?(window) == true
    guard animated, !interrupted, let content = window.contentView, window.isVisible,
          window.occlusionState.contains(.visible), window.windowNumber > 0, let image = window.windowImageShot() else { return nil }
    return {
        guard TelegramThemeHooks.themeTransition?(window, image, dark, bubbled) != true else { return }
        let cover = LoomPresentationHost(frame: window.bounds)
        cover.layer?.contents = image
        content.addSubview(cover)
        cover._change(opacity: 0, animated: true, removeOnCompletion: false, duration: 0.2) { [weak cover] _ in
            cover?.removeFromSuperview()
        }
    }
}

public func telegramUpdateTheme(_ theme: TelegramPresentationTheme, window: Window? = nil, animated: Bool, chatStyleChanged: Bool = false) {
    assert(Thread.isMainThread)
    let reveal = window.flatMap { appearanceReveal($0, animated: animated, dark: theme.colors.isDark, bubbled: chatStyleChanged ? theme.bubbled : nil) }
    let filterChanged = presentation.contentFilter != theme.contentFilter
    updateTheme(theme)
    #if !SHARE
    warmShapeMasks()
    #endif
    if filterChanged { purgeImageCachesForMemoryPressure() }
    if let window {
        window.contentView?.background = theme.colors.background
        window.contentView?.subviews.first?.background = theme.colors.background
        window.appearance = theme.appearance
        if !window.showsFilledTitlebar { window.backgroundColor = theme.colors.grayBackground }
        window.titlebarAppearsTransparent = true
    }
    _themeSignal.set(theme)
    if reveal != nil || LoomView.isReplacingAppearance {
        LoomView.afterAppearanceChange {
            window?.contentView?.layoutSubtreeIfNeeded()
            reveal?()
        }
    }
}

public func setDefaultTheme(for window: Window? = nil) {
    telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13.0, wallpaper: ThemeWallpaper()), window: window, animated: false)
}
