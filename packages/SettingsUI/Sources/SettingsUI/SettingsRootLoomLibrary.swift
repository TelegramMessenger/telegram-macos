import Cocoa
import AppAnalytics
import InAppSettings
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import Localization
import TelegramTheme
import TelegramContext
import InlineStickers
import TelegramUtils
import CurrencyFormat
import InputDataUI
import LoomCore
import LoomUI
import LoomTelegram
import ShortPeerRow
import ChatModeTypes
import CoreMedia
import InlineStickerLayer
import LocalAnimations
import PremiumStatusUI
import Reactions
import SceneEffects
import TelegramMedia

struct SettingsRootHost {
    let inheritedAnalyticsContext: () -> AnalyticsContext?
    let ready: () -> Void
}

final class SettingsRootLoom<Context: AccountContextProtocol>: InteractionContentViewProtocol {
    let context: Context
    let data: SettingsRootData<Context>
    let host: SettingsRootHost
    let libraries: LoomLibraries
    let images: SettingsRootImages
    let searchState = ValuePromise<SearchState>(ignoreRepeated: true)
    private(set) var isSearching = false
    private let searchKeyboard = SettingsSearchKeyboard()
    private let sidebarDisposable = MetaDisposable()
    private var hasSidebar = false
    private var backingObserver: NSObjectProtocol?
    private var headerPeer: TelegramUser?
    private var headerStory: EngineStorySubscriptions.Item?
    private var headerVideo: TelegramMediaImage.VideoRepresentation?
    private weak var avatarVideoControl: SettingsRootAvatarVideo?
    private let peerPhotosDisposable = MetaDisposable()
    private(set) var screen: LoomScreenController?
    private var update: ((Value) -> Void)?
    private var record: Value?
    private var source: SettingsRootSource?
    private var unreadCounts: [Int64: Int32] = [:]
    private var unreadDisposables: [Int64: Disposable] = [:]
    private var building = false
    private var themeKey: ObjectIdentifier?
    private var generation = 0
    private var selectedId = ""
    private static var headerStableId: AnyHashable { AnyHashable("settings.header") }

    init(context: Context, data: SettingsRootData<Context>, host: SettingsRootHost) {
        self.context = context
        self.data = data
        self.host = host
        self.libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        self.images = SettingsRootImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
        libraries.implementSource("settingsRoot.state") { [weak self] _, _, update in
            guard let self else { return {} }
            self.update = update
            if let record = self.record { update(record) }
            let disposable = self.data.source.start(next: { [weak self] source in
                self?.apply(source)
                self?.host.ready()
            })
            return { [weak self] in
                disposable.dispose()
                self?.update = nil
            }
        }
        libraries.implementAction("settingsRoot.open") { [weak self] args, _ in
            guard let id = args.first?.text else { return }
            self?.open(id)
        }
        libraries.implementAction("settingsRoot.menu") { [weak self] args, _ in
            guard let id = args.first?.text else { return }
            self?.menu(id)
        }
        libraries.implementAction("settingsRoot.search") { [weak self] args, _ in
            guard args.count == 3 else { return }
            self?.search(focused: args[0].isTruthy, query: args[1].asString ?? "", responder: args[2].isTruthy)
        }
        libraries.implementAction("settingsRoot.searchResponder") { [weak self] _, _ in
            self?.updateSearchKeyboard()
        }
        implementSettingsSearch(on: libraries, context: context, searchState: searchState, privacySettings: data.privacySettings)
    }

    func makeScreen() -> LoomScreenController? {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let screen = LoomScreens.make(settingsLoomScreen("settings.root"), environment: environment, account: context, libraries: libraries, media: { [weak self] element, _ in
            self?.media(element)
        }, layers: { [weak self] element in
            self?.statusLayer(element)
        }, images: images) as? LoomScreenController
        screen?.bar = .init(height: 0)
        let updateAvatarPlayback: () -> Void = { [weak self] in
            self?.avatarVideoControl?.updatePlayback()
        }
        screen?.onScroll = { _, _ in updateAvatarPlayback() }
        screen?.onStateUpdate = updateAvatarPlayback
        screen?.set("selected", .string(selectedId))
        screen?.set("sidebar", .bool(hasSidebar))
        self.screen = screen
        updateSmoothText()
        return screen
    }

    var loomView: LoomView? { screen?.loomView }

    func start() {
        sidebarDisposable.set((chatListFilterPreferences(engine: context.engine) |> map { $0.sidebar && !$0.isEmpty } |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] hasSidebar in
            guard let self else { return }
            self.hasSidebar = hasSidebar
            self.screen?.set("sidebar", .bool(hasSidebar))
        }))
    }

    func modalMorphSource(_ id: String) -> () -> NSView? {
        { [weak self] in self?.loomView?.interactionView(id: id) }
    }

    func apply(_ source: SettingsRootSource) {
        self.source = source
        let presentation = theme
        if themeKey != ObjectIdentifier(presentation) {
            themeKey = ObjectIdentifier(presentation)
            generation += 1
            images.reset()
        }
        let previousPeer = headerPeer
        headerPeer = source.user
        headerStory = source.story
        if previousPeer?.id != headerPeer?.id || previousPeer?.photo != headerPeer?.photo {
            watchHeaderVideo()
        }
        publish()
        if let peer = headerPeer, previousPeer?.emojiStatus != peer.emojiStatus {
            playStatusEffect()
        }
    }

    private func publish() {
        guard let source else { return }
        let record = makeRecord(source)
        self.record = record
        update?(record)
    }

    func select(_ id: String?) {
        selectedId = id ?? ""
        screen?.set("selected", .string(selectedId))
    }

    func select(openedController controller: ViewController) {
        if let screenId = (controller as? LoomScreenController)?.screenId {
            select(Self.sectionId(forScreen: screenId))
        } else if let controller = controller as? SettingsPeerInfoController, controller.peerId == context.peerId {
            select("stories")
        } else if let controller = controller as? SettingsChatController {
            switch controller.mode {
            case .customChatContents, .customLink:
                select("business")
            default:
                break
            }
        } else {
            select(nil)
        }
    }

    private static func sectionId(forScreen screenId: String) -> String? {
        switch screenId {
        case "settings.data_storage":
            return "data"
        case "stickers.installed":
            return "stickers"
        case "settings.general":
            return "general"
        case "passport.main":
            return "passport"
        case "premium.boarding":
            return "business"
        case "settings.language":
            return "language"
        case "settings.appearance":
            return "appearance"
        case "settings.notifications":
            return "notifications"
        case "settings.privacy":
            return "privacy"
        case "settings.sessions":
            return "sessions"
        case "proxy.list":
            return "proxy"
        case "settings.editAccountInfo":
            return "info"
        case "settings.folders":
            return "filters"
        case "settings.appupdate":
            return "update"
        case _ where screenId.hasPrefix("business."):
            return "business"
        default:
            return nil
        }
    }

    func scrollToTop(animated: Bool) {
        screen?.pageScrollToTop(animated: animated, completion: { _ in })
    }

    func updateContainerContentInsets(_ insets: NSEdgeInsets, transition: ContainedViewLayoutTransition) {
        screen?.updateContainerContentInsets(insets, transition: transition)
        screen?.set("bottomInset", .double(Double(insets.bottom)))
    }

    var searchField: LoomSearchView? {
        guard let view = loomView, let element = view.element(id: "search") else { return nil }
        return view.nativeView(for: element) as? LoomSearchView
    }

    func focusSearch(animated: Bool, text: String? = nil) -> Bool {
        guard let field = searchField else { return false }
        screen?.set("searchAnimated", .bool(animated))
        defer { screen?.set("searchAnimated", .bool(true)) }
        field.change(state: .focus, animated: animated)
        if let text { field.setString(text) }
        return true
    }

    func cancelSearch() {
        searchField?.cancel(true)
    }

    func handleEscape() -> KeyHandlerResult {
        guard let field = searchField else {
            return .rejected
        }
        if field.state != .focus {
            return focusSearch(animated: true) ? .invoked : .rejected
        } else if field.query.isEmpty == false {
            field.cancel(true)
            return .invoked
        }
        return .rejected
    }

    func viewDidAppear() {
        updateSmoothText()
        observeBackingProperties()
    }

    func viewWillDisappear() {
        searchKeyboard.deactivate()
    }

    private func search(focused: Bool, query: String, responder: Bool) {
        searchState.set(SearchState(state: focused ? .Focus : .None, request: focused ? query : nil, responder: responder))
        guard focused != isSearching else { return }
        isSearching = focused
        loomView?.structuralAnimation = focused ? 0 : (screen?.meta["structuralAnimation"]?.asDouble ?? 0.2)
        if focused {
            Analytics.shared.screens.showStandalone(.settingsSearch, owner: self, context: host.inheritedAnalyticsContext())
        } else {
            Analytics.shared.screens.hideStandalone(owner: self)
        }
    }

    private func updateSearchKeyboard() {
        guard let window = loomView?.window as? Window, let field = searchField, field.isResponder else {
            searchKeyboard.deactivate()
            return
        }
        searchKeyboard.activate(in: window, input: field.textInput) { [weak field] in
            field?.setString("")
            field?.cancel(true)
        }
    }

    private func updateSmoothText() {
        screen?.set("smoothText", .bool((loomView?.backingScaleFactor ?? System.backingScale) == 1))
    }

    private func observeBackingProperties() {
        if let backingObserver {
            NotificationCenter.default.removeObserver(backingObserver)
            self.backingObserver = nil
        }
        guard let window = loomView?.window else { return }
        backingObserver = NotificationCenter.default.addObserver(forName: NSWindow.didChangeBackingPropertiesNotification, object: window, queue: .main) { [weak self] _ in
            self?.updateSmoothText()
        }
    }

    deinit {
        sidebarDisposable.dispose()
        peerPhotosDisposable.dispose()
        if let backingObserver {
            NotificationCenter.default.removeObserver(backingObserver)
        }
        if isSearching {
            Analytics.shared.screens.hideStandalone(owner: self)
        }
        for disposable in unreadDisposables.values {
            disposable.dispose()
        }
    }

    private func setUnreadCount(_ count: Int32, account id: Int64) {
        guard unreadCounts[id] != count else { return }
        unreadCounts[id] = count
        guard !building, record != nil else { return }
        publish()
    }

    private func makeRecord(_ source: SettingsRootSource) -> Value {
        building = true
        defer { building = false }
        let starsText: String
        if let stars = source.stars, stars.value > 0 {
            starsText = "\(stars.stringValue)"
        } else {
            starsText = ""
        }
        let tonText: String
        if let ton = source.ton, ton.value > 0 {
            tonText = "\(ton.string(.ton))"
        } else {
            tonText = ""
        }
        let walletText: String = source.showsWallet ? settingsRootWalletBalanceText(source.walletBalance) : ""
        let lockdownText: String = source.lockdown && lockdownShieldImage() == nil ? L.account.viewControllerOn : ""
        let showsStatus: Bool = source.showsStatus
        let statusSet: Bool = showsStatus && source.peer?.emojiStatus != nil
        let canAdd: Bool = source.addAccountTargets != nil
        let hasProxy: Bool = source.proxyStatus != nil
        let proxyText: String = source.proxyStatus ?? ""
        let hasUpdate: Bool = source.updateText != nil
        let updateText: String = source.updateText ?? ""
        let hasPassport: Bool = source.passport != nil
        let premiumBlocked: Bool = !source.showsPremium
        let hasStars: Bool = source.stars != nil
        let hasTon: Bool = source.ton != nil
        let hasDictator: Bool = source.dictatorStatus != nil
        let dictatorText: String = source.dictatorStatus ?? ""
        let rounded: Bool = theme.colors.listBackground != theme.colors.background
        let walletTitle: String = L.account.viewControllerMoney
        let tonTitle: String = L.account.viewControllerGramEarnings
        let dictatorTitle: String = L.accountViewController.dictator
        var record: [String: Value] = [:]
        record["ready"] = .bool(true)
        record["g"] = .int(generation)
        record["user"] = .bool(false)
        record["premium"] = .bool(showsStatus)
        record["statusSet"] = .bool(statusSet)
        record["show2Fa"] = .bool(source.protectsAccount)
        record["support"] = .bool(context.isSupport)
        record["canAdd"] = .bool(canAdd)
        record["wallet"] = .bool(source.showsWallet)
        record["walletTitle"] = .string(walletTitle)
        record["walletText"] = .string(walletText)
        record["hasProxy"] = .bool(hasProxy)
        record["proxy"] = .string(proxyText)
        record["notificationsDenied"] = .bool(source.notificationsDenied)
        record["lockdown"] = .bool(source.lockdown)
        record["lockdownText"] = .string(lockdownText)
        record["sessions"] = .int(source.sessions)
        record["language"] = .string(source.language)
        record["filters"] = .bool(true)
        record["update"] = .bool(hasUpdate)
        record["updateText"] = .string(updateText)
        record["passport"] = .bool(hasPassport)
        record["premiumBlocked"] = .bool(premiumBlocked)
        record["stars"] = .bool(hasStars)
        record["starsText"] = .string(starsText)
        record["ton"] = .bool(hasTon)
        record["tonTitle"] = .string(tonTitle)
        record["tonText"] = .string(tonText)
        record["dictator"] = .bool(hasDictator)
        record["dictatorTitle"] = .string(dictatorTitle)
        record["dictatorText"] = .string(dictatorText)
        record["version"] = .string(APP_VERSION_STRING)
        record["rounded"] = .bool(rounded)
        if let peer = headerPeer {
            record["user"] = .bool(true)
            record["header"] = headerRecord(peer)
        }
        var accounts: [Value] = []
        var bots: [Value] = []
        var botIcons: [String: CGImage] = [:]
        var liveAccounts: Set<Int64> = []
        for info in source.accounts {
            let id = info.account.id.int64
            liveAccounts.insert(id)
            images.avatars(for: info.account).update([info.peer])
            if unreadDisposables[id] == nil {
                unreadDisposables[id] = (AppActions.perform(.settingsAccountUnreadCount, context, info.account) ?? .single(0)).start(next: { [weak self] count in
                    self?.setUnreadCount(count, account: id)
                })
            }
            let unread = unreadCounts[id] ?? 0
            let trustLabel: String
            if info.peer.isScam {
                trustLabel = L.voiceOver.commonScam
            } else if info.peer.isFake {
                trustLabel = L.voiceOver.commonFake
            } else if info.peer.isVerified || info.peer.verificationIconFileId != nil {
                trustLabel = L.voiceOver.commonVerified
            } else {
                trustLabel = ""
            }
            let title: String = info.peer.compactDisplayTitle + (info.account.testingEnvironment ? " [🤖]" : "")
            let current: Bool = info.account.id == context.account.id
            let markWidth: Double = Double(PremiumStatusControl.controlSize(info.peer, false, left: false)?.width ?? 0)
            let badge: String = unread > 0 ? Int(unread).prettyNumber : ""
            let fields: [String: Value] = [
                "id": .string("\(id)"),
                "avatar": .string(SettingsRootImages.avatarName(account: id, peerId: info.peer.id)),
                "title": .string(title),
                "trustLabel": .string(trustLabel),
                "current": .bool(current),
                "mark": .string(statusName(info.peer, account: id, big: false)),
                "markWidth": .double(markWidth),
                "badge": .string(badge),
            ]
            accounts.append(.record(LoomRecord(fields)))
        }
        for attach in source.bots {
            let id: String = "bot:\(attach.bot.peer.id.toInt64())"
            let icon: String = attach.bot.icons[.macOSSettingsStatic].map { "\(id):\($0.resource.id.stringRepresentation)" } ?? "bot:cap"
            let isNew: Bool = attach.bot.flags.contains(.notActivated) || attach.bot.flags.contains(.showInSettingsDisclaimer)
            botIcons[icon] = attach.icon
            let fields: [String: Value] = [
                "id": .string(id),
                "title": .string(attach.bot.shortName),
                "icon": .string(icon),
                "isNew": .bool(isNew),
            ]
            bots.append(.record(LoomRecord(fields)))
        }
        for id in unreadDisposables.keys where !liveAccounts.contains(id) {
            unreadDisposables.removeValue(forKey: id)?.dispose()
            unreadCounts[id] = nil
        }
        record["accounts"] = .list(accounts)
        record["bots"] = .list(bots)
        images.setBotIcons(botIcons)
        return .record(LoomRecord(record))
    }

    func showStatusPopover() {
        guard let peer = headerPeer, peer.isPremium, let anchor = loomView?.popoverAnchor(id: "info-status") else { return }
        setStatus(anchor, peer)
    }

    private func open(_ id: String) {
        switch id {
        case "info-status":
            showStatusPopover()
            return
        case "headerEdit":
            openEditAccount()
            return
        case "headerQr":
            openQrStudio(anchorId: "account-qr-code")
            return
        default:
            break
        }
        if id == "info-avatar", let peer = headerPeer {
            if let story = headerStory, story.storyCount > 0 {
                openStory(.init(peerId: peer.id, id: nil, messageId: nil, takeControl: { [weak self] _, _, _ in
                    self?.loomView?.interactionView(id: "info-avatar")
                }))
            } else {
                openHeaderPhoto()
            }
            return
        }
        guard let source, let action = SettingsRootAction.resolve(id, source: source) else { return }
        perform(action)
    }

    private func menu(_ id: String) {
        guard let screen else { return }
        if id == "info-avatar", let story = headerStory, story.storyCount > 0 {
            screen.showContextMenu([ContextMenuItem(L.peerInfo.contextOpenPhoto, handler: { [weak self] in
                self?.openHeaderPhoto()
            }, itemImage: MenuAnimation.menu_shared_media.value)])
            return
        }
        guard id.hasPrefix("account:"), let source, case let .account(info)? = SettingsRootAction.resolve(id, source: source) else { return }
        let items = accountMenuItems(info)
        if !items.isEmpty {
            screen.showContextMenu(items)
        }
    }

    private func headerRecord(_ peer: TelegramUser) -> Value {
        let account = context.account.id.int64
        images.avatars(for: context.account).update([peer])
        let phone = peer.phone.map { AppActions.perform(.settingsFormatPhoneNumber, context, $0) ?? $0 } ?? ""
        let username = peer.username.flatMap { $0.isEmpty ? nil : "@\($0)" } ?? ""
        return .record([
            "title": .string(peer.displayTitle),
            "details": .string([phone, username].filter { !$0.isEmpty }.joined(separator: "\n")),
            "avatar": .string(SettingsRootImages.avatarName(account: account, peerId: peer.id)),
            "avatarLabel": .string(L.voiceOver.commonPhotoOf(peer.displayTitle)),
            "video": .string(headerVideo.map { "settingsRootVideo:\($0.resource.id.stringRepresentation)" } ?? ""),
            "premium": .bool(peer.isPremium),
            "mark": .string(statusName(peer, account: account, big: true)),
            "markWidth": .double(Double(PremiumStatusControl.controlSize(peer, true, left: false)?.width ?? 0)),
            "story": storyRecord(),
        ])
    }

    private func storyRecord() -> Value {
        guard let story = headerStory, story.storyCount > 0 else { return .null }
        var record: [String: Value] = [
            "count": .int(story.storyCount), "unseen": .int(story.unseenCount),
            "active": .bool(story.hasUnseen || story.hasUnseenCloseFriends),
            "close": .bool(story.hasUnseenCloseFriends), "live": .bool(story.hasLiveItems),
        ]
        if theme.colors.parent.isMonochrome {
            let muted = Value.string(LoomContextMenuRecords.hex(theme.colors.darkGrayText))
            record["colors"] = .list([.string("accent"), muted])
            record["closeColors"] = .list([muted, .string("accent")])
            record["liveColors"] = .list([.string("accent"), .string("accent")])
        }
        return .record(LoomRecord(record))
    }

    private func statusName(_ peer: Peer, account: Int64, big: Bool) -> String {
        "settingsRootStatus:\(account):\(peer.id.toInt64()):\(big ? 1 : 0):\(generation):\(peer.isPremium):\(peer.isVerified):\(peer.isScam):\(peer.isFake):\(String(describing: peer.emojiStatus))"
    }

    private func statusLayer(_ element: Element) -> LoomHostedLayer? {
        let parts = element.style.image.split(separator: ":")
        guard parts.count >= 5, parts[0] == "settingsRootStatus", let accountId = Int64(parts[1]), let peerId = Int64(parts[2]) else { return nil }
        let account: Account
        if accountId == context.account.id.int64 {
            account = context.account
        } else {
            guard let info = source?.account(id: accountId) else { return nil }
            account = info.account
        }
        guard let peer = images.avatars(for: account).peer(PeerId(peerId)) else { return nil }
        return LoomEmojiStatusLayer(peer: peer, account: account, context: context, isBig: parts[3] == "1", selected: parts.last == "selected")
    }

    private func watchHeaderVideo() {
        headerVideo = nil
        guard let peer = headerPeer else {
            peerPhotosDisposable.set(nil)
            return
        }
        headerVideo = syncPeerPhotos(peerId: peer.id).first?.value.image.videoRepresentations.last
        peerPhotosDisposable.set((peerPhotos(context: context, peerId: peer.id) |> deliverOnMainQueue).start(next: { [weak self] photos in
            guard let self, self.headerPeer?.id == peer.id else { return }
            let video = photos.first?.value.image.videoRepresentations.last
            guard self.headerVideo?.resource.id != video?.resource.id else { return }
            self.headerVideo = video
            self.publish()
        }))
    }

    private func media(_ element: Element) -> LoomNativeControl? {
        guard element.style.image.hasPrefix("settingsRootVideo:"), let video = headerVideo else { return nil }
        let control = SettingsRootAvatarVideo(context: context, video: video, headerIsVisible: { [weak self] in
            guard let view = self?.loomView, let header = view.element(id: "info"), let scroll = view.firstScroll() else { return false }
            let viewport = view.rect(of: scroll).intersection(view.visibleRect)
            return !view.rect(of: header).intersection(viewport).isEmpty
        })
        avatarVideoControl = control
        return control
    }

    private func openHeaderPhoto() {
        guard let peer = headerPeer, peer.largeProfileImage != nil else { return }
        AppActions.perform(.settingsShowPhotosGallery, context, (peer.id, SettingsRootLoom.headerStableId, self))
    }

    func contentInteractionView(for stableId: AnyHashable, animateIn: Bool) -> NSView? {
        guard stableId == SettingsRootLoom.headerStableId else { return nil }
        return loomView?.interactionView(id: "info-avatar")
    }

    func interactionControllerDidFinishAnimation(interactive: Bool, for stableId: AnyHashable) {}
    func addAccesoryOnCopiedView(for stableId: AnyHashable, view: NSView) { avatarVideoControl?.seekToStart() }
    func videoTimebase(for stableId: AnyHashable) -> CMTimebase? { nil }
    func applyTimebase(for stableId: AnyHashable, timebase: CMTimebase?) {}

    private func playStatusEffect() {
        guard let view = loomView, view.window != nil, let header = view.element(id: "info"),
              view.rect(of: header).intersects(view.bounds), !context.isLite(.emoji_effects),
              let status = context.reactions.interactiveStatus, let fileId = status.fileId else { return }
        DispatchQueue.main.async { [weak self, weak view] in
            guard let self, let view, let anchor = view.interactionView(id: "info-status") else { return }
            let play = { [weak self, weak view] in
                guard let self, let view else { return }
                view.setInteractionHidden(false, id: "info-status")
                guard let anchor = view.interactionView(id: "info-status") else { return }
                let layer = view.element(id: "info-status")?.renderObject as? CALayer
                layer?.animateScaleSpring(from: 0.1, to: 1, duration: 0.3, bounce: true)
                let frame = anchor.frame
                let effect = CustomReactionEffectView(frame: NSRect(x: frame.midX - 80, y: frame.midY - 80, width: 160, height: 160), context: self.context, fileId: fileId)
                effect.isEventLess = true
                effect.triggerOnFinish = { [weak view = effect as NSView] in view?.removeFromSuperview() }
                view.addSubview(effect)
            }
            if let from = status.rect {
                view.setInteractionHidden(true, id: "info-status")
                let sticker = InlineStickerItemLayer(account: self.context.account, inlinePacksContext: self.context.inlinePacksContext, emoji: .init(fileId: fileId, file: nil, emoji: ""), size: anchor.frame.size)
                let to = anchor.convert(anchor.bounds, to: nil)
                parabollicReactionAnimation(sticker, fromPoint: CGPoint(x: from.midX, y: from.midY), toPoint: CGPoint(x: to.midX, y: to.midY), window: self.context.window, completion: { _ in
                    DispatchQueue.main.async {
                        play()
                        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .default)
                    }
                })
            } else {
                play()
            }
        }
    }
}

func settingsRootWalletBalanceText(_ balance: Int64?) -> String {
    guard let balance, balance > 10_000_000 else { return "" }
    var text = formatTonAmountText(balance)
    if let decimalRange = text.range(of: walletDecimalSeparator) {
        let fractionalDigitsCount = text[decimalRange.upperBound...].count
        text += String(repeating: "0", count: max(0, 2 - fractionalDigitsCount))
    } else {
        text += walletDecimalSeparator + "00"
    }
    return text
}

private final class SettingsRootAvatarVideo: NSView, LoomNativeControl {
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

final class SettingsRootImages: LoomImageSource {
    private static let prefix = "settingsRoot:"
    private static let avatarPrefix = "settingsRoot:avatar:"
    private static let drawnUpright: Set<String> = ["notificationsDenied", "lockdown"]
    private let fallback: LoomImageSource?
    private var cache: [String: CGImage] = [:]
    private var botIcons: [String: CGImage] = [:]
    private var avatars: [Int64: LoomPeerAvatars] = [:]

    init(fallback: LoomImageSource?) {
        self.fallback = fallback
    }

    static func avatarName(account: Int64, peerId: PeerId) -> String {
        avatarPrefix + "\(account):" + LoomPeerAvatars.name(peerId)
    }

    func avatars(for account: Account) -> LoomPeerAvatars {
        let id = account.id.int64
        if let current = avatars[id] { return current }
        let created = LoomPeerAvatars(account: account, fallback: nil, placeholderFont: { .avatar($0.width >= 54 ? 22 : .text) })
        avatars[id] = created
        return created
    }

    func reset() {
        cache.removeAll()
    }

    func setBotIcons(_ icons: [String: CGImage]) {
        let removed = Set(botIcons.keys).subtracting(icons.keys)
        if !removed.isEmpty {
            cache = cache.filter { name, _ in
                guard let key = name.split(separator: ":", maxSplits: 2).last else { return true }
                return !removed.contains(String(key))
            }
        }
        botIcons = icons
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(SettingsRootImages.prefix) || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        !name.hasPrefix(SettingsRootImages.prefix) && fallback?.appliesTransforms(name) == true
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }

    func imageSize(_ name: String, scale: CGFloat) -> CGSize? {
        if name.hasPrefix(SettingsRootImages.avatarPrefix) { return nil }
        guard name.hasPrefix(SettingsRootImages.prefix) else { return fallback?.imageSize(name, scale: scale) }
        if let cached = cache[name] {
            let factor = max(1, scale)
            return CGSize(width: CGFloat(cached.width) / factor, height: CGFloat(cached.height) / factor)
        }
        let parts = name.split(separator: ":", maxSplits: 2).map(String.init)
        guard parts.count == 3 else { return nil }
        let key = parts[2]
        guard let image = make(key).flatMap({ SettingsRootImages.drawnUpright.contains(key) ? $0 : upright($0) }) else { return nil }
        cache[name] = image
        let factor = max(1, scale)
        return CGSize(width: CGFloat(image.width) / factor, height: CGFloat(image.height) / factor)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard !name.hasPrefix(SettingsRootImages.prefix), let fallback else { return loadImage(name, size: size, scale: scale, update: update) }
        return fallback.appliesTransforms(name) ? fallback.loadImage(name, size: size, scale: scale, options: options, update: update) : fallback.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix(SettingsRootImages.avatarPrefix) {
            let rest = name.dropFirst(SettingsRootImages.avatarPrefix.count)
            guard let colon = rest.firstIndex(of: ":"), let account = Int64(rest[rest.startIndex..<colon]), let avatars = avatars[account] else {
                update(nil, false)
                return nil
            }
            return avatars.loadImage(String(rest[rest.index(after: colon)...]), size: size, scale: scale, update: update)
        }
        guard name.hasPrefix(SettingsRootImages.prefix) else { return fallback?.loadImage(name, size: size, scale: scale, update: update) }
        if let cached = cache[name] {
            update(cached, false)
            return nil
        }
        let parts = name.split(separator: ":", maxSplits: 2).map(String.init)
        guard parts.count == 3 else { update(nil, false); return nil }
        let key = parts[2]
        let image = make(key).flatMap { SettingsRootImages.drawnUpright.contains(key) ? $0 : upright($0) }
        if let image { cache[name] = image }
        update(image, false)
        return nil
    }

    private func make(_ key: String) -> CGImage? {
        let icons = theme.icons
        if key.hasPrefix("bot:") {
            if let decoded = botIcons[key] {
                let image = NSImage(cgImage: decoded, size: CGSize(width: decoded.width, height: decoded.height))
                return generateSettingsIcon(image.precomposed(flipVertical: true, scale: System.backingScale))
            }
            return TelegramThemeHooks.shared.image(.iconSettingsBotCap).precomposed(flipVertical: true, scale: System.backingScale)
        }
        switch key {
        case "headerNext": return icons.generalNext
        case "settingsGeneral": return icons.settingsGeneral
        case "settingsGeneralActive": return icons.settingsGeneralActive
        case "settingsStories": return icons.settingsStories
        case "settingsStoriesActive": return icons.settingsStoriesActive
        case "settingsProxy": return icons.settingsProxy
        case "settingsProxyActive": return icons.settingsProxyActive
        case "settingsStickers": return icons.settingsStickers
        case "settingsStickersActive": return icons.settingsStickersActive
        case "settingsNotifications": return icons.settingsNotifications
        case "settingsNotificationsActive": return icons.settingsNotificationsActive
        case "settingsLanguage": return icons.settingsLanguage
        case "settingsLanguageActive": return icons.settingsLanguageActive
        case "settingsAppearance": return icons.settingsAppearance
        case "settingsAppearanceActive": return icons.settingsAppearanceActive
        case "settingsSecurity": return icons.settingsSecurity
        case "settingsSecurityActive": return icons.settingsSecurityActive
        case "settingsStorage": return icons.settingsStorage
        case "settingsStorageActive": return icons.settingsStorageActive
        case "settingsSessions": return icons.settingsSessions
        case "settingsSessionsActive": return icons.settingsSessionsActive
        case "settingsPassport": return icons.settingsPassport
        case "settingsPassportActive": return icons.settingsPassportActive
        case "settingsPremium": return icons.settingsPremium
        case "settingsBusiness": return icons.settingsBusiness
        case "settingsBusinessActive": return icons.settingsBusinessActive
        case "settingsGiftPremium": return icons.settingsGiftPremium
        case "settingsStars": return icons.settingsStars
        case "settingsWallet": return icons.settingsWallet
        case "settingsWalletActive": return icons.settingsWalletActive
        case "settingsFaq": return icons.settingsFaq
        case "settingsFaqActive": return icons.settingsFaqActive
        case "settingsAskQuestion": return icons.settingsAskQuestion
        case "settingsAskQuestionActive": return icons.settingsAskQuestionActive
        case "settingsFilters": return icons.settingsFilters
        case "settingsFiltersActive": return icons.settingsFiltersActive
        case "settingsUpdate": return icons.settingsUpdate
        case "settingsUpdateActive": return icons.settingsUpdateActive
        case "account_set_status": return icons.account_set_status
        case "account_change_status": return icons.account_change_status
        case "account_settings_set_password": return icons.account_settings_set_password
        case "account_add_account": return icons.account_add_account
        case "profileColor": return TelegramThemeHooks.shared.image(.iconChannelFeatureCover).precomposed(theme.colors.accent, flipVertical: true)
        case "money": return settingsMoneyIcon().map { theme.colors.parent.isMonochrome ? monochromeIcon($0) : $0 }
        case "notificationsDenied":
            let warningIcon = TelegramThemeHooks.shared.image(.iconMessageSentFailed).precomposed()
            return theme.colors.parent.isMonochrome ? monochromeIcon(warningIcon) : warningIcon
        case "lockdown": return lockdownShieldImage()
        case "dictator": return SettingsDictatorHooks.shared.icon().map { theme.colors.parent.isMonochrome ? monochromeIcon($0) : $0 } ?? icons.settingsAskQuestion
        default: return nil
        }
    }

    private func upright(_ image: CGImage) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return image }
        ctx.translateBy(x: 0, y: CGFloat(image.height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return ctx.makeImage()
    }
}

func lockdownShieldImage() -> CGImage? {
    if #available(macOS 11.0, *), let image = NSImage(systemSymbolName: "lock.shield.fill", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 15, weight: .semibold)) {
        return image.precomposed(theme.colors.accent)
    }
    return nil
}

func settingsMoneyIcon() -> CGImage? {
    guard let image = NSImage(named: "Icon_SettingsMoney")?.copy() as? NSImage else {
        return nil
    }
    image.size = NSMakeSize(24, 24)
    return image.precomposed(flipVertical: true)
}
