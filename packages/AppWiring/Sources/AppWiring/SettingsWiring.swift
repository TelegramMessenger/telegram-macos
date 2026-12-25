import AvatarEditorUI
import ChatHistoryModel
import ChatInputText
import ChatModeTypes
import ChatUI
import FeatureScreensUI
import Foundation
import FoundationUtils
import InAppSettings
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import PeerInfoUI
import PlatformServices
import Postbox
import SettingsUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramMedia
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

extension PeerInfoSession: @retroactive SettingsPeerInfoController {}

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
        hooks.makeAvatarVideoLayer = SettingsRootAvatarVideoLayer.init
        hooks.importWallpaperImage = { importWallpaperImage(postbox: $0.postbox, data: $1) }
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
        solarTimes = nightSolarTimes
        locateNight = locateNightSchedule
        pickAutoremoveChats = { [weak context] timeout, apply in if let context { LoomScreens.present("share.modal", context: context, native: ["share": SettingsAutoremoveCallbackObject(context, currentValue: timeout, callback: apply)], window: context.window) } }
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

private func nightSolarTimes(_ latitude: Double, _ longitude: Double) -> Value {
    guard let sun = SunTimes(date: Date(), timeZone: .current, latitude: latitude, longitude: longitude) else { return .null }
    return ["sunset": .int(Int(sun.sunset.timeIntervalSince1970)), "sunrise": .int(Int(sun.sunrise.timeIntervalSince1970))]
}

private func locateNightSchedule(_ call: LoomCall, apply: @escaping (AutoNightSchedule) -> Void) {
    let schedule = requestUserLocation() |> take(1) |> mapToSignal { result -> Signal<AutoNightSchedule, UserLocationError> in
        switch result {
        case let .success(point):
            return reverseGeocodeLocation(latitude: point.latitude, longitude: point.longitude)
                |> castError(UserLocationError.self)
                |> map { .sunrise(latitude: point.latitude, longitude: point.longitude, localizedGeo: $0?.city) }
        }
    }
    call.complete(schedule, value: { apply($0); return .null })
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

    func attached(to host: LoomHost?) {
        self.host = host as? PlatformHost
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        surface.bounds = CGRect(origin: .zero, size: size)
    }

    func seekToStart() { player.seek(timestamp: 0) }

    func setPlayable(_ playable: Bool) {
        let shouldPlay = playable && host?.hostWindow?.isKeyWindow == true
        guard shouldPlay != isPlaying else { return }
        isPlaying = shouldPlay
        if shouldPlay {
            player.play()
        } else {
            player.pause()
        }
    }
}

private final class SettingsAutoremoveCallbackObject: ShareObject, ShareAutoDeletionPicker {
    private let callback: ([PeerId]) -> Signal<Never, NoError>
    let autoDeletionTimeout: Int32
    init(_ context: any AccountContextProtocol, currentValue: Int32, callback: @escaping ([PeerId]) -> Signal<Never, NoError>) {
        self.autoDeletionTimeout = currentValue
        self.callback = callback
        super.init(context)
    }

    override var hasCaptionView: Bool { false }
    override var blockCaptionView: Bool { true }
    override var hasFolders: Bool { false }
    override func perform(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<Never, String> {
        return callback(peerIds) |> castError(String.self)
    }

    override var alwaysEnableDone: Bool { true }
    override func possibilityPerformTo(_ peer: Peer) -> Bool {
        !peer.isSecretChat && !peer.isBot && (peer.isUser || peer.groupAccess.canEditGroupInfo)
    }
}
