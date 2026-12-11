import Cocoa
import ChatPermissions
import ChatHistoryModel
import ChatUI
import ColorPalette
import MessageUtils
import Postbox
import QrStudioUI
import SettingsUI
import StarsUI
import SwiftSignalKit
import TGUIKit
import TelegramCore
import TelegramLinks
import ThemeSettings
import WalletContext
import DataUsageUI
import ChatModeTypes
import EDSunriseSet
import FilePanels
import InlineStickerLayer
import InlineStickers
import InputDataUI
import InputView
import LocalAgent
import LocationUI
import LoomCore
import LoomUI
import PhoneNumberUtils
import PremiumStatusViews
import PremiumUI
import Reactions
import SceneEffects
import SelectPeersUI
#if !APP_STORE
import Sparkle
#endif
import SystemPermissions
import TelegramContext
import TelegramMedia
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import Translate
import WallpaperUI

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
        return mapSettingsSearchInAppLink(self)
    }
}
extension PeerInfoController: @retroactive SettingsPeerInfoController {

}
extension ChatController: @retroactive SettingsChatController {

}
func mapAppearanceInAppLink(_ link: inAppLink) -> AppearanceInAppLink {
    switch link {
    case let .wallpaper(_, _, .slug(slug, settings)):
        return .wallpaperSlug(slug, settings)
    default:
        return .other
    }
}
private func mapSettingsSearchInAppLink(_ link: inAppLink) -> SettingsSearchInAppLink {
    switch link {
    case let .instantView(link, webpage, anchor):
        return .instantView(link: link, webpage: webpage, anchor: anchor)
    default:
        return .other
    }
}

final class SettingsAutoremoveCallbackObject: ShareObject {
    private let callback: ([PeerId]) -> Signal<Never, NoError>
    private let currentValue: Int32
    init(_ context: AccountContext, currentValue: Int32, callback: @escaping ([PeerId]) -> Signal<Never, NoError>) {
        self.currentValue = currentValue
        self.callback = callback
        super.init(context)
    }

    override var hasCaptionView: Bool {
        return false
    }
    override var blockCaptionView: Bool {
        return true
    }

    override var hasFolders: Bool {
        return false
    }

    override func perform(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<Never, String> {
        return callback(peerIds) |> castError(String.self)
    }

    override var searchPlaceholderKey: String {
        return "ChatList.Add.Placeholder"
    }
    override var interactionOk: String {
        return L.globalTimer.selectApply(timeIntervalString(Int(currentValue)))
    }
    override var alwaysEnableDone: Bool {
        return true
    }
    override func possibilityPerformTo(_ peer: Peer) -> Bool {
        if peer.isSecretChat || peer.isBot {
            return false
        }
        if peer.isUser {
            return true
        }
        if peer.groupAccess.canEditGroupInfo {
            return true
        }
        return false
    }

    override func statusString(_ peer: Peer, presence: PeerStatusStringResult?, autoDeletion: Int32?) -> String? {
        if let value = autoDeletion {
            return L.globalTimer.selectStatusEnabled(timeIntervalString(Int(value)))
        } else {
            return L.globalTimer.selectStatusDisabled
        }
    }

    override func statusStyle(_ peer: Peer, presence: PeerStatusStringResult?, autoDeletion: Int32?) -> ControlStyle {
        let color: NSColor
        if autoDeletion != nil {
            color = theme.colors.accent
        } else {
            color = theme.colors.grayText
        }
        return ControlStyle(font: .normal(.text), foregroundColor: color, highlightColor: theme.colors.underSelectedColor)
    }
}

final class QrStudioShareObject: ShareObject {
    private let path: String
    private let link: String
    private let image = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: 0), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])

    init(_ context: AccountContext, path: String, link: String) {
        self.path = path
        self.link = link
        super.init(context)
    }

    override var messagesCount: Int {
        return 1
    }

    override var hasLink: Bool {
        return !self.link.isEmpty
    }

    override func shareLink() {
        copyToClipboard(self.link)
    }

    override func possibilityPerformTo(_ peer: Peer) -> Bool {
        return !self.excludePeerIds.contains(peer.id) && peer.id.namespace != Namespaces.Peer.SecretChat && peer.canSendMessage(false, media: self.image)
    }

    override func perform(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<Never, String> {
        let context = self.context
        let threadIds = self.threadIds
        let silent = self.withoutSound
        let atDate = self.scheduleDate
        return Sender.generateMedia(for: MediaSenderContainer(path: self.path, isFile: false), account: context.account, isSecretRelated: false)
        |> take(1)
        |> mapToSignal { media, _ -> Signal<Never, NoError> in
            let signals = peerIds.map { peerId -> Signal<[MessageId?], NoError> in
                let threadId = threadIds[peerId] ?? threadId
                let stars = sendPaidMessageStars[peerId]
                return context.account.postbox.transaction { $0.getPeer(peerId) } |> mapToSignal { peer -> Signal<[MessageId?], NoError> in
                    let replyId = makeThreadReplySubject(peerId: peerId, threadId: threadId, isMonoforum: peer?.isMonoForum ?? false)
                    let send = Sender.enqueue(media: media, context: context, peerId: peerId, replyId: replyId, threadId: threadId, silent: silent, atDate: atDate, sendPaidMessageStars: stars)
                    if let comment, !comment.inputText.isEmpty {
                        return Sender.enqueue(input: comment, context: context, peerId: peerId, replyId: replyId, threadId: threadId, silent: silent, atDate: atDate, sendPaidMessageStars: stars) |> then(send)
                    }
                    return send
                }
            }
            return combineLatest(signals) |> ignoreValues
        }
        |> castError(String.self)
    }
}

func installSettingsUIHooks() {
    SettingsNavigationHooks.install(makeSettingsNavigationHooks())
    var hooks = SettingsHooks(generateThemePreview: { palette, wallpaper, backgroundMode in
        return generateThemePreview(for: palette, wallpaper: wallpaper, backgroundMode: backgroundMode)
    }, executeInAppLink: { url in
        guard let url = url as? inAppLink else {
            return
        }
        execute(inapp: url)
    }, resolveInstantViewUrl: { account, url in
        return resolveInstantViewUrl(account: account, url: url) |> map { link -> SettingsSearchInAppLinkValue in
            return link
        }
    }, instantViewInAppLink: { link, webpage, anchor in
        return inAppLink.instantView(link: link, webpage: webpage, anchor: anchor)
    }, appUpdateState: {
        #if APP_STORE
        return .single(nil)
        #else
        return appUpdateStateSignal |> map { state in
            switch state.loadingState {
            case let .loading(_, current, total):
                return .record(["status": "downloading", "percent": .int(Int(Float(current) / Float(total) * 100))])
            case let .readyToInstall(item), let .unarchiving(item):
                return .record(["status": "version", "displayVersion": .string(item.displayVersionString), "buildVersion": .string(item.versionString)])
            case .failed:
                return .record(["status": "failed"])
            default:
                return .record(["status": "idle"])
            }
        }
        #endif
    }, pushAppUpdate: { navigation in
        #if !APP_STORE
        if let controller = AppUpdateViewController() {
            navigation.push(controller, false)
        }
        #endif
    })
    hooks.makeDrawnChatPreview = { context, accent in
        let interaction = ChatInteraction(chatLocation: .peer(accent ? PeerId(0) : context.peerId), context: context as! AccountContext,
                                          isLogInteraction: !accent, disableSelectAbility: true)
        return ChatLoomAppearancePreview(interaction: interaction, layout: accent ? .accent : .settings)
    }
    hooks.makeThemeChatPreview = { context in
        let interaction = ChatInteraction(chatLocation: .peer(PeerId(0)), context: context, isLogInteraction: false, disableSelectAbility: true)
        return ChatLoomAppearancePreview(interaction: interaction, layout: .theme)
    }
    hooks.makeEditThemeChatPreview = { context in
        let interaction = ChatInteraction(chatLocation: .peer(PeerId(0)), context: context, isLogInteraction: false, disableSelectAbility: true)
        return ChatLoomAppearancePreview(interaction: interaction, layout: .editor)
    }
    hooks.selectNotificationExceptionPeer = { window, context, category, excludePeerIds, title in
        let settings: SelectPeerSettings
        switch category {
        case .privateChats:
            settings = [.contacts, .remote, .bots]
        case .groupChats:
            settings = [.groups, .remote]
        case .channels:
            settings = [.channels, .remote]
        case .stories:
            settings = [.contacts, .remote]
        }
        let behavior = SelectChatsBehavior(settings: settings, excludePeerIds: excludePeerIds, limit: 1)
        return selectModalPeers(window: window, context: context, title: title, behavior: behavior)
    }
    hooks.sunriseSunset = { date, timeZone, latitude, longitude in
        guard let sun = EDSunriseSet(date: date, timezone: timeZone, latitude: latitude, longitude: longitude),
              let sunrise = sun.sunrise,
              let sunset = sun.sunset else {
            return nil
        }
        return (sunrise: sunrise, sunset: sunset)
    }
    hooks.formatPhoneNumber = { number in
        formatPhoneNumber(number)
    }
    hooks.playCustomReactionEffect = { view, frame, context, fileId in
        let effect = CustomReactionEffectView(frame: frame, context: context, fileId: fileId)
        effect.isEventLess = true
        effect.triggerOnFinish = { [weak view = effect as NSView] in view?.removeFromSuperview() }
        view.addSubview(effect)
    }
    hooks.assistantTabVisibility = {
        AIAssistantService.shared.assistantTabVisibility
    }
    hooks.translateLanguages = {
        Translate.codes.map {
            SettingsTranslateLanguage(language: $0.language, code: $0.code, localizationKey: $0.localizationKey)
        }
    }
    hooks.setReactionStatus = { context, file, peer, timestamp, timeout, fromRect, starGift in
        context.reactions.setStatus(file, peer: peer, timestamp: timestamp, timeout: timeout, fromRect: fromRect, starGift: starGift)
    }
    hooks.consumeInteractiveReactionStatus = { context in
        guard let status = context.reactions.interactiveStatus else { return nil }
        return (fileId: status.fileId, rect: status.rect)
    }
    hooks.premiumStatusControlSize = { peer, isBig, left in
        PremiumStatusControl.controlSize(peer, isBig, left: left)
    }
    hooks.makeEmojiStatusLayer = { peer, account, context, isBig, selected in
        LoomEmojiStatusLayer(peer: peer, account: account, context: context, isBig: isBig, selected: selected)
    }
    hooks.openNotificationSystemSettings = {
        openSystemSettings(.notifications)
    }
    hooks.makeInlineStickerLayer = { context, fileId, size in
        InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: nil, emoji: ""), size: size)
    }
    hooks.makeAvatarVideoControl = { context, video, headerIsVisible in
        SettingsRootAvatarVideo(context: context, video: video, headerIsVisible: headerIsVisible)
    }
    hooks.makeChatWallpaperModal = { context in
        ChatWallpaperModalController(context)
    }
    hooks.importWallpaperImage = { postbox, data in
        importWallpaperImage(postbox: postbox, data: data)
    }
    hooks.openFilePanel = { exts, allowMultiple, canChooseDirectories, window, completion in
        filePanel(with: exts, allowMultiple: allowMultiple, canChooseDirectories: canChooseDirectories, for: window, completion: completion)
    }
    hooks.openMediaFilePanel = { window, completion in
        filePanel(with: photoExts + videoExts, allowMultiple: false, canChooseDirectories: false, for: window, completion: completion)
    }
    hooks.saveFilePanel = { file, ext, window, defaultName, completion in
        savePanel(file: file, ext: ext, for: window, defaultName: defaultName, completion: completion)
    }
    SettingsHooks.install(hooks)
    installSelectColorHooks()
}

func makeSettingsShortcutListController(context: AccountContext) -> ViewController? {
    ShortcutListController(context: context)
}

#if !APP_STORE
private func appUpdateLoomState(_ state: AppUpdateState) -> AppUpdateLoomLibrary.State {
    let item: SUAppcastItem?
    let status: AppUpdateLoomLibrary.Status
    switch state.loadingState {
    case let .failed(error):
        status = .failed(error.localizedDescription)
        item = nil
    case let .hasUpdate(value):
        status = .available
        item = value
    case .initializing, .nonInited:
        status = .checking
        item = nil
    case let .loading(value, current, total):
        status = .downloading(current: current, total: total)
        item = value
    case .uptodate:
        status = .upToDate
        item = nil
    case let .unarchiving(value):
        status = .unarchiving
        item = value
    case let .readyToInstall(value):
        status = .readyToInstall
        item = value
    case .installing:
        status = .installing
        item = nil
    }
    return AppUpdateLoomLibrary.State(status: status, version: item?.versionTitle ?? "", text: item?.updateText ?? "")
}

func AppUpdateViewController(modal: Bool = false) -> ViewController? {
    let state = appUpdateStateSignal |> map(appUpdateLoomState)
    let libraries = AppUpdateLoomLibrary.make(state: state, check: {
        appUpdateCheck()
    }, download: {
        appUpdateDownload()
    }, install: {
        appUpdateInstall()
    })
    return LoomScreens.controller("settings.appupdate", environment: telegramLoomUI, native: ["libraries": libraries, "modal": modal])
}
#endif

func mapSettingsPremiumSource(_ source: SettingsPremiumSource) -> PremiumLogEventsSource {
    switch source {
    case .settings:
        return .settings
    case .business:
        return .business
    case .businessStandalone:
        return .business_standalone
    case .translations:
        return .translations
    case .messagePrivacy:
        return .message_privacy
    case .lastSeen:
        return .last_seen
    }
}

private func makeSettingsNavigationHooks() -> SettingsNavigationHooks {
    var hooks = SettingsNavigationHooks()
    hooks.requestUserLocation = {
        return requestUserLocation() |> take(1) |> mapToSignal { value -> Signal<SettingsUserLocation, UserLocationError> in
            switch value {
            case let .success(location):
                return reverseGeocodeLocation(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
                    |> castError(UserLocationError.self) |> map { geocode in
                        return SettingsUserLocation(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude, city: geocode?.city)
                }
            }
        } |> mapError { _ in return SettingsUserLocationError() }
    }
    return hooks
}

private final class SettingsRootAvatarVideo: NSView, SettingsAvatarVideoControl {
    private let player: MediaPlayer
    private let playerView = MediaPlayerView()
    private let observer = AnimatableContentObserver()
    private let headerIsVisible: () -> Bool
    private var isPlaying = false

    init(context: any AccountContextProtocol, video: TelegramMediaImage.VideoRepresentation, headerIsVisible: @escaping () -> Bool) {
        self.headerIsVisible = headerIsVisible
        player = MediaPlayer(postbox: context.account.postbox, userLocation: .peer(context.peerId), userContentType: .avatar, reference: MediaResourceReference.standalone(resource: video.resource), streamable: true, video: true, preferSoftwareDecoding: false, enableSound: false, fetchAutomatically: true)
        super.init(frame: .zero)
        wantsLayer = true
        autoresizesSubviews = false
        postsFrameChangedNotifications = true
        layer?.masksToBounds = true
        addSubview(playerView)
        player.actionAtEnd = .loop(nil)
        player.attachPlayerView(playerView)
        if let timestamp = video.startTimestamp { player.seek(timestamp: timestamp) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    var view: NSView { self }

    var followsAncestorOpacity: Bool { true }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observer.update(for: self, target: self, selector: #selector(updatePlayback), options: [.contentBounds, .ownFrame])
        updatePlayback()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.cornerRadius = newSize.height / 2
        CATransaction.commit()
        playerView.frame = bounds
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}

    func seekToStart() { player.seek(timestamp: 0) }

    @objc func updatePlayback() {
        let shouldPlay = window?.isKeyWindow == true && headerIsVisible()
        guard shouldPlay != isPlaying else { return }
        isPlaying = shouldPlay
        if shouldPlay {
            player.play()
        } else {
            player.pause()
        }
    }
}
