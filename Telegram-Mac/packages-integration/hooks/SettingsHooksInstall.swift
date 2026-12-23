import Cocoa
import ChatHistoryModel
import ChatUI
import ChatModeTypes
import Postbox
import SettingsUI
import SwiftSignalKit
import LoomAppKit; import FoundationUtils
import TelegramCore
import ThemeSettings
import ObjcUtils
import FeatureScreensUI
import InlineStickerLayer
import InputDataUI
import InputView
import InAppSettings
import LoomCore
import LoomUI
import PremiumUI
import SceneEffects
#if !APP_STORE
import Sparkle
#endif
import LoomTelegramAPI
import TelegramContext
import TelegramCoreBackend
import TelegramMedia
import TelegramTheme
import TelegramUtils

extension ChatLoomAppearancePreview: @retroactive AppearanceDrawnPreview {
    public func update(messages: [Message], bubbled: Bool, presentation: TelegramPresentationTheme) {
        let entries: [ChatHistoryEntry] = messages.map { message in
            .MessageEntry(
                message, MessageIndex(message), true, bubbled ? .bubble : .list,
                .Full(rank: nil, rankType: .none, header: .normal), nil,
                ChatHistoryEntryData(nil, MessageEntryAdditionalData(), AutoplayMediaPreferences.defaultSettings)
            )
        }
        self.update(entries: entries, presentation: presentation)
    }
}
extension inAppLink: AboutInAppLink {}
extension inAppLink: SettingsSearchInAppLinkValue {
    var settingsSearchInAppLink: SettingsSearchInAppLink {
        guard case let .instantView(link, webpage, anchor) = self else { return .other }
        return .instantView(link: link, webpage: webpage, anchor: anchor)
    }
}
extension PeerInfoSession: @retroactive SettingsPeerInfoController {}
extension ChatController: @retroactive SettingsChatController {}

func mapAppearanceInAppLink(_ link: inAppLink) -> AppearanceInAppLink {
    guard case let .wallpaper(_, _, preview) = link else { return .other }
    switch preview {
    case let .slug(slug, settings): return .wallpaperSlug(slug, settings)
    case let .gradient(_, colors, settings): return .wallpaperGradient(colors, rotation: settings.rotation)
    }
}

final class SettingsAutoremoveCallbackObject: ShareObject, ShareAutoDeletionPicker {
    private let callback: ([PeerId]) -> Signal<Never, NoError>
    let autoDeletionTimeout: Int32
    init(_ context: AccountContext, currentValue: Int32, callback: @escaping ([PeerId]) -> Signal<Never, NoError>) {
        self.autoDeletionTimeout = currentValue
        self.callback = callback
        super.init(context)
    }

    override var hasCaptionView: Bool {
        return false
    }
    override var blockCaptionView: Bool { true }
    override var hasFolders: Bool { false }
    override func perform(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<Never, String> {
        return callback(peerIds) |> castError(String.self)
    }

    override var alwaysEnableDone: Bool {
        return true
    }
    override func possibilityPerformTo(_ peer: Peer) -> Bool {
        !peer.isSecretChat && !peer.isBot && (peer.isUser || peer.groupAccess.canEditGroupInfo)
    }
}

func installSettingsUIHooks() {
    var hooks = SettingsHooks(themePreviewPNG: { NSBitmapImageRep(cgImage: generateThemePreview(for: $0, wallpaper: $1, backgroundMode: $2)).representation(using: .png, properties: [:]) }, executeInAppLink: { url in
        if let link = url as? inAppLink { execute(inapp: link) }
    }, resolveInstantViewUrl: { account, url in
        resolveInstantViewUrl(account: account, url: url) |> map { $0 as SettingsSearchInAppLinkValue }
    }, instantViewInAppLink: { link, webpage, anchor in
        inAppLink.instantView(link: link, webpage: webpage, anchor: anchor)
    }, appUpdateState: {
        #if APP_STORE
        return nil
        #else
        return appUpdateStateSignal |> map { state in
            switch state.loadingState {
            case .loading:
                return .record(["status": "downloading", "percent": .int(state.loadingState.downloadPercent)])
            case let .readyToInstall(item), let .unarchiving(item):
                return .record(["status": "version", "displayVersion": .string(item.displayVersionString), "buildVersion": .string(item.versionString)])
            case .failed:
                return .record(["status": "failed"])
            default:
                return .record(["status": "idle"])
            }
        }
        #endif
    })
    hooks.makeDrawnChatPreview = { context, accent in
        let interaction = ChatInteraction(chatLocation: .peer(accent ? PeerId(0) : context.peerId), context: context as! AccountContext,
                                          isLogInteraction: !accent, disableSelectAbility: true)
        return ChatLoomAppearancePreview(interaction: interaction, layout: accent ? .accent : .settings)
    }
    hooks.makeThemeChatPreview = { context, editing in
        let interaction = ChatInteraction(chatLocation: .peer(PeerId(0)), context: context, isLogInteraction: false, disableSelectAbility: true)
        return ChatLoomAppearancePreview(interaction: interaction, layout: editing ? .editor : .theme)
    }
    hooks.makeRevealEffect = { host, point, cellSize in
        guard let view = (host as? LoomHost)?.appKitView else { return nil }
        let effect = RadialDustView(panel: view, host: view, originView: view, origin: point, cellSize: cellSize)
        return (effect.snapshot, { [weak view] cover in
            cover.autoresizingMask = [.width, .height]
            view?.addSubview(cover)
        }, { effect.start(backdrop: $0, firstFrame: $1, completion: $2) }, effect.cancel)
    }
    hooks.makeStatusOverlayEffect = { context, name, width, height in
        let parts = name.split(separator: ":"), size = NSSize(width: width, height: height)
        guard parts.count == 2, let fileId = Int64(parts[1]) else { return nil }
        switch parts[0] {
        case "sticker":
            return InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: nil, emoji: ""), size: size)
        case "effect":
            let frame = NSRect(origin: .zero, size: size)
            return CustomReactionEffect(frame: frame, context: context, fileId: fileId).map(CustomReactionOverlay.init)
        default:
            return nil
        }
    }
    hooks.makeAvatarVideoLayer = SettingsRootAvatarVideoLayer.init
    hooks.importWallpaperImage = { importWallpaperImage(postbox: $0.postbox, data: $1) }
    SettingsHooks.install(hooks)
    installSelectColorHooks()
}

#if DEBUG
private var keyboardShortcutsCatalogObservation: AnyObject?
#endif
private var keyboardShortcutsMenuSync: Disposable?
private var keyboardShortcutsLaunchObserver: NSObjectProtocol?

func installKeyboardShortcuts() {
    let shortcuts = Shortcuts.shared
    shortcuts.catalogProvider = { KeyboardShortcutsCatalog.load() }
    shortcuts.install(store: Shortcuts.Store(load: { FastSettings.keyboardShortcuts }, save: { FastSettings.keyboardShortcuts = $0 }))
    #if DEBUG
    keyboardShortcutsCatalogObservation = KeyboardShortcutsCatalog.observe { shortcuts.setCatalog($0) }
    #endif
    keyboardShortcutsLaunchObserver = NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.didFinishLaunching), object: nil, queue: .main) { _ in
        keyboardShortcutsMenuSync = shortcuts.changes.start(next: { _ in
            guard let menu = Platform.current.application.nativeMainMenu, shortcuts.isCatalogLoaded || shortcuts.isCustomized else { return }
            shortcuts.applyMenuEquivalents(to: menu)
        })
    }
}

#if !APP_STORE
func loomAppUpdates() -> Signal<LoomAppUpdate, NoError> {
    appUpdateStateSignal |> map { state in
        switch state.loadingState {
        case let .failed(error): return LoomAppUpdate(status: "failed", error: error.localizedDescription)
        case .initializing, .nonInited: return LoomAppUpdate(status: "checking")
        case let .loading(item, current, total): return LoomAppUpdate(status: "downloading", downloadedBytes: current, totalBytes: total, version: item.versionTitle, text: item.updateText)
        case .uptodate: return LoomAppUpdate(status: "uptodate")
        case let .unarchiving(item): return LoomAppUpdate(status: "unarchiving", version: item.versionTitle, text: item.updateText)
        case let .readyToInstall(item): return LoomAppUpdate(status: "ready", version: item.versionTitle, text: item.updateText, critical: item.isCritical)
        case .installing: return LoomAppUpdate(status: "installing")
        }
    }
}

func loomAppUpdateAction(_ action: LoomAppDataAction) {
    switch action {
    case .checkUpdate: appUpdateCheck()
    case .downloadUpdate: appUpdateDownload()
    case .installUpdate: appUpdateInstall()
    case .installUpdateWithNotes:
        if let shared = appDelegate?.sharedApplicationContextValue?.sharedContext { updateApplication(sharedContext: shared) }
    default: return
    }
}
#else
func loomAppUpdates() -> Signal<LoomAppUpdate, NoError> {
    storeUpdateAvailability() |> map { LoomAppUpdate(status: $0 ? "ready" : "uptodate", store: true) }
}
func loomAppUpdateAction(_ action: LoomAppDataAction) {
    if action == .installUpdateWithNotes {
        execute(inapp: inAppLink.external(link: itunesAppLink, false))
        storeUpdateDismissed.putNext(false)
    }
}
#endif

func nightSolarTimes(_ latitude: Double, _ longitude: Double) -> Value {
    guard let sun = EDSunriseSet(date: Date(), timezone: NSTimeZone.local, latitude: latitude, longitude: longitude),
          let sunrise = sun.sunrise, let sunset = sun.sunset else { return .null }
    return ["sunset": .int(Int(sunset.timeIntervalSince1970)), "sunrise": .int(Int(sunrise.timeIntervalSince1970))]
}

func locateNightSchedule(_ call: LoomCall, apply: @escaping (AutoNightSchedule) -> Void) {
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

private final class SettingsRootAvatarVideoLayer: SettingsAvatarVideoLayer {
    private let player: MediaPlayer
    private let surface = MediaPlayerSurface()
    private weak var host: NSView?
    private var isPlaying = false
    let playsMedia = true
    let playbackVisibleAncestorID: String?
    var layer: CALayer { surface.layer }

    init(context: any AccountContextProtocol, video: TelegramMediaImage.VideoRepresentation, visibleAncestorID: String) {
        playbackVisibleAncestorID = visibleAncestorID
        player = MediaPlayer(postbox: context.account.postbox, userLocation: .peer(context.peerId), userContentType: .avatar, reference: MediaResourceReference.standalone(resource: video.resource), streamable: true, video: true, preferSoftwareDecoding: false, enableSound: false, fetchAutomatically: true)
        player.actionAtEnd = .loop(nil)
        player.attachPlayerSurface(surface)
        if let timestamp = video.startTimestamp { player.seek(timestamp: timestamp) }
    }

    func hosted(in view: NSView?) {
        host = view
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        surface.bounds = CGRect(origin: .zero, size: size)
    }

    func seekToStart() { player.seek(timestamp: 0) }

    func setPlayable(_ playable: Bool) {
        let shouldPlay = playable && host?.window?.isKeyWindow == true
        guard shouldPlay != isPlaying else { return }
        isPlaying = shouldPlay
        if shouldPlay {
            player.play()
        } else {
            player.pause()
        }
    }
}

extension InlineStickerItemLayer: @retroactive LoomOverlayEffect {
    public var layer: CALayer { self }
    public func play(finished: @escaping () -> Void) {}
}
