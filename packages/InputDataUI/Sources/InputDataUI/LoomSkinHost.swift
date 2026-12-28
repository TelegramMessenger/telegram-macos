import Foundation
import PlatformServices; import FoundationUtils; import Colors
import LoomCore
import LoomNavigation
import LoomUI
import LoomTelegram
import TelegramContext
import SwiftSignalKit
import TelegramTheme

public struct LoomChatStyle: Equatable {
    static let documentTokens = ["pinnedPanelHeight", "callPanelHeight", "requestsPanelHeight", "translatePanelHeight"]
    public let bubbles: Bool?
    public let fontSize, chatRowHeight, chatNameFontSize: Int?
    public let titleActionWidth: Int
    public let metrics, tokens: Value
    public init(tokens: [String: Int], bubbles: Bool?, header: String? = nil, headerAvatar: Bool? = nil, panels: String? = nil, composer: String? = nil, composerPanels: String? = nil, titleActionWidth: Int = 0) {
        (self.bubbles, self.titleActionWidth) = (bubbles, titleActionWidth)
        self.tokens = .record(LoomRecord(tokens.mapValues(Value.int)))
        (chatNameFontSize, fontSize, chatRowHeight) = (tokens["chatNameFontSize"], tokens["fontSize"], tokens["chatRowHeight"])
        var fields = LoomRecord()
        if let fontSize { fields["fontSize"] = .int(fontSize) }
        if let searchFirst = tokens["chatHeaderSearchFirst"] { fields["searchFirst"] = .int(searchFirst) }
        if header == "bar" {
            fields["headerBand"] = .int(tokens["chatHeaderHeight"] ?? 54)
            if headerAvatar != true { fields["avatarLimit"] = .int(0) }
        }
        if panels == "bar" { fields["panelInset"] = .int(0) }
        if let topicColumnWidth = tokens["topicColumnWidth"] { fields["topicColumnWidth"] = .int(topicColumnWidth) }
        for name in Self.documentTokens { if let value = tokens[name] { fields[name] = .int(value) } }
        if let composer { fields["composer"] = .string(composer) }
        if composerPanels == "bar" { fields["composerPanelInset"] = .int(0) }
        if !tokens.isEmpty { fields["tokens"] = self.tokens }
        metrics = .record(fields)
    }
}

public struct LoomSkinMenuStyle: Equatable {
    public var radius, padding, itemHeight: Int?
    public var day, night: [String: String]
    public init(radius: Int?, padding: Int?, itemHeight: Int?, day: [String: String], night: [String: String]) {
        (self.radius, self.padding, self.itemHeight, self.day, self.night) = (radius, padding, itemHeight, day, night)
    }
    public static func color(_ hex: String) -> LoomColor? {
        let digits = hex.dropFirst()
        guard hex.hasPrefix("#"), digits.count == 6 || digits.count == 8, let value = UInt64(digits, radix: 16) else { return nil }
        let rgba = digits.count == 6 ? value << 8 | 0xFF : value
        func channel(_ shift: UInt64) -> CGFloat { CGFloat((rgba >> shift) & 0xFF) / 255 }
        return .loomSRGB(red: channel(24), green: channel(16), blue: channel(8), alpha: channel(0))
    }
    public func record(dark: Bool) -> Value {
        var fields = (dark ? night : day).mapValues(Value.string)
        if let padding { fields["padding"] = .int(padding) }
        return .record(LoomRecord(fields))
    }
}

public struct LoomSkinToastStyle: Equatable {
    public var fadeIn, fadeOut, duration: Int
    public init(fadeIn: Int?, fadeOut: Int?, duration: Int?) { (self.fadeIn, self.fadeOut, self.duration) = (fadeIn ?? 0, fadeOut ?? 0, duration ?? 0) }
    public var record: Value { .record(LoomRecord(["fadeIn": .int(fadeIn), "fadeOut": .int(fadeOut), "duration": .int(duration)])) }
}

public struct LoomSkinWallpaper: Equatable {
    public var colors: [String]
    public var rotation: Int
    public var pattern: Bool
    public var intensity: Int
    public init(colors: [String], rotation: Int, pattern: Bool, intensity: Int) { (self.colors, self.rotation, self.pattern, self.intensity) = (colors, rotation, pattern, intensity) }
}

public enum LoomSkinHost {
    public static let changed = Notification.Name("Telegram.LoomSkinChanged")
    public static var slot: ((String, any AccountContextProtocol) -> Void)?
    public static var slots = Set<String>()
    public static var chat: LoomChatStyle? {
        didSet {
            if chat?.tokens != oldValue?.tokens { _ = chatTokenStore.swap(chat?.tokens ?? .record(LoomRecord())) }
            if chat?.fontSize != oldValue?.fontSize { chatTypography = chat?.fontSize.map { LoomThemeStyle(fontSizes: ["body": CGFloat($0)]) } }
        }
    }
    private static var chatTypography: LoomThemeStyle?
    private static let chatTokenStore = Atomic<Value>(value: .record(LoomRecord()))
    public static var chatTokens: Value { chatTokenStore.with { $0 } }
    public static var titlebar: (text: String, day: LoomColor?, night: LoomColor?, unread: Bool)?
    public static var presentations = [String: Value]()
    public static var motionDuration, modalCornerRadius: Int?
    private static let tokenStore = Atomic<[String: Int]>(value: [:])
    public static var tokens: [String: Int] {
        get { tokenStore.with { $0 } }
        set {
            tokenStore.swap(newValue)
            LoomView.buttonPointer = newValue["buttonPointer"] == 1
            LoomView.buttonFeedback = newValue["buttonFeedback"] == 1
            LoomView.buttonHoverFallback = newValue["buttonHoverFallback"] != 0
            LoomView.allowsPressScaling = newValue["buttonPressScale"] != 0
        }
    }
    public static var windowMaterial: String?
    public static var stylesProtected = false
    public static var official = false { didSet { ContainerLayout.install(tokens: official ? tokens : [:]) } }
    public static var implemented = Set<String>()
    public static var menu: LoomSkinMenuStyle?
    public static var toast: LoomSkinToastStyle?
    public static var wallpaper: (day: LoomSkinWallpaper?, night: LoomSkinWallpaper?)?
    public static var chromeChanged: (() -> Void)?
    public static var unskinned: ((LoomUIContext) -> LoomUIContext)?
    public static var bundledIcons: ((LoomUIContext) -> LoomUIContext)?
    public static var split: LoomRecord?
    public static var style: ((String, LoomUIContext, LoomScreenOrigin) -> LoomUIContext)?
    public private(set) static var generation = 0
    static private(set) var menuResolver: LoomScreenResolver?
    public static let pushPresentationKey = "*"
    private static let boxKinds: Set<String> = ["modal", "layer"]
    static let chromeContracts: Set<String> = ["ModalChromeHeader", "ModalChromeFooter"]
    static let navigationContracts: Set<String> = ["NavigationBarSurface", "NavigationBarContent"]
    public static func presents(_ id: String) -> Bool { ownPresentation(for: id) != nil }
    public static func dim(screen id: String?) -> PlatformColor? {
        guard let id, styles(screen: id), let box = ownPresentation(for: presentations[id] == nil ? pushPresentationKey : id) else { return nil }
        return box.spec["dim"]?.asString.flatMap(LoomSkinMenuStyle.color).map { PlatformColor($0) }
    }
    public static func applyMotion(curve: String?, layer: Int?, section: Int?, sectionShift: Int?, header: Int?, menuShow: Int?, menuHide: Int?) {
        LoomDocumentModal.layerDuration = layer.map(Double.init)
        LoomNavigationStage.sectionMotion = section.map { LoomSectionMotion(duration: Double($0) / 1000, timing: LoomDrawerMotion.named(curve).enter, shift: sectionShift.map { CGFloat($0) }) }
        let standard = LoomNavigationStage.standardHeaderMotion
        LoomNavigationStage.headerMotion = header.map { LoomSectionMotion(duration: Double($0) / 1000, timing: standard.timing) } ?? standard
        let reveal = menuShow.flatMap { duration -> Value? in
            LoomDocumentEvaluator(id: "ui.menu.motion", document: try? LoomScreenSource.bundled(id: "ui.menu.motion", bundle: .module).bundledDocument(), trust: .app).value("sample", [.int(duration), chatTokens], slot: "reveal")
        }
        LoomMenuPanel.motion = menuShow == nil && menuHide == nil ? nil : LoomMenuMotion(show: menuShow.map { Double($0) / 1000 }, hide: menuHide.map { Double($0) / 1000 }, reveal: reveal)
    }
    public static func token(_ name: String, screen id: String) -> Int? { LoomPrelude.token(name, in: LoomSkinPolicy.isProtected(id) && !official ? [:] : tokens) }
    public static func applyWindowEffects(allowGlass: Bool, allowBlur: Bool) {
        let service = Platform.current.glass, glass = service.available && allowGlass && windowMaterial != "classic"
        if service.enabled != glass { service.enabled = glass }
        if service.blurEnabled != allowBlur { service.blurEnabled = allowBlur }
    }
    public static func cornerRadius(_ standard: CGFloat, screen id: String?) -> CGFloat {
        modalCornerRadius.flatMap { styles(screen: id) ? CGFloat($0) : nil } ?? standard
    }
    public static func styles(screen id: String?) -> Bool { id.map { !keepsBuiltInLook($0) || stylesProtected } ?? false }
    public static func keepsBuiltInLook(_ id: String) -> Bool { !official && (LoomSkinPolicy.isProtected(id) || LoomScreenResolver.lockedScreen?(id) == true) }
    public static func toast(screen id: String) -> LoomSkinToastStyle { styles(screen: id) ? (toast ?? .init(fadeIn: nil, fadeOut: nil, duration: nil)) : .init(fadeIn: nil, fadeOut: nil, duration: nil) }
    public static func chromeDocument(_ bundled: Document, screen id: String?, resolver: LoomScreenResolver) -> Document {
        guard !implemented.isDisjoint(with: chromeContracts) || tokens["modalHeaderHeight"] != nil || tokens["modalFooterHeight"] != nil, styles(screen: id) else { return bundled }
        return resolver.resolve(id: "modal.chrome", bundled: bundled).0
    }
    public static func navigationDocument(_ bundled: Document, screen id: String?, resolver: LoomScreenResolver) -> Document {
        guard !implemented.isDisjoint(with: navigationContracts), id.map(styles(screen:)) ?? true else { return bundled }
        return resolver.resolve(id: "navigation.bar", bundled: bundled).0
    }
    public static func chatMetrics(for id: String) -> Value { chat.flatMap { keepsBuiltInLook(id) ? nil : $0.metrics } ?? .record(LoomRecord()) }
    public static func typography(_ context: LoomUIContext) -> LoomUIContext {
        var context = context
        chatTypography?.apply(to: &context.theme)
        return context
    }
    public static func wallpaper(dark: Bool) -> LoomSkinWallpaper? { dark ? wallpaper?.night : wallpaper?.day }
    private static func pushPresentation(for controller: LoomScreenHost) -> (id: String, spec: LoomRecord)? {
        guard case let .record(pushes)? = presentations[pushPresentationKey], boxKinds.contains(pushes["kind"]?.asString ?? ""),
              let screen = controller as? LoomScreenController, let id = screen.screenId,
              screen.meta["column"]?.isTruthy != true, styles(screen: id) else { return nil }
        return presentations[id] == nil ? (id, pushes) : ownPresentation(for: id)
    }
    private static func dismissBoxes(in window: HandlerWindow) {
        for case let box as LoomNavigationHost in LoomModals.controllers(in: window) where box.chromePlacement != nil { box.modal?.dismiss() }
    }
    public static func routePush(_ controller: LoomScreenHost, in window: HandlerWindow) -> Bool {
        guard case let .record(pushes)? = presentations[pushPresentationKey], boxKinds.contains(pushes["kind"]?.asString ?? "") else { return false }
        guard let routed = pushPresentation(for: controller) else { dismissBoxes(in: window); return false }
        if let box = LoomModals.controllers(in: window).last as? LoomNavigationHost, box.chromePlacement != nil { box.push(controller); return true }
        return present(routed.spec, stack: [controller], screen: routed.id, in: window)
    }
    @discardableResult
    public static func present(_ id: String, controller: LoomScreenHost, in window: HandlerWindow) -> Bool {
        guard let route = ownPresentation(for: id) else { return false }
        return present(route.spec, stack: [controller], screen: id, in: window)
    }
    public typealias SkinPresentationHost = (activeTab: String?, hasTab: (String) -> Bool, selectTab: (String) -> Void,
                                             selectDefaultTab: () -> Void, makeTabRoot: (String) -> LoomScreenHost?)
    public static func rebuildPresentation(in window: HandlerWindow, navigation: LoomNavigationHost, host: SkinPresentationHost) {
        let hideTabs = split?["navigationTabHeight"]?.asInt == 0
        let boxes = LoomModals.controllers(in: window).compactMap { $0 as? LoomNavigationHost }.filter { $0.chromePlacement != nil }
        if !boxes.isEmpty {
            let extracted: [(String?, [LoomScreenHost])] = boxes.compactMap { box in
                let pages = box.stack
                let id = (pages.first as? LoomScreenController)?.screenId ?? box.chromeScreenId
                box.removeAll()
                box.modal?.rootView.set(["immediateDismiss": .bool(true)])
                box.modal?.dismiss(.noMorph)
                return pages.isEmpty ? nil : (id, pages)
            }
            for (rootId, pages) in extracted {
                let target = rootId.flatMap(ownPresentation) ?? pushPresentation(for: pages[0])
                if let target, present(target.spec, stack: pages, screen: target.id, in: window, animated: false) { continue }
                if let rootId, !hideTabs, host.hasTab(rootId) {
                    let kept = pages.dropFirst()
                    pages.first?.didRemovedFromStack()
                    host.selectTab(rootId)
                    install(Array(kept.dropLast()), onto: navigation, clearStack: true)
                    if let top = kept.last { navigation.push(top, false, clearStack: kept.count == 1) }
                } else {
                    install(pages, onto: navigation, clearStack: false)
                }
            }
            if hideTabs { host.selectDefaultTab() }
            return
        }
        let stack = navigation.stack
        var index = stack.count
        while index > 1, pushPresentation(for: stack[index - 1]) != nil { index -= 1 }
        var pages = Array(stack.dropFirst(index))
        let tab = host.activeTab.flatMap(ownPresentation)
        let root = canPresentBox(in: window) ? tab.flatMap { host.makeTabRoot($0.id) } : nil
        let target = root != nil ? tab : pages.first.flatMap { pushPresentation(for: $0) }
        if target != nil, canPresentBox(in: window), !pages.isEmpty { replaceStack(of: navigation, with: Array(stack.prefix(index))) }
        if hideTabs { host.selectDefaultTab() }
        if let root { pages.insert(root, at: 0) }
        if let target { _ = present(target.spec, stack: pages, screen: target.id, in: window, animated: false) }
    }
    static func modalWidth(_ id: String?) -> Double { (official ? id.flatMap(ownPresentation)?.spec["width"]?.asDouble : nil) ?? 340 }
    private static func ownPresentation(for id: String) -> (id: String, spec: LoomRecord)? {
        guard case let .record(spec)? = presentations[id], boxKinds.contains(spec["kind"]?.asString ?? ""), styles(screen: id) else { return nil }
        return (id, spec)
    }
    private static func canPresentBox(in window: HandlerWindow) -> Bool {
        guard let bounds = window.contentHost?.bounds else { return false }
        return bounds.width >= 340 && bounds.height >= 400
    }
    private static func replaceStack(of navigation: LoomNavigationHost, with pages: [LoomScreenHost]) {
        guard !pages.isEmpty else { return }
        navigation.removeAll()
        for page in pages { navigation.stackInsert(page, at: navigation.stack.count) }
        if navigation.stack.count == 1 { navigation.gotoEmpty(false) } else { navigation.to(index: navigation.stack.count - 1) }
    }
    private static func install(_ pages: [LoomScreenHost], onto navigation: LoomNavigationHost, clearStack: Bool) {
        guard !pages.isEmpty else { return }
        if clearStack {
            for old in navigation.stack where old !== navigation.empty && !pages.contains(where: { $0 === old }) { old.didRemovedFromStack() }
        }
        let base = clearStack ? [navigation.empty] : navigation.stack
        replaceStack(of: navigation, with: base.filter { existing in !pages.contains { $0 === existing } } + pages)
    }
    private static func present(_ presentation: LoomRecord, stack: [LoomScreenHost], screen id: String, in window: HandlerWindow, animated: Bool? = nil) -> Bool {
        guard let root = stack.first, canPresentBox(in: window), let bounds = window.contentHost?.bounds else { return false }
        root._frameRect = bounds; root.loadViewIfNeeded()
        let navigation = LoomNavigationHost(root, window)
        navigation._frameRect = bounds; navigation.containerView.frame = bounds
        navigation.doSomethingOnEmptyBack = { [weak navigation] in navigation?.modal?.close() }
        navigation.pushInterceptor = { [weak window] pushed in
            guard let window, pushPresentation(for: pushed) == nil, (pushed as? LoomScreenController)?.screenId.flatMap(ownPresentation) == nil, let main = window.mainNavigation else { return false }
            dismissBoxes(in: window); main.push(pushed); return true
        }
        let animate = animated ?? (motionDuration != 0 && !Platform.current.accessibility.reduceMotion)
        let animation: ModalAnimationType = presentation["animation"]?.asString == "fade" ? .alpha : .bottomToCenter
        let dim = presentation["dim"]?.asString.flatMap(LoomSkinMenuStyle.color).map { PlatformColor($0) }
        let isBox = presentation["kind"]?.asString != "layer", chrome = navigation.modalOptions
        chrome.radius = modalCornerRadius.map { CGFloat($0) }; chrome.placement = .record(presentation)
        chrome.dynamicBackground = { dim ?? PlatformColor(UInt32(ContainerLayout.metric("dimRGB")), ContainerLayout.metric("dim")) }
        chrome.install(screenId: id, layer: !isBox)
        if stack.count > 1 {
            for page in stack.dropFirst() { page._frameRect = bounds; navigation.stackInsert(page, at: navigation.stack.count) }
            navigation.to(index: navigation.stack.count - 1)
        }
        if animated == false { navigation.controller.readyOnce() }
        if isBox, let screen = navigation.controller as? LoomScreenController { chrome.chromeFooter = LoomSkinBoxChrome.footer(screen, id: stack.count == 1 ? id : nil, box: navigation) }
        LoomScreens.present(navigation, for: window, style: LoomModalStyle(animation, animated: animate), replacesSameClass: !isBox)
        return true
    }
    public static func installChrome(_ resolver: LoomScreenResolver, _ watcher: LoomOverrideWatcher) -> [LoomOverrideWatcher.Subscription] {
        LoomModals.skinned = { chromeDocument($0, screen: $1, resolver: resolver) }
        NavigationBarStyle.makeContext = NavigationBarStyle.makeContext.map { make in { let context = make(); return style?("navigation.bar", context, .bundled) ?? context } }
        NavigationBarStyle.skinned = { bundled, controller in
            let screen = controller as? LoomScreenController
            return screen?.meta["sensitive"]?.isTruthy == true ? bundled : navigationDocument(bundled, screen: screen?.screenId, resolver: resolver)
        }
        return [watcher.observe(id: "modal.chrome", prepare: {}) { _ in LoomModals.refreshLayerChrome() }, watcher.observe(id: "navigation.bar", prepare: {}) { _ in NavigationBarStyle.refresh() }]
    }
    public static func refresh(_ resolver: LoomScreenResolver, show: (() -> Void)? = nil) {
        menuResolver = official && tokens["menuIconGap"] != nil && implemented.contains("MenuRowFrame") ? resolver : nil
        generation &+= 1; resolver.userPrelude?.componentsChanged()
        show?()
        LoomArtwork.install(resolver, isDark: { presentation.colors.isDark }) { apply($1, id: $0, document: $2, origin: $3) }
        TelegramThemeInk.refresh(resolver, contracts: implemented); chromeChanged?()
        let watcher = resolver.directory.map(LoomOverrideWatcher.shared)
        if LoomView.isReplacingAppearance { watcher?.reloadAll() }
        NotificationCenter.default.post(name: changed, object: nil)
        if let watcher, !LoomView.isReplacingAppearance { watcher.notify(watcher.subscribedIDs) }
    }
    static func apply(_ context: LoomUIContext, id: String?, document: Document, origin: LoomScreenOrigin) -> LoomUIContext {
        guard let style, let id else { return context }
        guard document.meta["sensitive"]?.isTruthy != true, official || LoomScreenResolver.lockedScreen?(id) != true else { return bundled(unskinned?(context) ?? context) }
        if case .userPreludeFallback = origin { return keepsBuiltInLook(id) ? bundled(context) : context }
        let styled = style(id, context, origin)
        return keepsBuiltInLook(id) ? bundled(styled) : styled
    }
    static func bundled(_ context: LoomUIContext) -> LoomUIContext { bundledIcons?(context) ?? context }
}

public extension LoomNavigationHost {
    var modalOptions: LoomSkinBoxChrome { LoomSkinBoxChrome.options(for: self) }
}

final class LoomChromeTheme {
    private let subscription: Disposable
    init(_ update: @escaping (TelegramPresentationTheme) -> Void) {
        var current = ObjectIdentifier(theme)
        subscription = themeSignal.start(next: { next in
            guard ObjectIdentifier(next) != current else { return }
            current = ObjectIdentifier(next)
            update(next)
        })
    }
    deinit { subscription.dispose() }
}

public final class LoomSkinBoxChrome {
    private static let options = NSMapTable<LoomNavigationHost, LoomSkinBoxChrome>.weakToStrongObjects()
    private weak var navigation: LoomNavigationHost?
    private let observedScreens = NSHashTable<LoomScreenController>.weakObjects()
    var radius: CGFloat?
    var placement: Value?
    var chromeScreen: String?
    var chromeFooter: ModalInteractions? { didSet { footerHeight = chromeFooter?.height ?? 0 } }
    private var footerHeight: CGFloat = 0
    public var fillsWindow = false
    public var isClosable = true
    public var dynamicBackground: (() -> PlatformColor)?
    public var onEscape: (() -> KeyHandlerResult)?
    fileprivate static func options(for navigation: LoomNavigationHost) -> LoomSkinBoxChrome {
        if let chrome = options.object(forKey: navigation) { return chrome }
        let chrome = LoomSkinBoxChrome()
        chrome.navigation = navigation
        options.setObject(chrome, forKey: navigation)
        return chrome
    }
    func install(screenId: String, layer: Bool) {
        guard let navigation else { return }
        if layer { navigation.hidesBarChromeAboveRoot = true } else { navigation.hidesBarChrome = true }
        chromeScreen = screenId
        let previous = navigation.controllerDidChange
        navigation.controllerDidChange = { [weak self, weak navigation] in
            previous?()
            guard let navigation else { return }
            self?.observe(navigation.controller)
            navigation.modal?.updateHeader(animated: true)
            if let self, let height = chromeFooter?.height, height != (navigation.stack.count > 1 ? 0 : footerHeight) { navigation.modal?.setInteractionHeight(height: footerHeight - height) }
        }
        observe(navigation.controller)
    }
    var header: (left: ModalHeaderData?, center: ModalHeaderData?, right: ModalHeaderData?)? {
        guard chromeScreen != nil, let navigation else { return nil }
        let top = navigation.controller
        guard navigation.stack.count > 1 || !navigation.hidesBarChromeAboveRoot && !Self.drawsOwnHeader(top) else { return nil }
        let screen = top as? LoomScreenController
        let title = screen.flatMap { screen in Self.text(screen, "titleState").flatMap { $0.isEmpty ? nil : screen.localize($0) } } ?? top.defaultBarTitle
        let subtitle = screen.flatMap { Self.text($0, "subtitleState") }, menu = screen.flatMap(Self.menu)
        let left = navigation.stack.count > 1 ? ModalHeaderData(image: theme.icons[.chatNavigationBack], isCloseButton: false) : menu != nil && chromeFooter == nil && screen?.doneModalHeader == nil ? ModalHeaderData(isCloseButton: true) : nil
        return (left, ModalHeaderData(title: title, subtitle: subtitle), left == nil && chromeFooter != nil && screen?.doneModalHeader != nil ? nil : screen?.doneModalHeader ?? menu ?? ModalHeaderData(isCloseButton: true))
    }
    static func footer(_ screen: LoomScreenController, id: String?, box: LoomNavigationHost) -> ModalInteractions? {
        let registered = screen.meta["button"] == nil && screen.meta["cancelButton"] == nil ? id.flatMap(LoomScreenRegistry.entry) : nil, meta = (try? registered?.source.document())?.meta ?? screen.meta
        let (accept, cancel) = (acceptTitle(screen, meta), meta["cancelButton"]?.asString.map { screen.localize($0) })
        guard let title = accept ?? cancel else { return nil }
        let height = screen.meta["buttonHeight"]?.asDouble.flatMap { $0.isFinite && $0 > 0 ? CGFloat($0) : nil } ?? LoomScreens.defaultButtonHeight(screen: screen.meta["sensitive"]?.isTruthy == true ? nil : screen.screenId)
        let interactions = ModalInteractions(acceptTitle: title, accept: { [weak screen, weak box] in
            guard let screen, accept != nil else { box?.modal?.close(); return }
            screen.handle("primary", directInput: Platform.current.input.currentEvent?.kind == .mouseUp)
        }, cancelTitle: accept == nil ? nil : cancel, cancel: accept == nil || cancel == nil ? nil : { [weak screen, weak box] in
            guard let screen, !screen.handle("cancel") else { return }
            box?.leaveStack { [weak box] in box?.modal?.close() }
        }, height: height, alignCancelLeft: meta["cancelAlign"] == "leading", singleButton: accept == nil || cancel == nil)
        interactions.contentFlowsBehind = false
        return interactions
    }
    private static func button(_ screen: LoomScreenController) -> LoomRecord { if case let .record(button)? = screen.boundState("buttonState") { button } else { [:] } }
    private static func acceptTitle(_ screen: LoomScreenController, _ meta: LoomRecord) -> String? {
        meta["button"]?.asString.map { screen.localize(button(screen)["title"]?.asString ?? $0) }
    }
    private static func menu(_ screen: LoomScreenController) -> ModalHeaderData? {
        screen.syncBarButtons()
        guard case let .record(spec)? = screen.boundState("boxMenu") ?? screen.barButtonActions?.last(where: { if case let .record(button) = $0 { button["hidden"]?.isTruthy != true } else { false } }), spec["hidden"]?.isTruthy != true else { return nil }
        let image = spec["image"]?.asString.flatMap { screen.environment.context.theme.images?($0) }, title = spec["title"]?.asString ?? "", id = spec["id"]?.asString
        return image == nil && title.isEmpty ? nil : ModalHeaderData(title: title.isEmpty ? nil : title, image: image, handler: { [weak screen] in if let id { _ = screen?.performBarButton(id) } else { screen?.handle("boxMenu") } }, isCloseButton: false, accessibilityLabel: spec["label"].map { screen.localize($0.text) })
    }
    private static func drawsOwnHeader(_ page: LoomScreenHost) -> Bool {
        page.barHeight == 0 && (page as? LoomScreenController).map { Self.text($0, "titleState")?.isEmpty != false && $0.defaultBarTitle.isEmpty } ?? true
    }
    private static func text(_ screen: LoomScreenController, _ key: String) -> String? {
        screen.meta[key]?.asString.flatMap { screen.loomView?.runtime.value(of: $0)?.asString }
    }
    private func observe(_ top: LoomScreenHost) {
        guard let screen = top as? LoomScreenController, !observedScreens.contains(screen) else { return }
        observedScreens.add(screen)
        let refresh = { [weak navigation, weak screen] in
            guard let screen, let navigation, navigation.controller === screen else { return }
            if navigation.stack.count == 1, let title = Self.acceptTitle(screen, screen.meta) { navigation.modalOptions.chromeFooter?.updateFooter { ($0.title, $0.loading) = (title, Self.button(screen)["loading"]?.isTruthy == true) } }
            navigation.modal?.updateHeader(animated: false)
        }
        ["titleState", "subtitleState", "doneState", "doneEnabled", "buttonState", "boxMenu", "rightButton", "barButtons"].compactMap { screen.meta[$0]?.asString }.forEach { screen.observe($0) { _ in refresh() } }
        guard case let .record(spec)? = placement, spec["kind"]?.asString == "layer" || spec["top"] != nil, screen.onContentHeight == nil else { return }
        var last = screen.listHeight
        screen.onContentHeight = { height in if height != last { last = height; refresh() } }
    }
}
