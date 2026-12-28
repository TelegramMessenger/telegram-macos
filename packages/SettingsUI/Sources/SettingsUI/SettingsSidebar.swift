import ChatModeTypes
import InlineStickerLayer
import Foundation
import PlatformServices
import AppAnalytics
import InAppSettings
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend
import TelegramMedia
import Postbox
import TelegramTheme
import TelegramContext
import TelegramUtils
import CurrencyFormat
import FeatureNavigation
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import LoomTelegram

func attachAccountPicker<Context: AccountContextProtocol>(_ context: Context, screen: LoomScreenController, images: LoomImageSource) {
    let data = SettingsRootData(context: context)
    let root = screen.hostObject("settings.sidebar") { SettingsRootLoom(context: context, data: data, fallback: images) }
    root.attach(screen)
    data.combineSettings()
}

final class SettingsRootHost: LoomBoundLibrary {
    private let context: any AccountContextProtocol
    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        self.context = context
    }
    func attach(_ screen: LoomScreenController) { attachSettingsRoot(context, screen) }
}

func attachSettingsRoot(_ context: some AccountContextProtocol, _ screen: LoomScreenController) {
    let data = screen.hostObject("settings.root") { SettingsRootData(context: context) }
    let root = screen.hostObject("settings.sidebar") { SettingsRootLoom(context: context, data: data) }
    root.attach(screen)
    screen.barHeight = 0
    screen.insets = .init()
    screen.hostedEscape = { context.layout == .minimisize ? .invoked : root.handleEscape() }
    screen.onEvent = { [weak screen] event, args in
        guard let screen else { return }
        switch event {
        case "attach":
            data.start()
            root.start()
        case "prepare":
            data.pollNotificationStatus.set(true)
            LoomShareArtwork.preload(context.engine)
        case "refresh": data.refresh()
        case "activate":
            screen.observeNavigation(context.bindings.rootNavigation()) {
                let navigation = context.bindings.rootNavigation()
                if navigation.isMainStack { root.select(openedController: navigation.controller) }
            }
            root.viewDidAppear()
            context.window.set(.Escape, nil, with: screen, priority: .low) { [weak screen] _ in screen?.escapeKeyAction() ?? .invokeNext }
            context.starsContext.load(force: true)
            context.tonContext.load(force: true)
        case "hide":
            data.pollNotificationStatus.set(false)
            screen.window?.removeAllHandlers(for: screen)
            root.viewWillDisappear()
        case "focus": _ = root.focusSearch(animated: true, text: args.first?.asString)
        case "scroll": screen.handle("scrollUp", [.int(Platform.current.input.currentEvent?.clickCount ?? 0), .bool(context.isSupport)], directInput: true)
        default: break
        }
    }
}
final class SettingsRootLoom<Context: AccountContextProtocol>: InteractionContentViewProtocol, LoomAppDataHost {
    let context: Context
    let data: SettingsRootData<Context>
    var modalNavigation: LoomNavigationHost? {
        guard let navigation = screen?.navigationController, navigation.modal != nil else { return nil }
        return navigation
    }
    let images: SettingsRootImages
    private var isSearching = false
    private let searchKeyboard = SettingsSearchKeyboard()
    private let sidebarDisposable = MetaDisposable()
    private var folders: Value = .null
    private lazy var backing = PlatformWindowWatch([.scale]) { [weak self] _ in self?.updateBackingScale() }
    private var headerVideo: TelegramMediaImage.VideoRepresentation?
    private var statusEffectSeq = 0
    private var statusEffectUpdate: ((Value) -> Void)?
    private var statusFlightOverlay: LoomWindowOverlay?
    private weak var avatarVideoLayer: SettingsRootAvatarVideoLayer?
    private let peerPhotosDisposable = MetaDisposable()
    private(set) weak var screen: LoomScreenController?
    private var update: ((Value) -> Void)?
    private var record: Value?
    private(set) var source: SettingsRootSource?
    private var unreadCounts: [Int64: Int32] = [:]
    private var unreadDisposables: [Int64: Disposable] = [:]
    private var building = false
    private var themeKey: ObjectIdentifier?
    private var generation = 0
    private let destination = ValuePromise<Value>(.null, ignoreRepeated: true)
    private static var headerStableId: AnyHashable { AnyHashable("settings.header") }
    init(context: Context, data: SettingsRootData<Context>, fallback: LoomImageSource? = nil) {
        self.context = context
        self.data = data
        self.images = SettingsRootImages(fallback: fallback ?? (context as? LoomUIContextProviding)?.loomImages)
    }
    func observe(_ request: LoomReadRequest, call _: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        switch request.operation {
        case .settingsDestination:
            let disposable = destination.get().start(next: update)
            return { disposable.dispose() }
        case .statusEffect:
            statusEffectUpdate = update
            return { [weak self] in self?.statusEffectUpdate = nil }
        case .settingsSidebar:
            self.update = update
            let skin = NotificationCenter.default.addObserver(forName: LoomSkinHost.changed, object: nil, queue: .main) { [weak self] _ in self?.publish() }
            if let record { update(record) }
            let disposable = data.source.start(next: { [weak self] source in
                self?.apply(source)
                self?.screen?.readyOnce()
            })
            return { [weak self] in
                disposable.dispose()
                NotificationCenter.default.removeObserver(skin)
                self?.update = nil
            }
        case .settingsCatalog:
            guard case let .settingsCatalog(mode) = request.fields else { return {} }
            guard mode != "off" else {
                update(.null)
                return {}
            }
            return SettingsAgentSearch.catalog(context: context, data: data, recent: mode == "recent").start(next: update).dispose
        default: return {}
        }
    }
    func perform(_ request: LoomActionRequest, call _: LoomCall) {
        switch request.fields {
        case .statusFlight(let fileId, let rect): presentStatusFlight(fileId: fileId, origin: rect)
        case .openSection(let id, let focus): open(id, focus: focus ?? "")
        case .openSectionScreen(let id): if let id, let controller = LoomScreens.controller(id, context: context, state: id == "settings.general" ? ["tabsHidden": .bool(LoomSkinHost.split?["navigationTabHeight"]?.asInt == 0)] : [:]) as? LoomScreenHost { presentController(controller, main: true) }
        case .searchSettings(let focused, _, _): search(focused: focused)
        case .settingsResponder: updateSearchKeyboard()
        default: break
        }
    }
    func write(_ request: LoomWriteRequest, call: LoomCall) {
        switch request.fields {
        case .openSetting(let rawId, let index):
            guard let id = Int64(rawId) else { return call.reply() }
            SettingsAgentSearch.openResult(context: context, data: data, id: id, index: index, call: call)
        case .openSettingsWallet: openWallet(call: call)
        case .openSettingsHelp(let kind, let fromSearch): openHelp(kind, fromSearch: fromSearch, call: call)
        default: call.fail(.string("unsupported"))
        }
    }
    func attach(_ screen: LoomScreenController) {
        screen.images = images.source
        screen.layers = { [weak self] element in
            self?.videoLayer(element) ?? self?.statusLayer(element)
        }
        screen.set("folders", folders)
        self.screen = screen
        updateBackingScale()
    }
    var loomView: LoomView? { screen?.loomView }
    func start() {
        let preferences = chatListFilterPreferences(engine: context.engine) |> map { folders in
            Value.record([
                "sidebar": .bool(folders.sidebar),
                "count": .int(folders.list.count),
                "firstIsAllChats": .bool(folders.list.first == .allChats),
            ])
        }
        sidebarDisposable.set((preferences |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] folders in
            guard let self else { return }
            self.folders = folders
            self.screen?.set("folders", folders)
        }))
    }

    func modalMorphSource(_ id: String) -> () -> LoomHost? {
        { [weak self] in self?.loomView?.interactionView(id: id) }
    }

    func apply(_ source: SettingsRootSource) {
        let previousPeer = self.source?.user
        self.source = source
        let presentation = theme
        if themeKey != ObjectIdentifier(presentation) {
            themeKey = ObjectIdentifier(presentation)
            generation += 1
        }
        if previousPeer?.id != source.user?.id || previousPeer?.photo != source.user?.photo {
            watchHeaderVideo()
        }
        publish()
        if let peer = self.source?.user, previousPeer?.emojiStatus != peer.emojiStatus {
            playStatusEffect()
        }
    }

    private func publish() {
        guard let source else { return }
        let record = makeRecord(source)
        self.record = record
        update?(record)
    }

    func select(openedController controller: LoomScreenHost) {
        if settingsProfile(controller)?.peerId == context.peerId {
            destination.set(.record(["ownProfile": .bool(true)]))
        } else if let screenId = (controller as? LoomScreenController)?.screenId {
            destination.set(.record(["screen": .string(screenId)]))
        } else if let controller = (controller as? LoomScreenController)?.pageSession as? any ChatPane {
            switch controller.mode {
            case .customChatContents, .customLink:
                destination.set(.record(["businessChat": .bool(true)]))
            default:
                break
            }
        } else {
            destination.set(.null)
        }
    }

    var searchField: LoomSearchField? {
        guard let view = loomView, let element = view.element(id: "search") else { return nil }
        return view.searchField(for: element)
    }

    func focusSearch(animated: Bool, text: String? = nil) -> Bool {
        guard let field = searchField else { return false }
        screen?.set("searchAnimated", .bool(animated))
        defer { screen?.set("searchAnimated", .bool(true)) }
        field.change(state: .focus, animated: animated)
        if let text { field.setString(text) }
        return true
    }

    func handleEscape() -> KeyHandlerResult {
        guard let field = searchField else { return .rejected }
        return handleSearchEscape(field, editor: false) ? .invoked : .rejected
    }

    private func handleSearchEscape(_ field: LoomSearchField, editor: Bool) -> Bool {
        guard let view = loomView, view.handle("searchEscape", [
            .bool(field.state == .focus), .bool(!field.query.isEmpty), .bool(editor), .bool(Platform.hasBackButton),
        ], directInput: true) else { return false }
        return view.value(of: "searchEscapeHandled")?.isTruthy == true
    }

    func viewDidAppear() {
        updateBackingScale()
        backing.watch(loomView?.hostWindow)
    }

    func viewWillDisappear() {
        data.searchRequest.set(nil)
        searchKeyboard.deactivate()
    }

    func search(focused: Bool) {
        data.searchRequest.set(nil)
        guard focused != isSearching else { return }
        isSearching = focused
        if focused {
            Analytics.shared.screens.showStandalone(.settingsSearch, owner: self, context: screen?.analyticsContext)
        } else {
            data.catalog.removeAll()
            Analytics.shared.screens.hideStandalone(owner: self)
        }
    }

    func updateSearchKeyboard() {
        guard let window = loomView?.handlerWindow, let field = searchField, field.isResponder else {
            searchKeyboard.deactivate()
            return
        }
        searchKeyboard.activate(in: window, input: field.textInput, submit: { [weak self] in self?.screen?.returnKeyAction() ?? .rejected }) { [weak self, weak field] in
            field.map { _ = self?.handleSearchEscape($0, editor: true) }
        }
    }

    private func updateBackingScale() {
        screen?.set("backingScale", .double(Double(loomView?.backingScaleFactor ?? System.backingScale)))
    }

    deinit {
        sidebarDisposable.dispose()
        peerPhotosDisposable.dispose()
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

    private struct Bot: Encodable {
        let id, title: String
        let icon: String?
        let iconReady: Bool
        let username: String?
        let inSettings, notActivated, disclaimer: Bool
    }

    private func makeRecord(_ source: SettingsRootSource) -> Value {
        building = true
        defer { building = false }
        let picker = source.accountPicker
        var record: [String: Value] = [
            "ready": .bool(true),
            "skin": TelegramSkins.shared.settings,
            "modal": .bool(modalNavigation != nil),
            "g": .int(generation),
            "isPremium": .bool(source.isPremium),
            "accountProtection": ["setupRequested": .bool(source.passwordSetupRequested),
                                  "passwordNotConfigured": .bool(source.passwordNotConfigured)],
            "support": .bool(context.isSupport),
            "walletInstalled": .bool(source.walletInstalled),
            "walletAvailable": .bool(source.walletAvailable),
            "testingEnvironment": .bool(source.testingEnvironment),
            "decimalSeparator": .string(walletDecimalSeparator),
            "groupingSeparator": .string(walletGroupingSeparator),
            "notifications": .string(String(describing: source.notifications)),
            "lockdown": .bool(source.lockdown),
            "sessions": .int(source.sessions),
            "language": .string(source.language),
            "hasPassport": .bool(source.hasPassport),
            "premiumBlocked": .bool(picker.premiumBlocked),
            "starsBlocked": .bool(source.starsBlocked),
            "liteEmojiEffects": .bool(context.isLite(.emoji_effects)),
        ]
        record["monochrome"] = .bool(theme.colors.parent.isMonochrome)
        record["header"] = source.user.map(headerRecord)
        record["accountPicker"] = ["currentId": .string(String(picker.current.int64)),
                                   "hiddenChatsPrivate": .bool(picker.hiddenChatsPrivate),
                                   "normalLimit": .int(normalAccountsLimit), "premiumBlocked": .bool(picker.premiumBlocked)]
        record["dictator"] = source.dictator
        record["proxy"] = ["servers": .int(source.proxy.servers), "enabled": .bool(source.proxy.enabled), "status": .string(source.proxy.status)]
        record["walletBalance"] = source.walletBalance.map { .string(String($0)) }
        if let stars = source.stars {
            record["stars"] = .record(["units": .int(Int(stars.value)), "nanos": .int(Int(stars.nanos))])
        }
        record["nanotons"] = source.ton.map { .int(Int($0.value)) }
        record["hasTonTransactions"] = .bool(source.hasTonTransactions)
        var botIcons: [String: LoomPixelImage] = [:]
        var liveAccounts: Set<Int64> = []
        record["accounts"] = .list((picker.support ? [] : picker.accounts).map { info in
            let id = info.account.id
            guard picker.canManage(id) else { return ["id": .string(String(id.int64)), "premium": .bool(info.peer.isPremium)] }
            liveAccounts.insert(id.int64)
            return accountRecord(info)
        })
        let bots = source.attachedBots.map { attach in
            let bot = attach.bot
            let id = "bot:\(bot.peer.id.toInt64())"
            let icon = bot.icons[.macOSSettingsStatic].map { "\(id):\($0.resource.id.stringRepresentation)" }
            if let icon { botIcons[icon] = attach.icon }
            return Bot(id: id, title: bot.shortName, icon: icon, iconReady: attach.icon != nil, username: bot.peer.addressName,
                       inSettings: bot.flags.contains(.showInSettings), notActivated: bot.flags.contains(.notActivated), disclaimer: bot.flags.contains(.showInSettingsDisclaimer))
        }
        for id in unreadDisposables.keys where !liveAccounts.contains(id) {
            unreadDisposables.removeValue(forKey: id)?.dispose()
            unreadCounts[id] = nil
        }
        record["bots"] = try? LoomValueEncoder.encode(bots)
        images.setBotIcons(botIcons)
        return .record(LoomRecord(record))
    }

    func showStatusPopover() {
        guard let peer = source?.user, peer.isPremium, let anchor = loomView?.popoverAnchor(id: "info-status") else { return }
        setStatus(anchor, peer)
    }

    func open(_ id: String, focus: String) {
        switch id {
        case "dismissModal":
            modalNavigation?.modal?.close()
        case "scrollToTop":
            screen?.pageScrollToTop(animated: true, completion: { _ in })
        case "developer":
            LoomScreens.open("settings.developer", context: context, presentation: .push)
        case "searchFocus":
            _ = focusSearch(animated: true)
        case "searchDismiss":
            searchField?.cancel(true)
        case "searchClearAndDismiss":
            guard let field = searchField else { return }
            field.setString("")
            field.cancel(true)
        case "skin":
            LoomSkinHost.slot?("settings", context)
        case "info-status":
            showStatusPopover()
        case "headerLogout":
            LoomScreens.present("settings.logout", context: context, source: loomView.map { .element("account-edit", in: $0) } ?? .automatic)
        case "headerEdit":
            openEditAccount()
        case "headerQr":
            openQrStudio(anchorId: "account-qr-code")
        case "info-photo":
            openHeaderPhoto()
        case "info-story":
            guard let peer = source?.user else { return }
            openStory(.init(peerId: peer.id, id: nil, messageId: nil, transitionSlot: { [weak self] _, _, _ in
                self?.loomView?.interactionView(id: "info-avatar").map(ObjectIdentifier.init)
            }))
        default:
            guard let source, let action = SettingsRootAction.resolve(id, source: source) else { return }
            perform(action, focus: focus)
        }
    }

    private func peerFields(_ peer: Peer, account: Account, big: Bool) -> [String: Value] {
        let id = account.id.int64
        images.avatars(for: account).update([peer])
        let status = peer.emojiStatus
        var fields: [String: Value] = [
            "avatar": .string(SettingsRootImages.avatarName(account: id, peerId: peer.id)),
            "premium": .bool(peer.isPremium), "verified": .bool(peer.isVerified), "scam": .bool(peer.isScam), "fake": .bool(peer.isFake),
            "emojiStatusId": status.map { .string(String($0.fileId)) } ?? .null,
            "emojiStatusExpiry": status?.expirationDate.map { .int(Int($0)) } ?? .null,
            "statusKey": .string("\(id):\(peer.id.toInt64())"),
            "markWidth": .double(Double(PremiumStatusControl.controlSize(peer, big, left: false)?.width ?? 0)),
        ]
        if case let .starGift(giftId, _, _, _, _, innerColor, _, _, _)? = status?.content {
            fields["emojiStatusGiftId"] = .string(String(giftId))
            fields["emojiStatusGiftColor"] = .int(Int(innerColor))
        }
        if let user = peer as? TelegramUser {
            fields["user"] = .record(LoomPeerRecord.user(user))
        } else {
            fields["title"] = .string(peer.compactDisplayTitle)
        }
        return fields
    }

    private func headerRecord(_ peer: TelegramUser) -> Value {
        var fields = peerFields(peer, account: context.account, big: true)
        fields["emojiStatus"] = .bool(peer.emojiStatus != nil)
        fields["video"] = .string(headerVideo?.resource.id.stringRepresentation ?? "")
        fields["story"] = storyRecord()
        fields["username"] = peer.username.map(Value.string) ?? .null
        return .record(fields)
    }

    private func accountRecord(_ info: AccountWithInfo) -> Value {
        let id = info.account.id.int64
        var fields = peerFields(info.peer, account: info.account, big: false)
        if unreadDisposables[id] == nil {
            unreadDisposables[id] = (AppActions.perform(.featureAccountUnreadCount, context, info.account) ?? .single(0)).start(next: { [weak self] count in
                self?.setUnreadCount(count, account: id)
            })
        }
        fields["id"] = .string(String(id))
        fields["testing"] = .bool(info.account.testingEnvironment)
        fields["verificationIcon"] = .bool(info.peer.verificationIconFileId != nil)
        fields["unread"] = .int(Int(unreadCounts[id] ?? 0))
        return .record(fields)
    }

    private func storyRecord() -> Value {
        guard let story = source?.story else { return .null }
        return [
            "count": .int(story.storyCount), "unseen": .int(story.unseenCount),
            "hasUnseen": .bool(story.hasUnseen),
            "close": .bool(story.hasUnseenCloseFriends), "live": .bool(story.hasLiveItems),
        ]
    }

    private func statusLayer(_ element: any LoomMediaSlot) -> LoomHostedLayer? {
        let parts = element.image.split(separator: ":")
        guard parts.count >= 5, parts[0] == "settingsRootStatus", let accountId = Int64(parts[1]), let peerId = Int64(parts[2]) else { return nil }
        let account: Account
        if accountId == context.account.id.int64 {
            account = context.account
        } else {
            guard let info = source?.accountPicker.account(id: accountId) else { return nil }
            account = info.account
        }
        guard let peer = images.avatars(for: account).peer(PeerId(peerId)) else { return nil }
        return LoomEmojiStatusLayer(peer: peer, account: account, context: context, isBig: parts[3] == "1", selected: parts.last == "selected")
    }

    private func watchHeaderVideo() {
        headerVideo = nil
        guard let peer = source?.user else {
            peerPhotosDisposable.set(nil)
            return
        }
        headerVideo = cachedPeerPhotos(account: context.account.id, peerId: peer.id)?.first?.image.videoRepresentations.last
        peerPhotosDisposable.set((peerPhotos(context: context, peerId: peer.id) |> deliverOnMainQueue).start(next: { [weak self] photos in
            guard let self, self.source?.user?.id == peer.id else { return }
            let video = photos.first?.image.videoRepresentations.last
            guard self.headerVideo?.resource.id != video?.resource.id else { return }
            self.headerVideo = video
            self.publish()
        }))
    }

    private func videoLayer(_ element: any LoomMediaSlot) -> LoomHostedLayer? {
        let key = element.image.split(separator: ":", maxSplits: 2)
        guard key.count == 3, key[0] == "settingsRootVideo", let video = headerVideo,
              key[2] == video.resource.id.stringRepresentation else { return nil }
        let layer = SettingsRootAvatarVideoLayer(context: context, video: video, visibleAncestorID: String(key[1]))
        avatarVideoLayer = layer
        return layer
    }

    private func openHeaderPhoto() {
        guard let peer = source?.user, peer.largeProfileImage != nil else { return }
        context.openGallery(.photos(peer.id, stableId: SettingsRootLoom.headerStableId), from: self)
    }

    func contentInteractionAnchor(for stableId: AnyHashable, animateIn: Bool) -> InteractionContentAnchor? {
        guard stableId == SettingsRootLoom.headerStableId else { return nil }
        if animateIn { avatarVideoLayer?.seekToStart() }
        return loomView?.interactionView(id: "info-avatar").map { InteractionContentAnchor(host: $0) }
    }

    func interactionControllerDidFinishAnimation(interactive _: Bool, for stableId: AnyHashable) {}

    private func playStatusEffect() {
        guard let view = loomView, view.hostWindow != nil, let header = view.element(id: "info"),
              view.rect(of: header).intersects(view.bounds),
              let status = context.reactions.interactiveStatus, let fileId = status.fileId else { return }
        statusEffectSeq += 1
        let rect = status.rect.map { view.rect($0, fromHost: nil) }
        statusEffectUpdate?(.record([
            "seq": .int(statusEffectSeq),
            "fileId": .string(String(fileId)),
            "rect": rect.map { .list([.double(Double($0.minX)), .double(Double($0.minY)), .double(Double($0.width)), .double(Double($0.height))]) } ?? .null,
        ]))
    }

    func presentStatusFlight(fileId: String, origin: Value) {
        statusFlightOverlay?.close()
        statusFlightOverlay = nil
        guard let view = loomView, let document = SettingsStatusFlight.document,
              let overlay = view.presentWindowOverlay(document, trust: .app) else {
            DispatchQueue.main.async { [weak self] in _ = self?.loomView?.handle("statusLanded") }
            return
        }
        guard let target = overlay.rect(ofElement: "info-status", in: view) else {
            overlay.close()
            DispatchQueue.main.async { [weak self] in _ = self?.loomView?.handle("statusLanded") }
            return
        }
        let context = self.context
        overlay.view.overlayEffects = { [weak flight = overlay.view] name, size in
            let parts = name.split(separator: ":")
            guard let flight, parts.count == 2, let fileId = Int64(parts[1]) else { return nil }
            return parts[0] == "sticker" ? LoomStickerOverlay(fileId, size: size, over: flight, context: context) : FeatureSceneEffectsHooks.reactionOverlay(fileId, size: size, over: flight, context: context)
        }
        overlay.view.onEmit = { [weak self, weak overlay] (name: String, _: [Value]) in
            switch name {
            case "landed":
                DispatchQueue.main.async { _ = self?.loomView?.handle("statusLanded") }
            case "finished":
                overlay?.close()
                if self?.statusFlightOverlay === overlay { self?.statusFlightOverlay = nil }
            default:
                break
            }
        }
        statusFlightOverlay = overlay
        let destination: Value = .list([.double(Double(target.minX)), .double(Double(target.minY)), .double(Double(target.width)), .double(Double(target.height))])
        _ = overlay.view.handle("start", [.string(fileId), SettingsStatusFlight.overlayRect(origin, from: view, to: overlay.view), destination])
    }
}

private enum SettingsStatusFlight {
    static let document = try? LoomScreenSource.bundled(id: "settings.status.flight", bundle: .module).bundledDocument()

    static func overlayRect(_ value: Value, from source: LoomView, to overlay: LoomView) -> Value {
        guard let list = value.asList, list.count == 4 else { return .null }
        let numbers = list.compactMap { $0.asDouble }
        guard numbers.count == 4 else { return .null }
        let rect = overlay.rect(CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3]), fromHost: source)
        return .list([.double(Double(rect.minX)), .double(Double(rect.minY)), .double(Double(rect.width)), .double(Double(rect.height))])
    }
}

final class SettingsRootImages {
    private static let prefix = "settingsRoot:"
    private static let avatarPrefix = "settingsRoot:avatar:"
    private let fallback: LoomImageSource?
    private var botIcons: [String: LoomPixelImage] = [:]
    private var avatars: [Int64: any LoomPeerAvatarSource] = [:]

    init(fallback: LoomImageSource?) { self.fallback = fallback }

    static func avatarName(account: Int64, peerId: PeerId) -> String {
        avatarPrefix + "\(account):" + LoomPeerAvatars.name(peerId)
    }

    func avatars(for account: Account) -> any LoomPeerAvatarSource {
        let id = account.id.int64
        if let current = avatars[id] { return current }
        let created = LoomPeerAvatars.make(account: account, fallback: nil)
        avatars[id] = created
        return created
    }

    func setBotIcons(_ icons: [String: LoomPixelImage]) { botIcons = icons }

    lazy var source = LoomChainedImageSource(.prefix(Self.prefix), fallback: fallback, localSize: { [weak self] name, scale in
        name.hasPrefix(Self.avatarPrefix) ? nil : self?.hosted(name)?.pointSize(scale: max(1, scale))
    }) { [weak self] name, size, scale, _, update in
        self?.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix(SettingsRootImages.avatarPrefix) {
            let rest = name.dropFirst(SettingsRootImages.avatarPrefix.count)
            guard let colon = rest.firstIndex(of: ":"), let account = Int64(rest[rest.startIndex..<colon]), let avatars = avatars[account] else {
                update(nil, false)
                return nil
            }
            return avatars.loadImage(String(rest[rest.index(after: colon)...]), size: size, scale: scale, update: update)
        }
        update(hosted(name), false)
        return nil
    }

    private func hosted(_ name: String) -> LoomPixelImage? {
        guard name.hasPrefix(Self.prefix) else { return nil }
        let parts = name.split(separator: ":", maxSplits: 2)
        return parts.count == 3 ? botIcons[String(parts[2])] : nil
    }
}

private final class SettingsRootAvatarVideoLayer: LoomHostedLayer, LoomSlotLayer {
    private let player: MediaPlayer
    private let surface = MediaPlayerSurface(hidesUntilReady: true)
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

    func updateSlot(_ slot: any LoomMediaSlot, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) { surface.bounds = CGRect(origin: .zero, size: size) }

    func seekToStart() { player.seek(timestamp: 0) }

    func setPlayable(_ playable: Bool) {
        let shouldPlay = playable && host?.hostWindow?.isKeyWindow == true
        guard shouldPlay != isPlaying else { return }
        isPlaying = shouldPlay
        if shouldPlay { player.play() } else { player.pause() }
    }
}
