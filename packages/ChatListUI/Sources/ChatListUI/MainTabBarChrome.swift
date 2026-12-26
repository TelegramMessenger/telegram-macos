import PlatformServices; import Foundation
import TelegramUtils
import SwiftSignalKit
import TelegramCore
import Postbox
import InputDataUI
import LoomCore
import LoomUI
import TelegramContext
import TelegramTheme
import LottiePlayer
import LocalAnimations
import HiddenChats

public final class MainTabBarMenus {
    fileprivate weak var screen: LoomScreenController?
    private var avatars: MainTabBarImages?
    fileprivate var pick: ((Value) -> Void)?

    public init() {}

    fileprivate var badgeCounts: [ObjectIdentifier: Int] = [:]
    fileprivate var badgesChanged: (() -> Void)?
    private var badgeDisposables: [ObjectIdentifier: Disposable] = [:]

    deinit {
        badgeDisposables.values.forEach { $0.dispose() }
    }

    public func setBadgeCount(_ count: Signal<Int, NoError>, for controller: LoomScreenHost) {
        let id = ObjectIdentifier(controller)
        badgeDisposables[id]?.dispose()
        badgeDisposables[id] = (count |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let self else { return }
            self.badgeCounts[id] = value
            self.badgesChanged?()
        })
    }

    public static func accountFacts(_ account: AccountWithInfo, unread: [AccountRecordId: Int32]) -> Value {
        .record([
            "id": .string(String(account.account.id.int64)),
            "title": .string(account.peer.displayTitle),
            "unread": .int(Int(unread[account.account.id] ?? 0)),
        ])
    }

    public func show(_ kind: String, facts: [String: Value], accounts: [AccountWithInfo] = [], event: PlatformInputEvent, context: (any AccountContextProtocol)? = nil, pick: @escaping (Value) -> Void) -> Bool {
        guard let screen, let view = screen.loomView else { return false }
        if avatars == nil, let context {
            avatars = MainTabBarImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
        }
        avatars?.accounts = Dictionary(accounts.map { ($0.account.id, $0) }, uniquingKeysWith: { _, new in new })
        self.pick = pick
        var options = LoomMenuOptions(event: event, anchor: view, betterInside: true)
        options.images = avatars
        view.withMenu(options) {
            _ = screen.handle("tabMenu", [.string(kind), .record(LoomRecord(facts)), .string(SystemLanguage.formats.decimalSeparator ?? ".")])
        }
        return true
    }
}

protocol MainTabBarContainer: AnyObject {
    var tabCount: Int { get }
    func tab(at index: Int) -> TabAnimatedItem
    var selectedTabIndex: Int { get }
    func tabIdentifier(at index: Int) -> String
    var tabBarHidden: Bool { get }
    var allowsTabReordering: Bool { get }
    func selectTab(at index: Int)
    func repeatTab()
    func moveTab(from: Int, to: Int)
    func hoverTab(at index: Int, hovering: Bool)
    func longHoverTab(at index: Int)
}

extension MainTabBarContainer {
    func tabIdentifier(at index: Int) -> String { "" }

    func hoverTab(at index: Int, hovering: Bool) {
        guard (0 ..< tabCount).contains(index) else { return }
        tab(at: index).hoverChanged?(hovering)
    }

    func longHoverTab(at index: Int) {
        guard (0 ..< tabCount).contains(index) else { return }
        guard let event = Platform.current.input.currentEvent else { return }
        tab(at: index).menuHandler?(event)
    }
}

final class MainTabBarChrome {
    let model: MainTabBarModel
    let screen: LoomScreenController
    private let backdrop: Disposable

    init(screen: LoomScreenController, model: MainTabBarModel) {
        self.screen = screen
        self.model = model
        backdrop = LoomModals.backdropDismissals.start(next: { [weak model, weak screen] window, point in
            guard let view = screen?.loomView, view.window === window, let model, let container = model.container, !container.tabBarHidden else { return }
            let local = view.convert(point, from: nil)
            guard view.allowsHitTest?(local) == true else { return }
            for index in 0 ..< container.tabCount {
                let key = model.key(at: index)
                if let item = view.element(id: "tabs.item." + key), view.rect(of: item).contains(local) {
                    screen?.handle("backdropTab", [.string(key)])
                    return
                }
            }
        })
        (screen.view as? LoomHostView)?.isEventLess = true
        screen.loomView?.allowsHitTest = { [weak screen] local in
            guard let view = screen?.loomView, let tabs = view.element(id: "tabs") else { return false }
            let bounds = view.rect(of: tabs)
            let radius = min(bounds.width, bounds.height) / 2
            let core = bounds.insetBy(dx: radius, dy: radius)
            return hypot(local.x - min(max(local.x, core.minX), core.maxX), local.y - min(max(local.y, core.minY), core.maxY)) <= radius
        }
        screen.loomView?.onWindowChange = { [weak model] change in
            if case .attachment(nil) = change { return }
            model?.schedulePush()
        }
    }

    deinit { backdrop.dispose() }

    public func update(size: NSSize) {
        screen.handle("layout", [
            .double(Double(size.width)),
            .double(Double(size.height)),
            .bool(model.container?.tabBarHidden ?? true),
            .int(model.container?.tabCount ?? 0),
        ])
        model.push()
    }

    func select(index: Int, count: Int, selectedIndex: Int, currentMatches: Bool) -> Bool {
        screen.handle("select", [.int(index), .int(count), .int(selectedIndex), .bool(currentMatches), .string(model.key(at: index))])
    }

    func fade(_ page: LoomScreenHost, out: Bool, completion: (() -> Void)?) -> Bool {
        let key = MainTabBarModel.key(page)
        guard let loomView = screen.loomView, screen.handle("pageFade", [.string(key), .bool(out)]) else { return false }
        return loomView.mirrorKeyframes(of: "tabs.page." + key, onto: page.view, holdsLastFrame: out, completion: completion)
    }

    func stopFade(_ page: LoomScreenHost) {
        screen.loomView?.stopMirroringKeyframes(onto: page.view)
    }
}

func makeMainTabBarChrome(container: MainTabBarContainer, context: (any AccountContextProtocol)?, environment: LoomUIEnvironment, menus: MainTabBarMenus?) -> MainTabBarChrome? {
    makeMainTabBarChrome(container: container, context: context, environment: environment, menus: menus, source: .bundled(id: "main.tabbar", bundle: .module))
}

func makeMainTabBarChrome(container: MainTabBarContainer, context: (any AccountContextProtocol)?, environment: LoomUIEnvironment, menus: MainTabBarMenus?, source: LoomScreenSource) -> MainTabBarChrome? {
    LoomTabGroup.install()
    LoomTabGroup.lensEnabled = {
        guard #available(macOS 26.0, *) else { return false }
        return System.liquidGlass && !Platform.current.accessibility.reduceTransparency
    }
    let model = MainTabBarModel(container: container, context: context, menus: menus)
    guard let screen = LoomScreens.make(source, environment: environment, account: context, layers: model.layers, images: model.images) as? LoomScreenController else { return nil }
    screen.isEmbeddedPage = true
    menus?.screen = screen
    model.screen = screen
    screen.onEvent = { [weak model] name, args in
        model?.event(name, args)
    }
    let chrome = MainTabBarChrome(screen: screen, model: model)
    model.push()
    return chrome
}

final class MainTabBarModel {
    weak var container: MainTabBarContainer?
    weak var screen: LoomScreenController?
    private weak var menus: MainTabBarMenus?
    private let context: (any AccountContextProtocol)?
    private var lottie: [String: WeakTabLottie] = [:]
    private var lotties: [String: LocalAnimatedSticker] = [:]
    let images: MainTabBarImages
    private let avatarDisposable = MetaDisposable()
    private let appearanceDisposable = MetaDisposable()
    private var avatarRev = 0
    private var glassObserver: NSObjectProtocol?
    private var pushScheduled = false

    init(container: MainTabBarContainer, context: (any AccountContextProtocol)?, menus: MainTabBarMenus?) {
        self.container = container
        self.context = context
        self.menus = menus
        images = MainTabBarImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
        menus?.badgesChanged = { [weak self] in self?.schedulePush() }
        glassObserver = NotificationCenter.default.addObserver(forName: systemLiquidGlassDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.push()
        }
        appearanceDisposable.set((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.schedulePush()
        }))
    }

    deinit {
        avatarDisposable.dispose()
        appearanceDisposable.dispose()
        if let glassObserver { NotificationCenter.default.removeObserver(glassObserver) }
    }

    var layers: LoomHostedLayerFactory {
        { [weak self] element in
            let name = element.style.image
            guard name.hasPrefix(MainTabLottieLayer.prefix), let self, let sticker = self.lotties[name] else { return nil }
            let layer = MainTabLottieLayer(sticker: sticker)
            self.lottie[name] = WeakTabLottie(layer)
            return layer
        }
    }

    func event(_ name: String, _ args: [Value]) {
        guard let container else { return }
        switch name {
        case "selectTab", "selectTabKey":
            if let index = index(of: args.first) { select(index) }
        case "menuPick":
            guard let id = args.first, let pick = menus?.pick else { return }
            menus?.pick = nil
            pick(id)
        case "play":
            lottie[args.first?.asString ?? ""]?.layer?.play()
        case "repeatTab":
            container.repeatTab()
        case "moveTab":
            guard let from = index(of: args.first), let to = index(of: args.count > 1 ? args[1] : nil) else { return }
            container.moveTab(from: from, to: to)
            schedulePush()
        case "hoverTab":
            let index = self.index(of: args.first) ?? -1
            container.hoverTab(at: index, hovering: args.count > 1 ? args[1].isTruthy : false)
        case "longHoverTab":
            let index = self.index(of: args.first) ?? -1
            container.longHoverTab(at: index)
        default:
            break
        }
    }

    func key(at index: Int) -> String {
        guard let container, (0 ..< container.tabCount).contains(index) else { return "" }
        return MainTabBarModel.key(container.tab(at: index))
    }

    func index(of tab: Value?) -> Int? {
        guard let container, let tab else { return nil }
        guard let key = tab.asString else { return tab.asInt }
        return (0 ..< container.tabCount).first { MainTabBarModel.key(container.tab(at: $0)) == key }
    }

    func select(_ index: Int) {
        container?.selectTab(at: index)
        schedulePush()
    }

    func schedulePush() {
        guard !pushScheduled else { return }
        pushScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pushScheduled = false
            self.push()
        }
    }

    static func key(_ tab: TabAnimatedItem) -> String {
        key(tab.controller)
    }

    static func key(_ controller: LoomScreenHost) -> String {
        String(UInt(bitPattern: ObjectIdentifier(controller).hashValue), radix: 36)
    }

    private func observeAccounts(_ tab: TabAnimatedItem) {
        guard let context, tab.hasMultipleAccounts, images.avatar == nil else { return }
        let account = context.account
        images.avatar = (account, nil, false, 0)
        let isPrivate = HiddenChatsContext.context(for: account).visibility |> map { $0.isPrivate } |> distinctUntilChanged
        avatarDisposable.set((combineLatest(context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: account.peerId)), isPrivate) |> deliverOnMainQueue).start(next: { [weak self] peer, isPrivate in
            guard let self else { return }
            self.avatarRev += 1
            self.images.avatar = (account, peer?._asPeer(), isPrivate, self.avatarRev)
            self.schedulePush()
        }))
    }

    private func record(_ tab: TabAnimatedItem, at index: Int) -> Value {
        tab.onChange = { [weak self] in self?.schedulePush() }
        let key = MainTabBarModel.key(tab)
        var fields: [String: Value] = [
            "key": .string(key),
            "id": .string(container?.tabIdentifier(at: index) ?? ""),
            "title": tab.accessibilityTitle.map(Value.string) ?? .null,
        ]
        if case let .sticker(sticker) = tab.icon {
            observeAccounts(tab)
            fields["sticker"] = .string(sticker.rawValue)
            fields["multipleAccounts"] = .bool(tab.hasMultipleAccounts)
            fields["revision"] = .int(avatarRev)
            fields["privateSpace"] = .bool(images.avatar?.hidden ?? false)
            let name = MainTabLottieLayer.prefix + key + ":" + sticker.rawValue
            lotties[name] = sticker
            fields["lottie"] = .string(name)
        } else if case let .symbol(name) = tab.icon {
            fields["symbol"] = .string(name ?? "")
        } else if case let .images(normal, selected) = tab.icon {
            let base = "mainTab.image:" + key
            let size = normal.backingSize
            fields["image"] = .string(images.register(normal, key: base + ":0:"))
            fields["selectedImage"] = .string(images.register(selected, key: base + ":1:"))
            fields["iconWidth"] = .double(Double(size.width))
            fields["iconHeight"] = .double(Double(size.height))
        }
        fields["globalCount"] = tab.unreadCount.map { .int(Int($0)) } ?? .null
        fields["menuCount"] = menus?.badgeCounts[ObjectIdentifier(tab.controller)].map(Value.int) ?? .null
        return .record(fields)
    }

    func records() -> [Value] {
        guard let container else { return [] }
        images.clearStills()
        return (0 ..< container.tabCount).map { record(container.tab(at: $0), at: $0) }
    }

    func push() {
        guard let container, let screen else { return }
        let items = records()
        let scale = screen.view.window?.backingScaleFactor ?? System.backingScale
        screen.handle("tabs", [
            .list(items),
            .int(container.selectedTabIndex),
            .bool(container.allowsTabReordering),
            .bool(container.tabBarHidden),
            .double(Double(scale)),
            .string(SystemLanguage.formats.decimalSeparator ?? "."),
            .bool(theme.colors.parent.isMonochrome),
        ])
    }
}

private final class WeakTabLottie {
    weak var layer: MainTabLottieLayer?
    init(_ layer: MainTabLottieLayer) { self.layer = layer }
}

extension LocalAnimatedSticker {
    var tabStill: TelegramThemeImage? {
        switch self {
        case .tab_contacts: .iconTabContacts
        case .tab_calls: .iconTabRecentCalls
        case .tab_chats: .iconTabChatList
        case .tab_settings: .iconTabSettings
        default: nil
        }
    }
}

final class MainTabLottieLayer: LoomHostedArtwork {
    static let prefix = "mainTab.lottie:"
    static let patience = 0.5
    private let sticker: LocalAnimatedSticker
    private var context: AnimationPlayerContext?
    private var color: LoomColor?
    private var size: CGSize = .zero
    private var scale = 0
    private var pendingPlay = false
    private var attempt = 0
    private var drawnColor: LoomColor?
    private(set) var isStill = false

    init(sticker: LocalAnimatedSticker) {
        self.sticker = sticker
        super.init(playsMedia: false)
        layer.contentsGravity = .resizeAspect
    }

    override func arrange(_ element: Element, size: CGSize, scale: CGFloat, theme: LoomTheme) {
        let next = theme.color(element.style.foreground, default: "text")
        guard next != color || size != self.size || scale.animationScale != self.scale else { return }
        color = next
        (self.size, self.scale) = (size, scale.animationScale)
        let playing = pendingPlay
        pendingPlay = false
        start(playing: playing && !Platform.current.accessibility.reduceMotion)
    }

    func play() {
        pendingPlay = true
        DispatchQueue.main.async { [weak self] in
            guard let self, self.pendingPlay else { return }
            self.pendingPlay = false
            self.start(playing: !Platform.current.accessibility.reduceMotion)
        }
    }

    private func start(playing: Bool) {
        guard size.width > 0, size.height > 0, let color else { return }
        attempt += 1
        if isStill { showStill(color) }
        Queue.mainQueue().after(Self.patience) { [weak self, attempt] in
            guard let self, self.attempt == attempt, self.drawnColor != color else { return }
            self.showStill(color)
        }
        guard let data = sticker.data else { return }
        let policy: LottiePlayPolicy = playing ? .toEnd(from: 0) : .toEnd(from: .max)
        let colors = [LottieColor(keyPath: "", cgColor: color)]
        let animation = LottieAnimation(compressed: data, key: .init(key: .bundle(sticker.rawValue), size: size, backingScale: scale), cachePurpose: .none, playPolicy: policy, colors: colors, runOnQueue: .mainQueue())
        context = AnimationPlayerContext(animation, displayFrame: { [weak self] frame, _ in
            let image = frame.image
            Queue.mainQueue().async {
                guard let self else { return }
                (self.isStill, self.drawnColor) = (false, color)
                self.layer.contentsGravity = .resizeAspect
                self.layer.contents = image
            }
        }, release: {}, updateState: { _ in })
    }

    private func showStill(_ color: LoomColor) {
        guard let image = sticker.tabStill else { return }
        (isStill, drawnColor) = (true, color)
        layer.contentsGravity = .center
        layer.contentsScale = System.backingScale
        layer.contents = TelegramThemeHooks.shared.image(image).precomposed(color)
    }
}

final class MainTabBarImages: LoomImageSource {
    private static let avatarPrefix = "mainTab.avatar:"
    private let fallback: LoomImageSource?
    private var stills: [String: LoomPixelImage] = [:]
    var avatar: (account: Account, peer: Peer?, hidden: Bool, rev: Int)?

    init(fallback: LoomImageSource?) {
        self.fallback = fallback
    }

    var accounts: [AccountRecordId: AccountWithInfo] = [:]

    func register(_ image: LoomPixelImage, key: String) -> String {
        let name = key + String(UInt(bitPattern: ObjectIdentifier(image).hashValue), radix: 36)
        stills[name] = image
        return name
    }

    func clearStills() { stills.removeAll(keepingCapacity: true) }

    func handles(_ name: String) -> Bool {
        name.hasPrefix("mainTab.") || name.hasPrefix("mainMenuAccount:") || fallback?.handles(name) == true
    }

    func inlineMedia(_ id: String, size: CGSize, tint: LoomColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix(Self.avatarPrefix) || name.hasPrefix("mainMenuAccount:") {
            let parts = name.split(separator: ":")
            guard parts.count == 3, let points = Int(parts[1]), (1 ... 100).contains(points), let id = Int64(parts[2]) else { return nil }
            let account: Account
            let peer: Peer
            if name.hasPrefix(Self.avatarPrefix) {
                guard let avatar, !avatar.hidden, let current = avatar.peer else { update(nil, false); return nil }
                (account, peer) = (avatar.account, current)
            } else {
                guard let info = accounts[AccountRecordId(rawValue: id)] else { update(nil, false); return nil }
                (account, peer) = (info.account, info.peer)
            }
            let signal = peerAvatarImage(account: account, photo: .peer(peer, peer.smallProfileImage, peer.namePeerColor, peerDisplayLetters(peer), nil, nil), displayDimensions: NSMakeSize(size.width * scale, size.height * scale), font: .avatar(CGFloat(points)), genCap: true, synchronousLoad: false) |> deliverOnMainQueue
            let disposable = signal.start(next: { image, _ in
                if let image { update(image, false) }
            })
            return LoomImageRequest { disposable.dispose() }
        }
        if name.hasPrefix("mainTab.image:") {
            update(stills[name], false)
            return nil
        }
        return fallback?.loadImage(name, size: size, scale: scale, update: update)
    }
}
