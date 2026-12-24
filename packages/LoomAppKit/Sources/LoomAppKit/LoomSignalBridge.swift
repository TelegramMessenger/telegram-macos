import AppKit
@_exported import LoomCore; @_exported import LoomSignalBridge
@_exported import LoomUI
@_exported import PlatformLoom
import PlatformMac
@_exported import PlatformServices
import ColorPalette; import Strings
import SwiftSignalKit

extension LoomView: @retroactive MacWidgetSurface {}

private final class ControllerSignalBox {
    let ready = Promise<Bool>()
    let isKeyWindow = Promise<Bool>(false)
    let viewOnStage = ValuePromise<Bool>(false, ignoreRepeated: true)
    let atomicSize = Atomic<NSSize>(value: .zero)
    let changes = ValuePipe<Void>()
}
private let controllerSignalLock = NSLock()
private extension LoomController {
    var signals: ControllerSignalBox {
        Window.installLoomBridge()
        if let box = signalBox as? ControllerSignalBox { return box }
        controllerSignalLock.lock()
        defer { controllerSignalLock.unlock() }
        return signalBoxLocked()
    }

    func signalBoxLocked() -> ControllerSignalBox {
        if let box = signalBox as? ControllerSignalBox { return box }
        let box = ControllerSignalBox()
        _ = box.atomicSize.swap(currentSize)
        if didSetReady { box.ready.set(.single(true)) }
        signalBox = box
        return box
    }
}
public typealias View = LoomHostView
public extension View {
    var _window: Window? { super.window as? Window }
}
public extension LoomHost {
    func clipToBounds() {
        appKitView?.wantsLayer = true
        appKitView?.layer?.masksToBounds = true
    }

    func observeFrame(_ changed: @escaping () -> Void) -> () -> Void {
        let observer = NotificationCenter.default.addObserver(forName: View.frameDidChangeNotification, object: self, queue: nil) { _ in changed() }
        return { NotificationCenter.default.removeObserver(observer) }
    }
}
public extension LoomSearchField {
    static func type(_ event: NSEvent, in target: LoomFocusTarget?) { if let input = target as? NSTextView, input.delegate is LoomSearchField { input.keyDown(with: event) } }
}
public extension LoomView {
    func scrollWheel(with event: PlatformInputEvent, scrolling element: Element) { if let event = event as? NSEvent { scrollWheel(with: event, scrolling: element) } }
    @_disfavoredOverload func pagerWheel(_ event: PlatformInputEvent) -> Bool { (event as? LoomInputEvent).map { pagerWheel($0) } == true }
}
public extension LoomSections {
    @_disfavoredOverload func handleScrollEvent(_ event: PlatformInputEvent) -> Bool { (event as? LoomInputEvent).map { handleScrollEvent($0) } == true }
}
public final class HostedPageStrip: NSPageController, NSPageControllerDelegate, PageStrip {
    private weak var source: PageStripSource?
    private let cache = NSCache<NSString, NSViewController>()
    private let pages = NSMapTable<NSViewController, AnyObject>.weakToStrongObjects()
    public var selectedPage: HostedPage? { pages.object(forKey: selectedViewController) as? HostedPage }

    public func install(in host: LoomHost, source: PageStripSource, cacheLimit: Int) {
        self.source = source
        host.appKitView.map { view = $0 }
        cache.countLimit = cacheLimit
        transitionStyle = .horizontalStrip
        delegate = self
    }

    public func invalidatePage(_ identifier: String) { cache.removeObject(forKey: identifier as NSString) }

    public func animateSelection(to index: Int) {
        NSAnimationContext.runAnimationGroup({ _ in self.animator().selectedIndex = index }) { [weak self] in
            self?.source?.pageTransitionEnded()
        }
    }

    public func pageController(_ sender: NSPageController, identifierFor object: Any) -> String {
        source?.pageIdentifier(for: object) ?? ""
    }

    public func pageController(_ sender: NSPageController, viewControllerForIdentifier identifier: String) -> NSViewController {
        if let page = cache.object(forKey: identifier as NSString) { return page }
        let page = NSViewController()
        guard let content = source?.makePage(for: identifier), let host = content.pageHost.appKitView else { return page }
        page.view = host
        pages.setObject(content, forKey: page)
        cache.setObject(page, forKey: identifier as NSString)
        return page
    }

    public func pageController(_ sender: NSPageController, prepare page: NSViewController, with object: Any?) {
        guard let object, let content = pages.object(forKey: page) as? HostedPage else { return }
        source?.prepare(content, for: object)
    }

    public func pageController(_ sender: NSPageController, frameFor object: Any?) -> CGRect {
        object.flatMap { source?.pageFrame(for: $0) } ?? view.bounds
    }

    public func pageControllerWillStartLiveTransition(_ sender: NSPageController) { source?.pageTransitionBegan() }
    public func pageController(_ sender: NSPageController, didTransitionTo object: Any) {
        if arrangedObjects.indices.contains(selectedIndex) { source?.pageSelectionChanged(to: selectedIndex) }
    }
    public func pageControllerDidEndLiveTransition(_ sender: NSPageController) { source?.pageTransitionEnded() }

    #if !APP_STORE
    @objc(_updateTemplateImageCache) func skipTemplateImageCache() {}
    #endif
}

public extension LoomController {
    var _window: Window? { get { storedWindow as? Window } set { storedWindow = newValue } }
    var window: Window? { hostWindow as? Window }
    var ready: Promise<Bool> { signals.ready }
    var isKeyWindow: Promise<Bool> { signals.isKeyWindow }
    var viewOnStage: Signal<Bool, NoError> { signals.viewOnStage.get() }
    var atomicSize: Atomic<NSSize> { signals.atomicSize }
}

public extension LoomScreenHost {
    func focusHostedInput() {
        guard let window = view.window else { return }
        let inner = (self as? LoomNavigationHost)?.controller ?? self
        guard let target = inner.firstResponder() ?? firstResponder(), window.focusTarget !== target else { return }
        window.makeFirstResponder(target)
    }
}

public extension LoomNavigationHost {
    var controllerChanges: Signal<Void, NoError> { signals.changes.signal() }
}

public extension Window {
    static func makeDocumentWindow(name: String, title: String, size: CGSize, minimum: CGSize) -> Window {
        let window = Window(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
        window.name = name
        window.title = title
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.minSize = minimum
        return window
    }

    static func makeDialogWindow(_ content: LoomView, title: String, background: PlatformColor, isDark: Bool) -> Window {
        let window = Window(contentRect: content.frame, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = title
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        if #available(macOS 10.14, *) { window.appearance = .init(named: isDark ? .darkAqua : .aqua) }
        window.backgroundColor = background.nsColor
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.contentView = content
        return window
    }

    static func makePickerWindow(_ content: LoomScreenHost, name: String, size: CGSize) -> Window {
        let origin = Platform.current.screens.main.map {
            CGPoint(x: $0.frame.minX + floorToScreenPixels(System.backingScale, ($0.frame.width - size.width) / 2), y: $0.frame.minY + floorToScreenPixels(System.backingScale, ($0.frame.height - size.height) / 2))
        } ?? .zero
        let window = Window(contentRect: CGRect(origin: origin, size: size), styleMask: [.fullSizeContentView, .borderless, .closable, .titled], backing: .buffered, defer: true)
        window.minSize = size
        window.name = name
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .visible
        window.animationBehavior = .alertPanel
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.isOpaque = true
        window.level = .normal
        window.toolbar = NSToolbar(identifier: "window")
        window.toolbar?.showsBaselineSeparator = false
        window.initSaver()
        window.contentView = content.view
        return window
    }

    static func makeGalleryWindow(_ frame: CGRect, title: String, on screen: PlatformScreen?) -> Window {
        let window = Window(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false, screen: screen?.nativeScreen)
        window.colorSpace = nil
        window.contentView?.wantsLayer = true
        window.level = .popUpMenu
        window.title = title
        window.isOpaque = false
        window.backgroundColor = .clear
        return window
    }

    static func makePlaybackWindow(_ frame: CGRect, on screen: PlatformScreen, routingKeysTo parent: Window?) -> Window {
        let window = Window(contentRect: frame, styleMask: [.fullSizeContentView, .borderless], backing: .buffered, defer: true, screen: screen.nativeScreen)
        window.keyRoutingParent = parent
        window.colorSpace = nil
        window.isReleasedWhenClosed = false
        window.isOpaque = true
        window.hasShadow = false
        window.level = .screenSaver
        return window
    }

    func refocus() { applyResponderIfNeeded() }
    var exposure: Signal<Bool, NoError> { combineLatest(visibility, takeOcclusionState) |> map { [weak self] _, _ in self?.isExposed == true } }

    var unoccluded: Signal<Bool, NoError> { takeOcclusionState |> map { $0.contains(.visible) } }
    var isPinned: Bool { get { level == .popUpMenu } set { level = newValue ? .popUpMenu : .normal } }

    func styleForCall() {
        isOpaque = true
        level = .normal
        applyChrome(.standard)
    }

    func hostCall(_ page: LoomScreenHost) -> LoomNavigationHost {
        let navigation = LoomNavigationHost(LoomScreenHost.self, page, self)
        navigation._frameRect = CGRect(origin: .zero, size: frame.size)
        navigation.alwaysAnimate = true
        navigation.viewWillAppear(false)
        animationBehavior = .none
        if isVisible { attachCall(navigation) }
        return navigation
    }

    func attachCall(_ content: LoomScreenHost) {
        let view = content.view
        view.layer?.cornerRadius = 20
        if #available(macOS 10.15, *) { view.layer?.cornerCurve = .continuous }
        view.alphaValue = 1
        view.frame = contentView?.frame ?? .zero
        contentView = view
    }

    func detachCall() {
        contentView?.removeFromSuperview()
        contentView = nil
    }

    func contentPoint(of event: PlatformInputEvent) -> CGPoint? {
        guard let contentView else { return nil }
        let point = contentView.convert(event.locationInWindow, from: nil)
        return CGPoint(x: point.x, y: contentView.isFlipped ? point.y : contentView.bounds.height - point.y)
    }

    func afterFullScreen(_ action: @escaping () -> Void) {
        toggleFullScreen(nil)
        _windowDidExitFullScreen = action
    }

    func presentCall<Flight: LoomWindowFlight>(_ flight: Flight.Type, _ content: LoomScreenHost, source: LoomWindowSource?, completion: @escaping () -> Void) -> Flight? {
        alphaValue = 1
        return LoomWindowTransitionHost.present(flight, window: self, content: content.view, source: source, cornerRadius: 20, attach: { [weak self] in self?.attachCall(content) }, completion: completion)
    }

    func dismissCall<Flight: LoomWindowFlight>(_ flight: Flight.Type, _ content: LoomScreenHost, source: LoomWindowSource?, completion: @escaping () -> Void) {
        LoomWindowTransitionHost.dismiss(flight, window: self, content: content.view, source: source, cornerRadius: 20, completion: completion)
    }

    func matchLevel(of window: PlatformWindow) { if let window = window as? NSWindow { level = window.level } }

    func presentDialog(size: CGSize) {
        setContentSize(size)
        center()
        Platform.current.application.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
    }

    func hideDialog() { orderOut(nil) }

    func markDocumentEdited(_ edited: Bool) { isDocumentEdited = edited }

    func presentDocument(_ content: LoomScreenHost, installHandlers: () -> Void) {
        content._frameRect = contentView?.bounds ?? .zero
        contentView = content.view
        initSaver()
        installHandlers()
        content.viewWillAppear(false)
        content.viewDidAppear(false)
        center()
        makeKeyAndOrderFront(nil)
    }

    func detachDocument(_ content: LoomScreenHost) {
        content.viewWillDisappear(false)
        content.viewDidDisappear(false)
        contentView = nil
    }

    func performDrag(_ event: PlatformInputEvent) { (event as? NSEvent).map(performDrag(with:)) }

    static func confirmCritical(_ title: String, _ text: String, keep: String, destroy: String) -> Bool {
        let alert = NSAlert()
        (alert.alertStyle, alert.messageText, alert.informativeText) = (.critical, title, text)
        alert.addButton(withTitle: keep)
        let button = alert.addButton(withTitle: destroy)
        if #available(macOS 11.0, *) { button.hasDestructiveAction = true }
        Platform.current.application.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertSecondButtonReturn
    }

    private static let loomBridgeInstalled: Void = {
        var bridge = LoomWindowBridge()
        bridge.inLiveSwiping = { ($0 as? Window)?.inLiveSwiping == true }
        bridge.navigationSwipeBlocked = { ($0 as? Window)?.navigationSwipeBlocked == true }
        bridge.blocksNavigationSwipe = { ($0 as? Window).map { $0.blocksNavigationSwipe?($0) == true } ?? false }
        bridge.abortSwiping = { ($0 as? Window)?.abortSwiping() }
        bridge.acceptsFirstMouse = { ($0 as? Window)?.acceptFirstMouse ?? true }
        bridge.ensureSwipeBlocker = { w, f in if let w = w as? Window, w.blocksNavigationSwipe == nil { w.blocksNavigationSwipe = f } }
        bridge.setScrollWheelHandler = { w, o, f in if let w = w as? Window { w.set(mouseHandler: { ($0 as? NSEvent).map(f) == true ? .invoked : .rejected }, with: o, for: .scroll, priority: .gesture) } }
        bridge.trackSwipe = { w, v, f in (w as? Window)?.trackSwipe(for: v, f) }
        bridge.removeAllHandlers = { w, o in if let w = w as? Window { w.removeAllHandlers(for: o) } }
        bridge.removeObserver = { w, o in if let w = w as? Window { w.removeObserver(for: o) } }
        bridge.removeKeyHandler = { w, o, code in if let w = w as? Window, let key = KeyboardKey(rawValue: code) { w.remove(object: o, for: key) } }
        bridge.setKeyHandler = { w, o, code, priority, flags, f in
            guard let window = w as? Window, let key = KeyboardKey(rawValue: code) else { return }
            window.set(handler: { ($0 as? NSEvent).map(f) ?? .rejected }, with: o, for: key, priority: priority, modifierFlags: flags.map { PlatformModifierFlags(rawValue: $0.rawValue) })
        }
        bridge.setResponder = { w, o, priority, f in if let w = w as? Window { w.set(responder: f, with: o, priority: priority) } }
        bridge.applyResponderIfNeeded = { ($0 as? Window)?.applyResponderIfNeeded() }
        LoomView.windowBridge = bridge; CGContext.applyContentFilter = { ContentFilter.current.apply(toNative: $0) }
        ContainerLayout.onInstallTokens = { Window.applyLayoutTokens($0) }
        NavigationBarStyle.blurEnabled = { Platform.current.glass.blurEnabled }
        NavigationBarStyle.loadBundled = {
            guard let url = Bundle.module.url(forResource: "navigation.bar", withExtension: "loomb", subdirectory: "Loom"),
                  let data = try? Data(contentsOf: url), let document = try? Document(data: data, limits: .bundled) else {
                preconditionFailure("Missing bundled navigation.bar")
            }
            return document
        }
        LoomController.makeSignalBox = { ControllerSignalBox() }
        LoomController.onReady = { ($0.signalBox as? ControllerSignalBox)?.ready.set(.single(true)) }
        LoomController.onSizeChange = { controller, size in _ = (controller.signalBox as? ControllerSignalBox)?.atomicSize.swap(size) }
        LoomController.onStageChange = { controller, onStage in (controller.signalBox as? ControllerSignalBox)?.viewOnStage.set(onStage) }
        LoomController.onKeyWindowChange = { controller, isKey in (controller.signalBox as? ControllerSignalBox)?.isKeyWindow.set(.single(isKey)) }
        LoomController.onNavigationChange = { ($0.signalBox as? ControllerSignalBox)?.changes.putNext(()) }
        LoomController.waitUntilReady = { controller, action in
            let disposable = (controller.ready.get() |> take(1) |> deliverOnMainQueue).start(next: { _ in action() })
            return { disposable.dispose() }
        }
    }()

    static func installLoomBridge() { _ = loomBridgeInstalled }
}

public extension WindowSaver {
    static func find(for window: Window) -> WindowSaver {
        find(name: window.name, frame: window.frame, isFullScreen: window.isFullScreen)
    }
}

public extension LoomImage {
    @_disfavoredOverload
    func precomposed(_ color: PlatformColor?, flipVertical: Bool = false, flipHorizontal: Bool = false, scale: CGFloat = System.backingScale, zoom: CGFloat = 1) -> CGImage {
        precomposed(color?.cgColor, flipVertical: flipVertical, flipHorizontal: flipHorizontal, scale: scale, zoom: zoom)
    }
}

public extension CAMediaTimingFunctionName {
    var loomMotionCurve: String { self == .easeInEaseOut ? "easeInOut" : rawValue }
}

public extension PlatformImage {
    init(_ image: LoomImage) { self.init(image.nsImage) }
}

extension Window: PlatformAppearanceWindow {
    public static var appearanceTransition: ((Window, CGImage, Bool, Bool?) -> Bool)?
    public static var cancelAppearanceTransition: ((Window) -> Bool)?
    public func prepareAppearanceChange(animated: Bool, dark: Bool, bubbled: Bool?) -> (() -> Void)? {
        let interrupted = Window.cancelAppearanceTransition?(self) == true
        guard animated, !interrupted, let content = contentView, isVisible,
              occlusionState.contains(.visible), windowNumber > 0, let image = windowImageShot() else { return nil }
        return {
            guard Window.appearanceTransition?(self, image, dark, bubbled) != true else { return }
            let cover = LoomPresentationHost(frame: self.bounds)
            cover.layer?.contents = image
            content.addSubview(cover)
            cover._change(opacity: 0, animated: true, removeOnCompletion: false, duration: 0.2) { [weak cover] _ in cover?.removeFromSuperview() }
        }
    }
    public func layoutAfterAppearanceChange() { contentView?.layoutSubtreeIfNeeded() }
    public func apply(appearance: PlatformAppearance, background: PlatformColor, titlebar: PlatformColor) {
        contentView?.background = background.cgColor
        contentView?.subviews.first?.background = background.cgColor
        self.appearance = appearance.nsAppearance
        if !showsFilledTitlebar { backgroundColor = titlebar.nsColor }
        titlebarAppearsTransparent = true
    }
}

public extension EmptyAvatartType {
    static func icon(_ colors: (top: PlatformColor, bottom: PlatformColor), icon: CGImage, iconSize: CGSize, cornerRadius: CGFloat? = nil) -> Self {
        .icon(colors: (colors.top.cgColor, colors.bottom.cgColor), icon: icon, iconSize: iconSize, cornerRadius: cornerRadius)
    }
}
