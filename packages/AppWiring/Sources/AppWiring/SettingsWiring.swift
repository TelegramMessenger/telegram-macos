import AvatarEditorUI
import ChatCore
import ChatHistoryModel
import ChatModeTypes
import ChatUI
import FeatureScreensUI
import Foundation
import FoundationUtils
import GroupCallScreenUI
import InlineStickerLayer
import InputDataUI
import InputView
import LoomCore
import LoomUI
import PeerInfoUI
import PlatformServices
import Postbox
import SettingsUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramScreenBackend
import TelegramLinks
import TelegramMedia
import TelegramTheme
import ThemeSettings

extension PeerInfoSession: @retroactive SettingsPeerInfoController {}

extension inAppLink: SettingsSearchInAppLinkValue {
    public var settingsSearchInAppLink: SettingsSearchInAppLink {
        guard case let .instantView(link, webpage, anchor) = self else { return .other }
        return .instantView(link: link, webpage: webpage, anchor: anchor)
    }
}

extension InlineStickerItemLayer: @retroactive LoomOverlayEffect {
    public var layer: LoomPlatformLayer { self }
    public func play(finished: @escaping () -> Void) {}
}

extension ChatLoomAppearancePreview: @retroactive AppearanceDrawnPreview {
    public func update(messages: [Message], bubbled: Bool, presentation: TelegramPresentationTheme) {
        update(entries: messages.map { previewEntry($0, bubbled: bubbled) }, presentation: presentation)
    }
}

func previewEntry(_ message: Message, bubbled: Bool) -> ChatHistoryEntry {
    .MessageEntry(message, MessageIndex(message), true, bubbled ? .bubble : .list, .Full(rank: nil, rankType: .none, header: .normal), nil, ChatHistoryEntryData(nil, MessageEntryAdditionalData(), .defaultSettings))
}

func installSettings(appUpdateState: @escaping () -> Signal<Value?, NoError>?) {
    var hooks = SettingsHooks(themePreviewPNG: { Platform.current.pngData(AppTheme.preview($0, wallpaper: $1, backgroundMode: $2)) }, executeInAppLink: { link in
        if let link = link as? inAppLink { execute(inapp: link) }
    }, resolveInstantViewUrl: { account, url in
        resolveInstantViewUrl(account: account, url: url) |> map { $0 as SettingsSearchInAppLinkValue }
    }, instantViewInAppLink: { inAppLink.instantView(link: $0, webpage: $1, anchor: $2) }, appUpdateState: appUpdateState)
    hooks.makeDrawnChatPreview = { context, accent in
        let interaction = ChatInteraction(chatLocation: .peer(accent ? PeerId(0) : context.peerId), context: context, isLogInteraction: !accent, disableSelectAbility: true)
        return ChatLoomAppearancePreview(interaction: interaction, layout: accent ? .accent : .settings)
    }
    hooks.makeThemeChatPreview = { context, editing in
        ChatLoomAppearancePreview(interaction: ChatInteraction(chatLocation: .peer(PeerId(0)), context: context, isLogInteraction: false, disableSelectAbility: true), layout: editing ? .editor : .theme)
    }
    hooks.makeStatusOverlayEffect = { context, name, width, height in
        let parts = name.split(separator: ":"), size = CGSize(width: width, height: height)
        guard parts.count == 2, let fileId = Int64(parts[1]) else { return nil }
        switch parts[0] {
        case "sticker":
            return InlineStickerItemLayer(account: context.account, inlinePacksContext: (context as? any InlineStickersContextProviding)?.inlinePacksContext, emoji: .init(fileId: fileId, file: nil, emoji: ""), size: size)
        case "effect": return GroupCallScreenUIHooks.shared.makeCustomReactionEffect(context, fileId, size)
        default: return nil
        }
    }
    hooks.makeAvatarVideoLayer = SettingsRootAvatarVideoLayer.init
    hooks.importWallpaperImage = { importWallpaperImage(postbox: $0.postbox, data: $1) }
    SettingsHooks.install(hooks)
    registerAvatarAppActions()
}

extension LoomAppDataAccountHooks {
    mutating func connectSettingsPages(_ context: any AppAccountContext) {
        passkeys = (PasskeysLoomScreens.initial, PasskeysLoomScreens.authorize)
        privacyRule = (PrivacyRuleDraft.observe, PrivacyRuleDraft.select, PrivacyRuleDraft.exceptions, PrivacyRuleDraft.save)
        privacy = (AccountPrivacySession.observe, AccountPrivacySession.open, AccountPrivacySession.refresh, AccountPrivacySession.timeout)
        profile = .init(ProfileMedia.observe, ProfileMedia.perform, ProfileMedia.birthday)
        themeCatalog = AppearanceAssets.observe
        themeCommand = AppearanceAssets.perform
        previewTheme = AppearanceThemeDraft.observe
        applyTheme = AppearanceThemeDraft.apply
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
        choosePalette = AppearanceThemeDraft.choosePalette
        messagePrivacy = MessageFeeExceptions.commit
        toneTooLarge = { [weak context] size, _ in if let context { SettingsNotices.show("info", ["toneSize", .int(size)], context: context) } }
        notificationAuthorization = (AppActions.perform(.notificationAuthorizationStatus, context) ?? .single(.authorized)) |> map { String(describing: $0) }
        pickAutoremoveChats = { [weak context] timeout, apply in
            guard let context else { return }
            LoomScreens.present("share.modal", context: context, native: ["share": SettingsAutoremoveCallbackObject(context, currentValue: timeout, callback: apply)], window: context.window)
        }
        solarTimes = { latitude, longitude in
            guard let sun = SunTimes(date: Date(), timeZone: .current, latitude: latitude, longitude: longitude) else { return .null }
            return ["sunset": .int(Int(sun.sunset.timeIntervalSince1970)), "sunrise": .int(Int(sun.sunrise.timeIntervalSince1970))]
        }
        locateNight = { call, apply in
            let schedule = requestUserLocation() |> take(1) |> mapToSignal { result -> Signal<AutoNightSchedule, UserLocationError> in
                switch result {
                case let .success(point):
                    return reverseGeocodeLocation(latitude: point.latitude, longitude: point.longitude) |> castError(UserLocationError.self)
                        |> map { .sunrise(latitude: point.latitude, longitude: point.longitude, localizedGeo: $0?.city) }
                }
            }
            call.complete(schedule, value: { apply($0); return .null })
        }
    }
}

public extension LoomAppDataAppHooks.Proxy {
    static var settings: Self {
        .init(ProxyLoomScreens.observe, ProxyLoomScreens.preview, ProxyLoomScreens.resolve, ProxyLoomScreens.edit, ProxyLoomScreens.check, ProxyLoomScreens.clear, ProxyLoomScreens.link, ProxyLoomScreens.draft, proxySettings(from:))
    }
}

private final class SettingsAutoremoveCallbackObject: ShareObject, ShareAutoDeletionPicker {
    private let callback: ([PeerId]) -> Signal<Never, NoError>
    let autoDeletionTimeout: Int32

    init(_ context: any AppAccountContext, currentValue: Int32, callback: @escaping ([PeerId]) -> Signal<Never, NoError>) {
        self.autoDeletionTimeout = currentValue
        self.callback = callback
        super.init(context)
    }

    override var hasCaptionView: Bool { false }
    override var blockCaptionView: Bool { true }
    override var hasFolders: Bool { false }
    override var alwaysEnableDone: Bool { true }
    override func perform(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<Never, String> { callback(peerIds) |> castError(String.self) }
    override func possibilityPerformTo(_ peer: Peer) -> Bool { !peer.isSecretChat && !peer.isBot && (peer.isUser || peer.groupAccess.canEditGroupInfo) }
}

private final class SettingsRootAvatarVideoLayer: SettingsAvatarVideoLayer, LoomLayerProvider {
    private let player: MediaPlayer
    private let surface = MediaPlayerSurface()
    private weak var host: PlatformHost?
    private var isPlaying = false
    let playsMedia = true
    let playbackVisibleAncestorID: String?
    var nativeContent: LoomHostLayer { surface.layer }

    init(context: any AccountContextProtocol, video: TelegramMediaImage.VideoRepresentation, visibleAncestorID: String) {
        playbackVisibleAncestorID = visibleAncestorID
        player = MediaPlayer(postbox: context.account.postbox, userLocation: .peer(context.peerId), userContentType: .avatar, reference: MediaResourceReference.standalone(resource: video.resource), streamable: true, video: true, preferSoftwareDecoding: false, enableSound: false, fetchAutomatically: true)
        player.actionAtEnd = .loop(nil)
        player.attachPlayerSurface(surface)
        if let timestamp = video.startTimestamp { player.seek(timestamp: timestamp) }
    }

    func attached(to host: LoomHost?) { self.host = host as? PlatformHost }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) { surface.bounds = CGRect(origin: .zero, size: size) }

    func seekToStart() { player.seek(timestamp: 0) }

    func setPlayable(_ playable: Bool) {
        let shouldPlay = playable && host?.hostWindow?.isKeyWindow == true
        guard shouldPlay != isPlaying else { return }
        isPlaying = shouldPlay
        if shouldPlay { player.play() } else { player.pause() }
    }
}

public func settingsAvatarVideoImages(_ signal: Signal<VideoAvatarGeneratorState, NoError>) -> Signal<(SettingsAvatarVideoState, LoomPixelImage?), NoError> {
    prepareAvatarVideoImages(signal, includeCompleted: true) |> map { state, image in
        switch state {
        case let .start(thumb): return (.start(thumb: thumb), image)
        case let .progress(value): return (.progress(value), image)
        case let .complete(thumb, video, keyFrame): return (.complete(thumb: thumb, video: video, keyFrame: keyFrame), image)
        case .error: return (.error, image)
        }
    }
}

func registerAvatarAppActions() {
    AppActions.register(.settingsSelectVideoAvatar) { context, input in
        selectVideoAvatar(context: context, path: input.0, localize: input.1, signal: { input.2(settingsAvatarVideoImages($0)) })
    }
    AppActions.register(.settingsShowAvatarConstructor) { context, input in
        presentAvatarConstructor(context: context, for: input.0) { object in
            input.1(SettingsAvatarConstructorSelection { updatePhoto, updateVideo in
                makeAvatarVideo(object, updatePhoto: updatePhoto, updateVideo: { updateVideo(settingsAvatarVideoImages($0)) })
            })
        }
    }
}
