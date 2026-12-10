import AppKit
import TelegramUtils
import SwiftSignalKit
import TelegramCore
import Postbox
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import TelegramContext
import TelegramTheme
import LottiePlayer
import LocalAnimations
import HiddenChats
import TGUIKit

public final class MainTabBarMenus {
    fileprivate weak var screen: LoomScreenController?
    private var unread: [AccountRecordId: Int32] = [:]
    private var avatars: MainMenuAccountAvatars?
    fileprivate lazy var bridge = LoomContextMenuRecords(icon: ChatListRowLoomMenu.icon, spans: ChatListRowLoomMenu.spans, custom: { [weak self] item in
        self?.accountRecord(item)
    })

    public init() {}

    public var rejection: String? {
        bridge.rejection
    }

    fileprivate var badgeCounts: [ObjectIdentifier: Int] = [:]
    fileprivate var badgesChanged: (() -> Void)?
    private var badgeDisposables: [ObjectIdentifier: Disposable] = [:]

    deinit {
        badgeDisposables.values.forEach { $0.dispose() }
    }

    public func setBadgeCount(_ count: Signal<Int, NoError>, for controller: ViewController) {
        let id = ObjectIdentifier(controller)
        badgeDisposables[id]?.dispose()
        badgeDisposables[id] = (count |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let self else { return }
            self.badgeCounts[id] = value
            self.badgesChanged?()
        })
    }

    public func show(_ menu: ContextMenu, event: NSEvent, anchor: NSView, context: (any AccountContextProtocol)? = nil, unread: [AccountRecordId: Int32] = [:]) -> Bool {
        guard let screen, let view = screen.loomView else { return false }
        if avatars == nil, let context {
            avatars = MainMenuAccountAvatars(fallback: (context as? LoomUIContextProviding)?.loomImages)
        }
        self.unread = unread
        guard let records = bridge.records(menu.contextItems) else { return false }
        var options = LoomMenuOptions(menu, event: event, anchor: anchor)
        options.images = avatars
        view.withMenu(options) {
            _ = screen.handle("menu", [records, .string(Locale.current.decimalSeparator ?? ".")])
        }
        return true
    }

    private func accountRecord(_ item: ContextMenuItem) -> [String: Value]? {
        guard let item = item as? ContextAccountMenuItem, let avatars else { return nil }
        avatars.update(item.account)
        return [
            "title": .string(item.title),
            "image": .string(MainMenuAccountAvatars.name(item.account.account.id)),
            "badge": .int(Int(unread[item.account.account.id] ?? 0)),
            "badgeSpace": .bool(item.showBadge),
        ]
    }
}

final class MainMenuAccountAvatars: LoomImageSource {
    private static let prefix = "mainMenuAccount:"
    private let fallback: LoomImageSource?
    private var accounts: [AccountRecordId: AccountWithInfo] = [:]

    init(fallback: LoomImageSource?) {
        self.fallback = fallback
    }

    static func name(_ id: AccountRecordId) -> String {
        prefix + String(id.int64)
    }

    func update(_ account: AccountWithInfo) {
        accounts[account.account.id] = account
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(MainMenuAccountAvatars.prefix) || fallback?.handles(name) == true
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(MainMenuAccountAvatars.prefix) else { return fallback?.loadImage(name, size: size, scale: scale, update: update) }
        guard let value = Int64(name.dropFirst(MainMenuAccountAvatars.prefix.count)), let info = accounts[AccountRecordId(rawValue: value)] else {
            update(nil, false)
            return nil
        }
        let peer = info.peer
        let signal = peerAvatarImage(account: info.account, photo: .peer(peer, peer.smallProfileImage, peer.namePeerColor, TelegramUtilsHooks.shared.peerLetters(peer), nil, nil), displayDimensions: NSMakeSize(size.width * scale, size.height * scale), font: .avatar(13), genCap: true, synchronousLoad: false) |> deliverOnMainQueue
        let disposable = signal.start(next: { image, _ in
            if let image { update(image, false) }
        })
        return LoomImageRequest { disposable.dispose() }
    }
}

enum TabBarLoomLibrary {
    static func make(model: MainTabBarModel, menus: MainTabBarMenus? = nil) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.mainTabBar])
        libraries.implementAction("mainTabBar.select") { [weak model] arguments, _ in
            guard let index = arguments.first?.asInt else { return }
            model?.select(index)
        }
        libraries.implementAction("mainTabBar.selectKey") { [weak model] arguments, _ in
            guard let model, let index = model.index(of: arguments.first) else { return }
            model.select(index)
        }
        libraries.implementAction("mainTabBar.menuPick") { [weak menus] arguments, _ in
            guard let id = arguments.first else { return }
            menus?.bridge.pick(id)
        }
        libraries.implementAction("mainTabBar.menuHover") { [weak menus] arguments, _ in
            guard let id = arguments.first else { return }
            menus?.bridge.hover(id)
        }
        return libraries
    }
}

public protocol MainTabBarContainer: AnyObject {
    var tabCount: Int { get }
    func tab(at index: Int) -> TabItem
    var selectedTabIndex: Int { get }
    func tabIdentifier(at index: Int) -> String
    var tabBarHidden: Bool { get }
    var allowsTabReordering: Bool { get }
    func selectTab(at index: Int)
    func repeatTab()
    func moveTab(from: Int, to: Int)
    func hoverTab(at index: Int, hovering: Bool)
    func longHoverTab(at index: Int)
    func anchorControl(for index: Int) -> Control
}

public extension MainTabBarContainer {
    func tabIdentifier(at index: Int) -> String {
        ""
    }

    func hoverTab(at index: Int, hovering: Bool) {
        guard (0 ..< tabCount).contains(index) else { return }
        anchorControl(for: index).controlState = hovering ? .Hover : .Normal
    }

    func longHoverTab(at index: Int) {
        guard (0 ..< tabCount).contains(index) else { return }
        anchorControl(for: index).send(event: .RightDown)
    }
}

public enum MainTabBarGeometry {
    public static let height: CGFloat = 48
    public static let bottomGap: CGFloat = 16
    public static let sideInset: CGFloat = 20
    public static let contentBottomInset: CGFloat = height + bottomGap

    public static func capsule(in size: NSSize, scale: CGFloat = System.backingScale) -> NSRect {
        let width = min(500, max(0, size.width - sideInset * 2))
        return NSMakeRect(floorToScreenPixels(scale, (size.width - width) / 2), max(0, size.height - height - bottomGap), width, height)
    }

    public static func itemFrames(in size: NSSize, count: Int, reorder: Bool, scale: CGFloat = System.backingScale) -> [NSRect] {
        let capsule = capsule(in: size, scale: scale)
        let inner = max(0, capsule.width - 8)
        let s = max(1, scale)
        func px(_ v: CGFloat) -> CGFloat { (v * s).rounded(.down) / s }
        let slots: [NSRect] = (0 ..< max(0, count)).map { index in
            let left = px(4 + inner * CGFloat(index) / CGFloat(count))
            let right = px(4 + inner * CGFloat(index + 1) / CGFloat(count))
            return NSMakeRect(capsule.minX + left, capsule.minY + 4, right - left, capsule.height - 8)
        }
        guard reorder, let common = slots.map(\.width).min() else { return slots }
        return slots.map { NSMakeRect($0.midX - common / 2, $0.minY, common, $0.height) }
    }
}

public final class MainTabBarChrome {
    public let view: NSView
    public let anchors: NSView
    public var itemFramesChanged: (([NSRect]) -> Void)?
    let model: MainTabBarModel
    let screen: LoomScreenController
    private var size: NSSize = .zero

    init(screen: LoomScreenController, model: MainTabBarModel) {
        self.screen = screen
        self.model = model
        let chrome = MainTabBarChromeView(screen: screen, model: model)
        view = chrome
        anchors = chrome.anchors
        model.pushed = { [weak self] in self?.reportItemFrames() }
    }

    public var itemFrames: [NSRect] {
        guard let container = model.container else { return [] }
        return MainTabBarGeometry.itemFrames(in: size, count: container.tabCount, reorder: container.allowsTabReordering, scale: view.window?.backingScaleFactor ?? System.backingScale)
    }

    private func reportItemFrames() {
        itemFramesChanged?(itemFrames)
    }

    public func update(size: NSSize) {
        self.size = size
        screen.handle("layout", [
            .double(Double(size.width)),
            .double(Double(size.height)),
            .bool(model.container?.tabBarHidden ?? true),
            .int(model.container?.tabCount ?? 0),
        ])
        model.push()
    }

    public func reload() {
        model.push()
    }

    func select(index: Int, count: Int, selectedIndex: Int, currentMatches: Bool) -> Bool {
        screen.handle("select", [.int(index), .int(count), .int(selectedIndex), .bool(currentMatches), .string(model.key(at: index))])
    }
}

public func makeMainTabBarChrome(container: MainTabBarContainer, context: (any AccountContextProtocol)?, environment: LoomUIEnvironment, menus: MainTabBarMenus?) -> MainTabBarChrome? {
    makeMainTabBarChrome(container: container, context: context, environment: environment, menus: menus, source: .bundled(id: "main.tabbar", bundle: .module))
}

func makeMainTabBarChrome(container: MainTabBarContainer, context: (any AccountContextProtocol)?, environment: LoomUIEnvironment, menus: MainTabBarMenus?, source: LoomScreenSource) -> MainTabBarChrome? {
    LoomTabGroup.install()
    LoomTabGroup.lensEnabled = {
        guard #available(macOS 26.0, *) else { return false }
        return System.liquidGlass && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }
    let model = MainTabBarModel(container: container, context: context, menus: menus)
    guard let screen = makeMainTabBarCapsule(context: context, environment: environment, model: model, menus: menus, source: source) as? LoomScreenController else { return nil }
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
    private var imageViews: [ObjectIdentifier: (tab: TabItem, normal: CGImage?, selected: CGImage?)] = [:]
    private var avatarTabs: [ObjectIdentifier: Bool] = [:]
    private let avatarDisposable = MetaDisposable()
    private var avatarRev = 0
    private var observers: [NSObjectProtocol] = []
    private var pushScheduled = false
    var pushed: (() -> Void)?

    init(container: MainTabBarContainer, context: (any AccountContextProtocol)?, menus: MainTabBarMenus?) {
        self.container = container
        self.context = context
        self.menus = menus
        images = MainTabBarImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
        menus?.badgesChanged = { [weak self] in self?.schedulePush() }
        observers.append(NotificationCenter.default.addObserver(forName: systemLiquidGlassDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.push()
        })
    }

    deinit {
        avatarDisposable.dispose()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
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
            placeAnchor(index, key: args.first?.asString)
            container.hoverTab(at: index, hovering: args.count > 1 ? args[1].isTruthy : false)
        case "longHoverTab":
            let index = self.index(of: args.first) ?? -1
            placeAnchor(index, key: args.first?.asString)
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

    private func placeAnchor(_ index: Int, key: String?) {
        guard let container, let key, (0 ..< container.tabCount).contains(index), let view = screen?.loomView,
              let item = view.element(id: "tabs.item." + key) else { return }
        let anchor = container.anchorControl(for: index)
        guard let parent = anchor.superview else { return }
        let frame = parent.convert(view.rect(of: item), from: view)
        if anchor.frame != frame {
            anchor.frame = frame
        }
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

    static func key(_ tab: TabItem) -> String {
        String(UInt(bitPattern: ObjectIdentifier(tab.controller).hashValue), radix: 36)
    }

    private static func hex(_ color: NSColor) -> String {
        color.loomSRGBHex(uppercase: false, fallback: "#000000ff")
    }

    private func badge(_ tab: TabItem) -> (count: Int, global: Bool) {
        if let node = tab.subNode as? GlobalBadgeNode {
            if node.onUpdate == nil {
                node.onUpdate = { [weak self] in self?.schedulePush() }
            }
            return (Int(node.unreadCount), true)
        }
        return (menus?.badgeCounts[ObjectIdentifier(tab.controller)] ?? 0, false)
    }

    private func isAvatar(_ tab: TabItem, at index: Int) -> Bool {
        guard let tab = tab as? TabAllBadgeItem else { return false }
        let id = ObjectIdentifier(tab.controller)
        tab.multipleAccountsChanged = { [weak self] _ in
            self?.avatarTabs[id] = nil
            self?.schedulePush()
        }
        if let known = avatarTabs[id] { return known }
        let avatar = tab.hasMultipleAccounts
        avatarTabs[id] = avatar
        if !avatar {
            avatarDisposable.set(nil)
        } else if let context {
            let account = context.account
            let peer = context.engine.tabBarAccountPeer()
            let isPrivate = HiddenChatsContext.context(for: account).visibility |> map { $0.isPrivate } |> distinctUntilChanged
            avatarDisposable.set((combineLatest(peer, isPrivate) |> deliverOnMainQueue).start(next: { [weak self] peer, isPrivate in
                guard let self else { return }
                self.avatarRev += 1
                self.images.avatar = (account, peer, isPrivate, self.avatarRev)
                self.schedulePush()
            }))
        }
        return avatar
    }

    private func icons(_ tab: TabItem) -> (normal: CGImage?, selected: CGImage?) {
        let id = ObjectIdentifier(tab)
        if let known = imageViews[id] { return (known.normal, known.selected) }
        let view = tab.makeView()
        tab.setSelected(false, for: view, animated: false)
        let normal = (view as? ImageView)?.image
        tab.setSelected(true, for: view, animated: false)
        let selected = (view as? ImageView)?.image
        imageViews[id] = (tab, normal, selected)
        return (normal, selected)
    }

    private func record(_ tab: TabItem, at index: Int) -> Value {
        let key = MainTabBarModel.key(tab)
        var fields: [String: Value] = [
            "key": .string(key),
            "id": .string(container?.tabIdentifier(at: index) ?? ""),
            "title": tab.accessibilityTitle.map(Value.string) ?? .null,
        ]
        if isAvatar(tab, at: index) {
            fields["avatar"] = .string(images.avatarName)
        } else if let animated = tab as? TabAnimatedItem {
            let name = MainTabLottieLayer.prefix + key + ":" + animated.sticker.rawValue
            lotties[name] = animated.sticker
            fields["lottie"] = .string(name)
        } else {
            let pair = icons(tab)
            let base = MainTabBarModel.imageBase(tab)
            images.set(base + ":0", pair.normal)
            images.set(base + ":1", pair.selected)
            let size = pair.normal?.backingSize ?? .zero
            fields["image"] = .string(base + ":0")
            fields["selectedImage"] = .string(base + ":1")
            fields["iconWidth"] = .double(Double(size.width))
            fields["iconHeight"] = .double(Double(size.height))
        }
        let unread = badge(tab)
        fields["unreadCount"] = .int(unread.count)
        fields["globalBadge"] = .bool(unread.global)
        return .record(fields)
    }

    func records() -> [Value] {
        guard let container else { return [] }
        let tabs = (0 ..< container.tabCount).map { container.tab(at: $0) }
        let live = Set(tabs.map(ObjectIdentifier.init))
        imageViews = imageViews.filter { live.contains($0.key) }
        images.retain(Set(tabs.map { MainTabBarModel.imageBase($0) }))
        return tabs.enumerated().map { record($0.element, at: $0.offset) }
    }

    static func imageBase(_ tab: TabItem) -> String {
        "mainTab.image:" + String(UInt(bitPattern: ObjectIdentifier(tab).hashValue), radix: 36)
    }

    func push() {
        guard let container, let screen else { return }
        let items = records()
        let scale = screen.view.window?.backingScaleFactor ?? System.backingScale
        let badgeColors: Value = .record([
            "globalFill": .string(MainTabBarModel.hex(theme.tabBar.badgeColor)),
            "globalInk": .string(MainTabBarModel.hex(theme.tabBar.badgeTextColor)),
            "localFill": .string(MainTabBarModel.hex(theme.colors.redUI)),
            "localInk": .string(MainTabBarModel.hex(.white)),
        ])
        screen.handle("tabs", [
            .list(items),
            .int(container.selectedTabIndex),
            .bool(container.allowsTabReordering),
            .bool(container.tabBarHidden),
            .double(Double(scale)),
            .string(Locale.current.decimalSeparator ?? "."),
            badgeColors,
        ])
        pushed?()
    }
}

private extension TelegramEngine {
    func tabBarAccountPeer() -> Signal<Peer?, NoError> {
        account.postbox.peerView(id: account.peerId) |> map { $0.peers[$0.peerId] }
    }
}

private final class WeakTabLottie {
    weak var layer: MainTabLottieLayer?
    init(_ layer: MainTabLottieLayer) { self.layer = layer }
}

final class MainTabLottieLayer: LoomHostedLayer {
    static let prefix = "mainTab.lottie:"
    let layer = CALayer()
    private let sticker: LocalAnimatedSticker
    private var context: AnimationPlayerContext?
    private var color: CGColor?
    private var size: CGSize = .zero
    private var pendingPlay = false

    init(sticker: LocalAnimatedSticker) {
        self.sticker = sticker
        layer.contentsGravity = .resizeAspect
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        let next = theme.color(element.style.foreground, default: "text")
        guard next != color || size != self.size else { return }
        color = next
        self.size = size
        let playing = pendingPlay
        pendingPlay = false
        start(playing: playing && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    func play() {
        pendingPlay = true
        DispatchQueue.main.async { [weak self] in
            guard let self, self.pendingPlay else { return }
            self.pendingPlay = false
            self.start(playing: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        }
    }

    private func start(playing: Bool) {
        guard let data = sticker.data, size.width > 0, size.height > 0, let color else { return }
        let policy: LottiePlayPolicy = playing ? .toEnd(from: 0) : .toEnd(from: .max)
        let colors = [LottieColor(keyPath: "", color: NSColor(cgColor: color) ?? .black)]
        let animation = LottieAnimation(compressed: data, key: .init(key: .bundle(sticker.rawValue), size: size), cachePurpose: .none, playPolicy: policy, colors: colors, runOnQueue: .mainQueue())
        context = AnimationPlayerContext(animation, displayFrame: { [weak layer] frame, _ in
            let image = frame.image
            Queue.mainQueue().async {
                layer?.contents = image
            }
        }, release: {}, updateState: { _ in })
    }
}

final class MainTabBarImages: LoomImageSource {
    private static let avatarPrefix = "mainTab.avatar:"
    private let fallback: LoomImageSource?
    private var stills: [String: CGImage] = [:]
    var avatar: (account: Account, peer: Peer?, hidden: Bool, rev: Int)?

    init(fallback: LoomImageSource?) {
        self.fallback = fallback
    }

    var avatarName: String {
        MainTabBarImages.avatarPrefix + String(avatar?.rev ?? 0)
    }

    func set(_ name: String, _ image: CGImage?) {
        stills[name] = image
    }

    func retain(_ bases: Set<String>) {
        stills = stills.filter { name, _ in bases.contains { name.hasPrefix($0 + ":") } }
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix("mainTab.") || fallback?.handles(name) == true
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix(MainTabBarImages.avatarPrefix) {
            guard let avatar else {
                update(nil, false)
                return nil
            }
            if avatar.hidden {
                update(hiddenChatsTabImage(side: size.width), false)
                return nil
            }
            guard let peer = avatar.peer else {
                update(nil, false)
                return nil
            }
            let signal = peerAvatarImage(account: avatar.account, photo: .peer(peer, peer.smallProfileImage, peer.namePeerColor, TelegramUtilsHooks.shared.peerLetters(peer), nil, nil), displayDimensions: NSMakeSize(size.width * scale, size.height * scale), font: .avatar(12), genCap: true, synchronousLoad: false) |> deliverOnMainQueue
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

private final class MainTabBarChromeView: NSView, AppearanceViewProtocol {
    let anchors = MainTabBarAnchorsView()
    private let screen: LoomScreenController
    private weak var model: MainTabBarModel?

    init(screen: LoomScreenController, model: MainTabBarModel) {
        self.screen = screen
        self.model = model
        super.init(frame: .zero)
        anchors.frame = bounds
        anchors.autoresizingMask = [.width, .height]
        anchors.isHidden = true
        addSubview(anchors)
        screen.view.frame = bounds
        screen.view.autoresizingMask = [.width, .height]
        addSubview(screen.view)
    }

    required init?(coder: NSCoder) { nil }

    override var wantsDefaultClipping: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            model?.schedulePush()
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        model?.schedulePush()
    }

    func updateLocalizationAndTheme(theme: PresentationTheme) {
        (anchors.subviews.first as? AppearanceViewProtocol)?.updateLocalizationAndTheme(theme: theme)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = screen.view.convert(point, from: superview)
        let capsule = MainTabBarGeometry.capsule(in: screen.view.bounds.size, scale: window?.backingScaleFactor ?? System.backingScale)
        guard let container = model?.container, !container.tabBarHidden, container.tabCount > 0, capsule.width > 0,
              NSBezierPath(roundedRect: capsule, xRadius: capsule.height / 2, yRadius: capsule.height / 2).contains(local) else { return nil }
        return screen.view.hitTest(point) ?? screen.view
    }

    override func accessibilityChildren() -> [Any]? {
        [screen.view]
    }
}

final class MainTabBarAnchorsView: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? { [] }
}
