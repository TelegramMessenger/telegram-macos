import InlineStickerLayer
import Cocoa
import AppAnalytics
import InAppSettings
import LoomAppKit; import FoundationUtils
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramTheme
import TelegramContext
import TelegramUtils
import CurrencyFormat
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import LoomTelegram

func attachAccountPicker<Context: AccountContextProtocol>(_ context: Context, screen: LoomScreenController, images: LoomImageSource) {
    let data = SettingsRootData(context: context)
    let root = screen.hostObject("settings.sidebar") { SettingsRootLoom(context: context, data: data, fallback: images) }
    root.attach(screen)
    data.start()
}

public func settingsRootScreen<Context: AccountContextProtocol>(_ context: Context) -> LoomScreenController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI,
          let screen = LoomScreens.make(settingsLoomScreen("settings.root"), environment: environment, account: context) as? LoomScreenController else { return nil }
    let data = screen.hostObject("settings.root") { SettingsRootData(context: context) }
    let root = screen.hostObject("settings.sidebar") { SettingsRootLoom(context: context, data: data) }
    root.attach(screen)
    screen.barHeight = 0
    screen.insets = NSEdgeInsets()
    screen.hostedEscape = { context.layout == .minimisize ? .invoked : root.handleEscape() }
    screen.onEvent = { [weak screen] event, args in
        guard let screen else { return }
        switch event {
        case "attach":
            data.start()
            root.start()
        case "prepare":
            AppActions.perform(.settingsPrefetchQrStudio, context)
        case "refresh": data.refresh()
        case "activate":
            screen.observeNavigation(context.bindings.rootNavigation()) {
                let navigation = context.bindings.rootNavigation()
                if navigation.isMainStack { root.select(openedController: navigation.controller) }
            }
            screen.navigationController?.updateLocalizationAndTheme(theme: theme)
            root.viewDidAppear()
            context.window.set(handler: { [weak screen] _ in screen?.escapeKeyAction() ?? .invokeNext }, with: screen, for: .Escape, priority: .low)
            context.starsContext.load(force: true)
            context.tonContext.load(force: true)
        case "hide":
            screen.window?.removeAllHandlers(for: screen)
            root.viewWillDisappear()
        case "focus": _ = root.focusSearch(animated: true, text: args.first?.asString)
        case "scroll": screen.handle("scrollUp", [.int(Platform.current.input.nativeEvent?.clickCount ?? 0), .bool(context.isSupport)], directInput: true)
        default: break
        }
    }
    return screen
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
    private var backingObserver: NSObjectProtocol?
    private var headerVideo: TelegramMediaImage.VideoRepresentation?
    private var statusEffectSeq = 0
    private var statusEffectUpdate: ((Value) -> Void)?
    private var statusFlightOverlay: LoomWindowOverlay?
    private weak var avatarVideoLayer: (any SettingsAvatarVideoLayer)?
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
        default: return {}
        }
    }
    func perform(_ request: LoomActionRequest, call _: LoomCall) {
        switch request.fields {
        case .statusFlight(let fileId, let rect): presentStatusFlight(fileId: fileId, origin: rect)
        case .openSection(let id, let focus): open(id, focus: focus ?? "")
        case .openSectionScreen(let id): if let id, let controller = LoomScreens.controller(id, context: context) as? LoomScreenHost { presentController(controller, main: true) }
        case .searchSettings(let focused, _, _): search(focused: focused)
        case .settingsResponder: updateSearchKeyboard()
        default: break
        }
    }
    func write(_ request: LoomWriteRequest, call: LoomCall) {
        switch request.fields {
        case .openSettingsWallet: openWallet(call: call)
        case .openSettingsHelp(let kind, let fromSearch): openHelp(kind, fromSearch: fromSearch, call: call)
        default: call.fail(.string("unsupported"))
        }
    }
    func attach(_ screen: LoomScreenController) {
        screen.images = images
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

    func modalMorphSource(_ id: String) -> () -> NSView? {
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
        } else if let controller = (controller as? LoomScreenController)?.pageSession as? SettingsChatController {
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
            .bool(field.state == .focus), .bool(!field.query.isEmpty), .bool(editor),
        ], directInput: true) else { return false }
        return view.runtime.value(of: "searchEscapeHandled")?.isTruthy == true
    }

    func viewDidAppear() {
        updateBackingScale()
        observeBackingProperties()
    }

    func viewWillDisappear() {
        searchKeyboard.deactivate()
    }

    func search(focused: Bool) {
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
        guard let window = loomView?.window as? Window, let field = searchField, field.isResponder else {
            searchKeyboard.deactivate()
            return
        }
        searchKeyboard.activate(in: window, input: field.textInput) { [weak self, weak field] in
            guard let field else { return }
            _ = self?.handleSearchEscape(field, editor: true)
        }
    }

    private func updateBackingScale() {
        screen?.set("backingScale", .double(Double(loomView?.backingScaleFactor ?? System.backingScale)))
    }

    private func observeBackingProperties() {
        if let backingObserver {
            NotificationCenter.default.removeObserver(backingObserver)
            self.backingObserver = nil
        }
        guard let window = loomView?.window else { return }
        backingObserver = NotificationCenter.default.addObserver(forName: NSWindow.didChangeBackingPropertiesNotification, object: window, queue: .main) { [weak self] _ in
            self?.updateBackingScale()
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
            "giftMarketBuild": .bool(SettingsRootSource.giftMarketBuild),
            "liteEmojiEffects": .bool(context.isLite(.emoji_effects)),
        ]
        record["monochrome"] = .bool(theme.colors.parent.isMonochrome)
        record["header"] = source.user.map(headerRecord)
        record["accountPicker"] = ["currentId": .string(String(picker.current.int64)),
                                   "hiddenChatsPrivate": .bool(picker.hiddenChatsPrivate),
                                   "normalLimit": .int(normalAccountsLimit), "premiumBlocked": .bool(picker.premiumBlocked)]
        record["update"] = source.update
        record["dictator"] = source.dictator
        record["dictatorIcon"] = .bool(SettingsDictatorHooks.shared.icon() != nil)
        record["proxy"] = ["servers": .int(source.proxy.servers), "enabled": .bool(source.proxy.enabled), "status": .string(source.proxy.status)]
        record["walletBalance"] = source.walletBalance.map { .string(String($0)) }
        if let stars = source.stars {
            record["stars"] = .record(["units": .int(Int(stars.value)), "nanos": .int(Int(stars.nanos))])
        }
        record["nanotons"] = source.ton.map { .int(Int($0.value)) }
        record["hasTonTransactions"] = .bool(source.hasTonTransactions)
        var botIcons: [String: CGImage] = [:]
        var liveAccounts: Set<Int64> = []
        record["accounts"] = .list((picker.support ? [] : picker.accounts).map { info in
            let id = info.account.id
            let premium = Value.bool(info.peer.isPremium)
            guard picker.canManage(id) else { return ["id": .string(String(id.int64)), "premium": premium] }
            liveAccounts.insert(id.int64)
            return accountRecord(info, premium: premium)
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

    private func headerRecord(_ peer: TelegramUser) -> Value {
        let account = context.account.id.int64
        images.avatars(for: context.account).update([peer])
        return .record([
            "user": .record(LoomPeerRecord.user(peer)),
            "emojiStatus": .bool(peer.emojiStatus != nil),
            "avatar": .string(SettingsRootImages.avatarName(account: account, peerId: peer.id)),
            "video": .string(headerVideo?.resource.id.stringRepresentation ?? ""),
            "premium": .bool(peer.isPremium), "verified": .bool(peer.isVerified), "scam": .bool(peer.isScam), "fake": .bool(peer.isFake),
            "emojiStatusId": peer.emojiStatus.map { .string(String($0.fileId)) } ?? .null, "emojiStatusExpiry": peer.emojiStatus?.expirationDate.map { .int(Int($0)) } ?? .null,
            "statusKey": .string("\(account):\(peer.id.toInt64())"),
            "markWidth": .double(Double(PremiumStatusControl.controlSize(peer, true, left: false)?.width ?? 0)),
            "story": storyRecord(),
            "username": peer.username.map(Value.string) ?? .null,
        ])
    }

    private func accountRecord(_ info: AccountWithInfo, premium: Value) -> Value {
        let id = info.account.id.int64
        let peer = info.peer
        images.avatars(for: info.account).update([peer])
        if unreadDisposables[id] == nil {
            unreadDisposables[id] = (AppActions.perform(.settingsAccountUnreadCount, context, info.account) ?? .single(0)).start(next: { [weak self] count in
                self?.setUnreadCount(count, account: id)
            })
        }
        var fields: [String: Value] = [
            "id": .string(String(id)),
            "premium": premium,
            "avatar": .string(SettingsRootImages.avatarName(account: id, peerId: peer.id)),
            "testing": .bool(info.account.testingEnvironment),
            "scam": .bool(peer.isScam),
            "fake": .bool(peer.isFake),
            "verified": .bool(peer.isVerified),
            "verificationIcon": .bool(peer.verificationIconFileId != nil),
            "emojiStatusId": peer.emojiStatus.map { .string(String($0.fileId)) } ?? .null, "emojiStatusExpiry": peer.emojiStatus?.expirationDate.map { .int(Int($0)) } ?? .null,
            "statusKey": .string("\(id):\(peer.id.toInt64())"),
            "markWidth": .double(Double(PremiumStatusControl.controlSize(peer, false, left: false)?.width ?? 0)),
            "unread": .int(Int(unreadCounts[id] ?? 0)),
        ]
        if let user = peer as? TelegramUser {
            fields["user"] = .record(LoomPeerRecord.user(user))
        } else {
            fields["title"] = .string(peer.compactDisplayTitle)
        }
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

    private func statusLayer(_ element: Element) -> LoomHostedLayer? {
        let parts = element.style.image.split(separator: ":")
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
        headerVideo = syncPeerPhotos(peerId: peer.id).first?.image.videoRepresentations.last
        peerPhotosDisposable.set((peerPhotos(context: context, peerId: peer.id) |> deliverOnMainQueue).start(next: { [weak self] photos in
            guard let self, self.source?.user?.id == peer.id else { return }
            let video = photos.first?.image.videoRepresentations.last
            guard self.headerVideo?.resource.id != video?.resource.id else { return }
            self.headerVideo = video
            self.publish()
        }))
    }

    private func videoLayer(_ element: Element) -> LoomHostedLayer? {
        let key = element.style.image.split(separator: ":", maxSplits: 2)
        guard key.count == 3, key[0] == "settingsRootVideo", let video = headerVideo,
              key[2] == video.resource.id.stringRepresentation,
              let layer = SettingsHooks.shared.makeAvatarVideoLayer(context, video, String(key[1])) else { return nil }
        avatarVideoLayer = layer
        return layer
    }

    private func openHeaderPhoto() {
        guard let peer = source?.user, peer.largeProfileImage != nil else { return }
        AppActions.perform(.settingsShowPhotosGallery, context, (peer.id, SettingsRootLoom.headerStableId, self))
    }

    func contentInteractionView(for stableId: AnyHashable, animateIn: Bool) -> NSView? {
        guard stableId == SettingsRootLoom.headerStableId else { return nil }
        return loomView?.interactionView(id: "info-avatar")
    }

    func interactionControllerDidFinishAnimation(interactive _: Bool, for stableId: AnyHashable) {}
    func addAccesoryOnCopiedView(for stableId: AnyHashable, view: NSView) { avatarVideoLayer?.seekToStart() }

    private func playStatusEffect() {
        guard let view = loomView, view.window != nil, let header = view.element(id: "info"),
              view.rect(of: header).intersects(view.bounds),
              let status = context.reactions.interactiveStatus, let fileId = status.fileId else { return }
        statusEffectSeq += 1
        let rect = status.rect.map { view.convert($0, from: nil) }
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
        overlay.view.overlayEffects = { name, size in
            SettingsHooks.shared.makeStatusOverlayEffect(context, name, size)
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
        let rect = overlay.convert(CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3]), from: source)
        return .list([.double(Double(rect.minX)), .double(Double(rect.minY)), .double(Double(rect.width)), .double(Double(rect.height))])
    }
}

final class SettingsRootImages: LoomImageSource {
    private static let prefix = "settingsRoot:"
    private static let avatarPrefix = "settingsRoot:avatar:"
    private let fallback: LoomImageSource?
    private var botIcons: [String: CGImage] = [:]
    private var avatars: [Int64: any LoomPeerAvatarSource] = [:]

    init(fallback: LoomImageSource?) {
        self.fallback = fallback
    }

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

    func setBotIcons(_ icons: [String: CGImage]) {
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
        guard let image = hosted(name) else { return nil }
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
        update(hosted(name), false)
        return nil
    }

    private func hosted(_ name: String) -> CGImage? {
        let parts = name.split(separator: ":", maxSplits: 2).map(String.init)
        guard parts.count == 3 else { return nil }
        switch parts[2] {
        case "dictator": return SettingsDictatorHooks.shared.icon()
        default: return botIcons[parts[2]]
        }
    }
}
