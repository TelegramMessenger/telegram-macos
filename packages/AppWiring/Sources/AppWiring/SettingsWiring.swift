import AvatarEditorUI
import ChatHistoryModel
import ChatUI
import LoomCore
import PlatformServices
import Postbox
import SettingsUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramScreenBackend
import TelegramTheme
import ThemeSettings

extension ChatLoomAppearancePreview: @retroactive AppearanceDrawnPreview {
    public func update(messages: [Message], bubbled: Bool, presentation: TelegramPresentationTheme) {
        update(entries: messages.map {
            .MessageEntry($0, MessageIndex($0), true, bubbled ? .bubble : .list, .Full(rank: nil, rankType: .none, header: .normal), nil,
                          ChatHistoryEntryData(nil, MessageEntryAdditionalData(), .defaultSettings))
        }, presentation: presentation)
    }
}

extension inAppLink: AboutInAppLink {}
extension inAppLink: SettingsSearchInAppLinkValue {
    public var settingsSearchInAppLink: SettingsSearchInAppLink {
        guard case let .instantView(link, webpage, anchor) = self else { return .other }
        return .instantView(link: link, webpage: webpage, anchor: anchor)
    }
}

public extension AppHooks {
    static func settings(appUpdateState: @escaping () -> Signal<Value?, NoError>? = { nil }) -> SettingsHooks {
        var hooks = SettingsHooks(themePreviewPNG: { Platform.current.pngData(AppTheme.preview($0, wallpaper: $1, backgroundMode: $2)) }, executeInAppLink: {
            if let link = $0 as? inAppLink { execute(inapp: link) }
        }, resolveInstantViewUrl: { account, url in
            resolveInstantViewUrl(account: account, url: url) |> map { $0 as SettingsSearchInAppLinkValue }
        }, instantViewInAppLink: { inAppLink.instantView(link: $0, webpage: $1, anchor: $2) }, appUpdateState: appUpdateState)
        hooks.makeDrawnChatPreview = { context, accent in
            let interaction = ChatInteraction(chatLocation: .peer(accent ? PeerId(0) : context.peerId), context: context, isLogInteraction: !accent, disableSelectAbility: true)
            return ChatLoomAppearancePreview(interaction: interaction, layout: accent ? .accent : .settings)
        }
        hooks.makeThemeChatPreview = { context, editing in
            let interaction = ChatInteraction(chatLocation: .peer(PeerId(0)), context: context, isLogInteraction: false, disableSelectAbility: true)
            return ChatLoomAppearancePreview(interaction: interaction, layout: editing ? .editor : .theme)
        }
        return hooks
    }

    internal static func installProfilePhotos() {
        AppActions.register(.settingsSelectVideoAvatar) { context, input in
            selectVideoAvatar(context: context, path: input.0, localize: input.1, signal: { input.2(settingsPictures($0)) })
        }
        AppActions.register(.settingsShowAvatarConstructor) { context, input in
            presentAvatarConstructor(context: context, for: input.0) { object in
                input.1(SettingsAvatarConstructorSelection { updatePhoto, updateVideo in
                    makeAvatarVideo(object, updatePhoto: updatePhoto, updateVideo: { updateVideo(settingsPictures($0)) })
                })
            }
        }
    }

    private static func settingsPictures(_ signal: Signal<VideoAvatarGeneratorState, NoError>) -> Signal<(SettingsAvatarVideoState, LoomPixelImage?), NoError> {
        prepareAvatarVideoImages(signal, includeCompleted: true) |> map { state, image in
            switch state {
            case let .start(thumb): return (.start(thumb: thumb), image)
            case let .progress(value): return (.progress(value), image)
            case let .complete(thumb, video, keyFrame): return (.complete(thumb: thumb, video: video, keyFrame: keyFrame), image)
            case .error: return (.error, image)
            }
        }
    }
}

extension LoomAppDataAccountHooks {
    mutating func connectSettings(_ context: any AppAccountContext) {
        passkeys = (PasskeysLoomScreens.initial, PasskeysLoomScreens.authorize)
        privacyRule = (PrivacyRuleDraft.observe, PrivacyRuleDraft.select, PrivacyRuleDraft.exceptions, PrivacyRuleDraft.save)
        privacy = (AccountPrivacySession.observe, AccountPrivacySession.open, AccountPrivacySession.refresh, AccountPrivacySession.timeout)
        messagePrivacy = MessageFeeExceptions.commit
        profile = .init(ProfileMedia.observe, ProfileMedia.perform, ProfileMedia.birthday)
        themeCatalog = AppearanceAssets.observe
        themeCommand = AppearanceAssets.perform
        previewTheme = AppearanceThemeDraft.observe
        applyTheme = AppearanceThemeDraft.apply
        choosePalette = AppearanceThemeDraft.choosePalette
        nightThemes = { [weak context] data in context.map { LoomThemeThumbnails.catalog(data, context: $0) } ?? .complete() }
        nightTheme = LoomThemeThumbnails.preferredTheme
        nightModeChanged = SettingsUI.nightModeChanged
        settingsCatalog = { [weak context] recent in context.map { SettingsAgentSearch.catalog(context: $0, recent: recent) } ?? .complete() }
        openSetting = { [weak context] id, index, call in
            guard let context else { return call.reply() }
            SettingsAgentSearch.openResult(context: context, id: id, index: index, call: call)
        }
        clearRecentSettings = { [weak context] in context?.engine.clearRecentSettingsSearchItems() }
        themeDraft = { [manager = context.sharedContext.accountManager] call, title in
            if let title { return AppearanceThemeDraft.upload(call, title: title) }
            let palette = theme.colors.withUpdatedWallpaper(theme.wallpaper.paletteWallpaper)
            let preview = SettingsHooks.shared.themePreviewPNG(palette, theme.wallpaper.wallpaper, theme.backgroundMode)
            return (nil, palette.toString, preview, { cloud in updateThemeInteractivetly(accountManager: manager) { $0.withUpdatedCloudTheme(cloud) } })
        }
        toneTooLarge = { [weak context] size, _ in if let context { SettingsNotices.show("info", ["toneSize", .int(size)], context: context) } }
        notificationAuthorization = (AppActions.perform(.notificationAuthorizationStatus, context) ?? .single(.authorized)) |> map { String(describing: $0) }
    }
}
