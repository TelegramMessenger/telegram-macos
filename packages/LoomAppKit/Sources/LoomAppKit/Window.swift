import PlatformServices
import Cocoa
import LoomCore
import LoomNavigation
import LoomUI
import SwiftSignalKit
import Strings

public class AppWindow: Window {
    #if DEBUG
    private var headlessPointer = NSPoint.zero

    public override var mouseLocationOutsideOfEventStream: NSPoint {
        LoomHeadless.enabled ? headlessPointer : super.mouseLocationOutsideOfEventStream
    }

    public override func sendEvent(_ event: NSEvent) {
        if LoomHeadless.enabled { headlessPointer = event.locationInWindow }
        super.sendEvent(event)
    }

    public override var backingScaleFactor: CGFloat { LoomHeadless.enabled ? LoomHeadless.scale : super.backingScaleFactor }

    public override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        super.setFrame(LoomHeadless.enabled ? LoomHeadless.frame : frameRect, display: flag)
    }

    public override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        LoomHeadless.enabled ? LoomHeadless.frame : super.constrainFrameRect(frameRect, to: screen)
    }
    #endif
}

open class Window: NSWindow, PlatformNamedWindow {
    public var name: String = "TGUIKit.Window"
    public let router = LoomWindowRouter()
    public var shortcuts: Shortcuts = .shared
    public var blocksSwipe: ((NSWindow) -> Bool)?
    public var closeModalPresentations: ((Window) -> Void)?
    public weak var keyRoutingParent: Window?
    private var isWindowFrameMouseGesture = false
    private var isSystemWindowDragGesture = false
    fileprivate private(set) var hitTestsWindowDragRegions = false
    private weak var claimedDragHit: PlatformHost?
    static var dragsOnControlCommandGesture: () -> Bool = { UserDefaults.standard.bool(forKey: "NSWindowShouldDragOnGesture") }
    private var saver:WindowSaver?
    public  var initFromSaver:Bool = false
    public  var copyhandler:(()->Void)? = nil
    public  var pastehandler:(()->Bool)? = nil

    public var closeInterceptor:(()->Bool)? = nil
    public weak var rootViewController: LoomController?
    public var undoHistory: UndoManager?
    public override var undoManager: UndoManager? { undoHistory ?? super.undoManager }
    public var onToggleFullScreen:((Bool)->Void)? = nil

    public var isPushToTalkEquaivalent:((NSEvent)->Bool)?

    private let visibleObserver: ValuePromise<Bool> = ValuePromise(true, ignoreRepeated: true)

    public static var lastHandledControlClickTimestamp: CFTimeInterval?

    public var acceptFirstMouse: Bool = true

    public static func makeCallWindow(rect: CGRect, minSize: CGSize, name: String, appearance: PlatformAppearance) -> Window {
        let window = Window(contentRect: rect, styleMask: [.fullSizeContentView, .borderless, .miniaturizable, .closable, .titled, .resizable], backing: .buffered, defer: true)
        window.minSize = minSize
        window.name = name
        window.acceptFirstMouse = false
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.animationBehavior = .alertPanel
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.level = .normal
        window.appearance = appearance.nsAppearance
        window.initSaver()
        if window.frame.width < rect.width || window.frame.height < rect.height { window.setFrame(rect, display: true) }
        return window
    }

    private static let layoutDocument: Document = {
        guard let url = Bundle.module.url(forResource: "window.layout", withExtension: "loomb", subdirectory: "Loom"),
              let data = try? Data(contentsOf: url), let document = try? Document(data: data, limits: .bundled) else {
            preconditionFailure("Missing bundled window.layout")
        }
        return document
    }()

    private static let layoutPlan = LoomLayoutPlan(document: layoutDocument)
    private static let controls = Atomic(value: LoomLayoutPlan(document: layoutDocument).evaluate("controls", []))

    public static func applyLayoutTokens(_ tokens: [String: Int]) {
        let layout = LoomLayoutPlan(document: layoutDocument, tokens: .record(tokens.mapValues(Value.int)))
        let next = layout.evaluate("controls", [])
        guard controls.swap(next) != next else { return }
        all.filter(\.usesStandardInset).forEach { $0.applyStandardInset() }
    }

    private static var all: [Window] { NSApp?.windows.compactMap { $0 as? Window } ?? [] }
    private var usesStandardInset = false

    private func applyStandardInset() {
        let controls = Window.controls.with { $0 }
        let prefix = self is AppWindow ? "main" : "panel"
        setTrafficLightsInset(NSPoint(x: controls.dimension(prefix + "X"), y: controls.dimension(prefix + "Y")))
        usesStandardInset = true
    }

    private var _trafficLightsInset: NSPoint?
    private var _trafficLightsDefaults: [NSWindow.ButtonType: NSPoint] = [:]
    public func setTrafficLightsInset(_ inset: NSPoint?) {
        usesStandardInset = false
        _trafficLightsInset = inset
        applyTrafficLightsInset()
    }

    public static var trafficLightsOnRight = false {
        didSet {
            guard trafficLightsOnRight != oldValue else { return }
            all.forEach { $0.applyTrafficLightsInset() }
        }
    }

    private func applyTrafficLightsInset() {
        guard !isFullScreen, let inset = _trafficLightsInset ?? (Window.trafficLightsOnRight || !_trafficLightsDefaults.isEmpty ? .zero : nil) else { return }
        let kinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        for kind in kinds {
            guard let button = standardWindowButton(kind) else { continue }

            if _trafficLightsDefaults[kind] == nil {
                _trafficLightsDefaults[kind] = button.frame.origin
            }
            let base = _trafficLightsDefaults[kind] ?? button.frame.origin
            let placement = Window.layoutPlan.evaluate("button", [.double(base.x), .double(base.y), .double(button.frame.width),
                button.superview.map { .double($0.bounds.width) } ?? .null, .double(inset.x), .double(inset.y), .bool(Window.trafficLightsOnRight)])
            button.setFrameOrigin(NSPoint(x: placement.dimension("x"), y: placement.dimension("y")))
        }
        if let titlebar = standardWindowButton(.closeButton)?.superview {
            applyTitlePlacement(in: titlebar)
        }
    }

    private var titleLeadingX: CGFloat?
    private var titlePlacedX: CGFloat?

    private func applyTitlePlacement(in titlebar: NSView) {
        guard let field = titlebar.subviews.first(where: { $0 is NSTextField }) else { return }
        let current = field.frame.minX
        if current != titlePlacedX || titleLeadingX == nil {
            titleLeadingX = current
        }
        guard let leading = titleLeadingX else { return }
        let target = Window.layoutPlan.evaluate("title", [.double(leading), .double(field.frame.width), .double(titlebar.bounds.width), .bool(Window.trafficLightsOnRight)]).dimension("x")
        titlePlacedX = target
        if current != target {
            field.setFrameOrigin(NSPoint(x: target, y: field.frame.minY))
        }
    }

    public static var controlsInset: CGFloat {
        controls.with { $0.dimension("inset") }
    }

    public enum ChromeMode {
        case compact
        case standard
    }

    private var requestedChrome: ChromeMode = .standard
    public var showsFilledTitlebar = false {
        didSet {
            if oldValue != showsFilledTitlebar { applyChrome(requestedChrome) }
        }
    }

    public func applyChrome(_ mode: ChromeMode) {
        requestedChrome = mode
        let previousFrame = self.frame
        defer {
            if !isFullScreen, self.frame != previousFrame {
                self.setFrame(previousFrame, display: false)
            }
            if let undimmed { appearance = undimmed.window }
        }
        switch showsFilledTitlebar ? .compact : mode {
        case .compact:
            self.toolbar = nil
            self.styleMask.remove(.fullSizeContentView)
            self.titlebarAppearsTransparent = showsFilledTitlebar
            self.titleVisibility = .visible
            self.setTrafficLightsInset(nil)
        case .standard:
            self.styleMask.insert(.fullSizeContentView)
            self.titlebarAppearsTransparent = true
            self.titleVisibility = .hidden
            if #available(macOS 26, *) {
                let toolbar = NSToolbar(identifier: "window")
                toolbar.allowsUserCustomization = false
                toolbar.allowsDisplayModeCustomization = false
                toolbar.showsBaselineSeparator = false
                self.toolbar = toolbar
                toolbar.isVisible = !self.isFullScreen
                self.setTrafficLightsInset(nil)
            } else {
                self.toolbar = nil
                applyStandardInset()
            }
        }
    }

    private var controlDimmers = Set<ObjectIdentifier>()
    private var undimmed: (window: NSAppearance?, content: NSAppearance?)?

    public func dimControls(alpha: CGFloat, for owner: ObjectIdentifier) {
        guard #available(macOS 10.14, *) else { return }
        if alpha > 0, alpha < 1 { controlDimmers.insert(owner) } else { controlDimmers.remove(owner) }
        if controlDimmers.isEmpty, let base = undimmed {
            undimmed = nil
            appearance = base.window
            contentView?.appearance = base.content
        } else if !controlDimmers.isEmpty, undimmed == nil {
            undimmed = (appearance, contentView?.appearance)
            appearance = undimmed?.window
        }
    }

    open override var appearance: NSAppearance? {
        get { super.appearance }
        set {
            super.appearance = newValue
            guard undimmed != nil else { return }
            undimmed?.window = newValue
            let darkens = styleMask.contains(.fullSizeContentView) && !effectiveAppearance.loomIsDark
            contentView?.appearance = undimmed?.content ?? (darkens ? effectiveAppearance : nil)
            if darkens { super.appearance = .loom(dark: true) }
        }
    }

    public func clampToScreen() {
        guard let screenFrame = self.screen?.visibleFrame else { return }
        var frame = self.frame
        frame.origin.y = max(min(frame.minY, screenFrame.maxY - frame.height), screenFrame.minY)
        frame.origin.x = max(min(frame.minX, screenFrame.maxX - frame.width), screenFrame.minX)
        if frame != self.frame { self.setFrame(frame, display: true) }
    }

    public weak var modalPresentationParent: Window?
    weak var modalOverlayPresentation: ModalOverlayPresentation?
    open var modalInset: CGFloat = 0

    private let isKeyWindowValue: ValuePromise<Bool> = ValuePromise(false, ignoreRepeated: true)
    public var keyWindowUpdater: Signal<Bool, NoError> { isKeyWindowValue.get() }

    private let isFullScreenValue: ValuePromise<Bool> = ValuePromise(false, ignoreRepeated: true)
    public var fullScreen: Signal<Bool, NoError> { isFullScreenValue.get() }

    private let occlusionStateValue: ValuePromise<NSWindow.OcclusionState> = ValuePromise(NSWindow.OcclusionState.visible, ignoreRepeated: true)

    public var takeOcclusionState: Signal<NSWindow.OcclusionState, NoError> { occlusionStateValue.get() }

    public var visibility: Signal<Bool, NoError> { visibleObserver.get() }

    open override func setIsVisible(_ flag: Bool) {
        super.setIsVisible(flag)
        self.visibleObserver.set(flag)
    }

    public func set(handler: @escaping (PlatformInputEvent) -> KeyHandlerResult, with object: AnyObject, for key: KeyboardKey, priority: HandlerPriority = .low, modifierFlags: PlatformModifierFlags? = nil) {
        set(key, modifierFlags, with: object, priority: priority, handler)
    }

    public func set(mouseHandler: @escaping (PlatformInputEvent) -> KeyHandlerResult, with object: AnyObject, for type: PlatformEventKind, priority: HandlerPriority = .low) {
        set(type, with: object, priority: priority, mouseHandler)
    }

    public func sendEvent(_ event: PlatformInputEvent) { (event as? NSEvent).map { sendEvent($0) } }

    public func applyResponderIfNeeded(_ event: NSEvent? = nil) ->Void {
        if event != nil, hasEditableTextResponder { return }
        for target in router.responderTargets(for: event) {
            guard let responder = target() as? NSResponder, firstResponder != responder else { return }
            _ = resignFirstResponder()
            if responder.responds(to: NSSelectorFromString("window")), responder.value(forKey: "window") as? NSWindow != self { continue }
            _ = makeFirstResponder(responder)
            (responder as? NSTextField)?.setCursorToEnd()
            return
        }
    }

    public func applyResponder() { applyResponderIfNeeded() }

    open override func keyDown(with event: NSEvent) {

    }
    open override func keyUp(with event: NSEvent) {

    }
    open override func flagsChanged(with event: NSEvent) {

    }

    open override func performKeyEquivalent(with event: NSEvent) -> Bool {
        return self.isPushToTalkEquaivalent?(event) ?? super.performKeyEquivalent(with: event)
    }

    open override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        if let responder = responder, responder.responds(to: NSSelectorFromString("window")) {
            let window:NSWindow? = responder.value(forKey: "window") as? NSWindow
            if window != self {
                return false
            }
        }
        return super.makeFirstResponder(responder)
    }

    open override func becomeFirstResponder() -> Bool {
        return false
    }

    public func sendKeyEvent(_ key: KeyboardKey, modifierFlags: NSEvent.ModifierFlags) {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: mouseLocationOutsideOfEventStream, modifierFlags: modifierFlags, timestamp: Date().timeIntervalSince1970, windowNumber: windowNumber, context: graphicsContext, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: key.rawValue) else {return}

        sendEvent(event)
    }

    open override func makeKeyAndOrderFront(_ sender: Any?) {
        super.makeKeyAndOrderFront(sender)
        self.visibleObserver.set(self.isVisible)
    }
    open override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        self.visibleObserver.set(self.isVisible)
    }

    open override func close() {
        if let closeInterceptor = closeInterceptor, closeInterceptor() {
            return
        }
        if isReleasedWhenClosed {
            closeModalPresentations?(self)
        }
        super.close()
        self.visibleObserver.set(self.isVisible)
    }

    @objc public func pasteToFirstResponder(_ sender: Any) {
        if pastehandler?() == true { return }
        if !hasEditableTextResponder { applyResponderIfNeeded() }
        if let firstResponder = firstResponder, firstResponder.responds(to: NSSelectorFromString("paste:")) {
            firstResponder.performSelector(onMainThread: NSSelectorFromString("paste:"), with: sender, waitUntilDone: false)
        }
    }

    @objc public func copyFromFirstResponder(_ sender: Any) {
        if let copy = router.copy ?? copyhandler {
            copy()
        } else if let firstResponder = firstResponder, firstResponder.responds(to: NSSelectorFromString("copy:")) {
            firstResponder.performSelector(onMainThread: NSSelectorFromString("copy:"), with: sender, waitUntilDone: false)
        }
    }

    private enum MouseDownTarget {
        case content
        case windowFrame
        case windowDragRegion
    }

    public func claimWindowDragHit(for view: NSView, atLocal point: NSPoint, within region: @autoclosure () -> NSRect) -> Bool {
        guard hitTestsWindowDragRegions, view.window === self, !view.isHiddenOrHasHiddenAncestor,
              view.isMousePoint(point, in: region()) else { return false }
        claimedDragHit = view
        return true
    }

    private func mouseDownTarget(_ event: NSEvent) -> MouseDownTarget {
        guard let contentView, let frameView = contentView.superview else { return .content }
        hitTestsWindowDragRegions = isMovable && !isFullScreen && sheets.isEmpty && !event.modifierFlags.contains(.control)
        defer {
            hitTestsWindowDragRegions = false
            claimedDragHit = nil
        }
        let point = frameView.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
        guard let hitView = frameView.hitTest(point) else { return .content }
        if hitTestsWindowDragRegions, hitView === claimedDragHit { return .windowDragRegion }
        return hitView === contentView || hitView.isDescendant(of: contentView) ? .content : .windowFrame
    }

    private func performHeaderDoubleClick() {
        let action = UserDefaults.settings.string(forKey: "AppleActionOnDoubleClick")
        if action == "Minimize" { performMiniaturize(nil) } else if action != "None" { performZoom(nil) }
    }

    func startsSystemWindowDrag(_ event: NSEvent) -> Bool {
        event.type == .leftMouseDown && event.modifierFlags.contains([.control, .command]) && isMovable && !isFullScreen && Window.dragsOnControlCommandGesture()
    }

    private func routesToSystemWindowDrag(_ event: NSEvent) -> Bool {
        switch event.type {
        case .leftMouseDown:
            isSystemWindowDragGesture = startsSystemWindowDrag(event)
            return isSystemWindowDragGesture
        case .leftMouseDragged:
            return isSystemWindowDragGesture
        case .leftMouseUp:
            let routes = isSystemWindowDragGesture
            isSystemWindowDragGesture = false
            return routes
        default:
            return false
        }
    }

    func belongsToInputMethod(_ event: NSEvent) -> Bool {
        event.keyCode != KeyboardKey.Escape.rawValue && event.modifierFlags.isDisjoint(with: [.command, .control, .option]) && isComposingText
    }

    public var hasSearchFieldResponder: Bool { (firstResponder as? NSText)?.delegate is LoomSearchField }
    public var isEditingText: Bool { hasEditableTextResponder }
    public var hasTypedText: Bool { ((firstResponder as? NSTextInputClient)?.attributedSubstring(forProposedRange: NSRange(location: 0, length: 1), actualRange: nil)?.length ?? 0) > 0 }
    public var isComposingText: Bool { (firstResponder as? NSTextInputClient)?.hasMarkedText() == true }

    func routeKeyDown(_ event: NSEvent, isKeyWindow: () -> Bool) -> KeyHandlerResult {
        applyResponderIfNeeded(event)
        if belongsToInputMethod(event) { return .invokeNext }
        guard let key = KeyboardKey(rawValue: event.keyCode) else { return .invokeNext }
        let pressed = KeyboardShortcut(key, PlatformModifierFlags(rawValue: event.modifierFlags.rawValue))
        let commands = shortcuts.commands(for: pressed)
        router.commands = { _ in commands }
        if let result = router.key(event, isKeyWindow: isKeyWindow) { return result }
        if pressed.menuKeyEquivalent == nil, isKeyWindow(), let action = commands.lazy.compactMap(shortcuts.menuAction).first,
           Platform.current.application.sendAction(named: action, from: self) {
            return .invoked
        }
        return .invokeNext
    }

    open override func sendEvent(_ event: NSEvent) {
        if routesToSystemWindowDrag(event) {
            super.sendEvent(event)
            return
        }

        let eventType = event.type
        if eventType == .leftMouseDown {
            let target = mouseDownTarget(event)
            isWindowFrameMouseGesture = target != .content
            if target == .windowDragRegion {
                return event.clickCount == 2 ? performHeaderDoubleClick() : performDrag(with: event)
            }
        }

        if sheets.isEmpty, let responder = firstResponder as? LoomView {
            switch event.type {
            case .keyDown, .keyUp, .leftMouseDown, .rightMouseDown, .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
                 .scrollWheel, .magnify, .rotate, .swipe:
                if LoomView.focusedEventRoute(responder)(event) { return }
            default: break
            }
        }

        if isWindowFrameMouseGesture && (eventType == .leftMouseDown || eventType == .leftMouseDragged || eventType == .leftMouseUp) {
            if eventType == .leftMouseUp {
                isWindowFrameMouseGesture = false
            }
            super.sendEvent(event)
            return
        }
        if sheets.isEmpty {
            if eventType == .keyDown {
                if routeKeyDown(event, isKeyWindow: {
                    event.window?.isKeyWindow ?? (self.isKeyWindow && (event.keyCode == KeyboardKey.LeftBracket.rawValue || event.keyCode == KeyboardKey.Escape.rawValue))
                }) == .invoked {
                    return
                }
                if isKeyWindow, let parent = keyRoutingParent, parent.routeKeyDown(event, isKeyWindow: { true }) == .invoked {
                    return
                }
            } else if router.pointer(event, blocksSwipe: { blocksSwipe?(self) == true }) {
                return
            }

            super.sendEvent(event)
        }
    }

    public func set(escape handler: @escaping (PlatformInputEvent) -> KeyHandlerResult, with object: AnyObject, priority: HandlerPriority = .low, modifierFlags: PlatformModifierFlags? = nil) {
        set(handler: handler, with: object, for: .Escape, priority:priority, modifierFlags:modifierFlags)
    }

    public var _canBecomeKey = true
    open override var canBecomeKey: Bool {
        return _canBecomeKey
    }
    public var _canBecomeMain = true
    open override var canBecomeMain: Bool {
        return _canBecomeMain
    }

    private func updateToolbarVisibility() {
        toolbar?.isVisible = !isFullScreen
    }

    @discardableResult public func initSaver() -> Bool {
        let saver = WindowSaver.find(name: name, frame: .null, isFullScreen: isFullScreen)
        (self.saver, initFromSaver) = (saver, !saver.rect.isNull)
        guard initFromSaver else { saver.rect = frame; return false }
        setFrame(saver.rect, display: true)
        if saver.isFullScreen { toggleFullScreen(self) }
        return true
    }

    private func invokeFullScreen(_ sender: Any?) {
        CATransaction.begin()
        super.toggleFullScreen(sender)
        CATransaction.commit()
        saver?.isFullScreen = isFullScreen
    }

    open override func toggleFullScreen(_ sender: Any?) {
        let newValue = !isFullScreen
        self.onToggleFullScreen?(newValue)
        invokeFullScreen(nil)
    }

    public var _windowDidExitFullScreen:(()->Void)?

    @objc func windowWillEnterFullScreen() {
        toolbar?.isVisible = false
    }

    @objc func windowDidEnterFullScreen() {
        toolbar?.isVisible = false
        isFullScreenValue.set(true)
    }

    @objc func windowDidExitFullScreen() {
        toolbar?.isVisible = true
        isFullScreenValue.set(false)
        applyTrafficLightsInset()
        _windowDidExitFullScreen?()
        _windowDidExitFullScreen = nil
    }

    @objc func windowDidNeedSaveState() {
        guard let saver = saver, !saver.isFullScreen && !isFullScreen else {
            self.saver?.save()
            return
        }
        saver.rect = frame
        saver.save()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    public func windowImageShot() -> CGImage? {
        if windowNumber >= 0 {
            return CGWindowListCreateImage(CGRect.null, [.optionIncludingWindow], CGWindowID(windowNumber), [.boundsIgnoreFraming])
        } else {
            return nil
        }
    }

    @objc open func windowDidBecomeKey() {
        isKeyWindowValue.set(true)
    }

    @objc open func windowDidResignKey() {
        isKeyWindowValue.set(false)
    }

    @objc func windowDidChangeOcclusionState() {
        occlusionStateValue.set(self.occlusionState)
    }

    public override init(contentRect: NSRect, styleMask style: NSWindow.StyleMask, backing bufferingType: NSWindow.BackingStoreType, defer flag: Bool) {
        Self.installLoomBridge()
        super.init(contentRect: contentRect, styleMask: style, backing: bufferingType, defer: flag)
        WindowColorSpace.apply(to: self)

        self.acceptsMouseMovedEvents = true
        occlusionStateValue.set(self.occlusionState)
        isOpaque = true

        self.contentView?.allowedTouchTypes = [.direct]
        for (name, selector) in [
            (NSWindow.didMoveNotification, #selector(windowDidNeedSaveState)), (NSWindow.didResizeNotification, #selector(windowDidNeedSaveState)),
            (NSWindow.didBecomeKeyNotification, #selector(windowDidBecomeKey)), (NSWindow.didResignKeyNotification, #selector(windowDidResignKey)),
            (NSWindow.willEnterFullScreenNotification, #selector(windowWillEnterFullScreen)),
            (NSWindow.didEnterFullScreenNotification, #selector(windowDidEnterFullScreen)), (NSWindow.didExitFullScreenNotification, #selector(windowDidExitFullScreen)),
            (NSWindow.didChangeOcclusionStateNotification, #selector(windowDidChangeOcclusionState)),
        ] {
            NotificationCenter.default.addObserver(self, selector: selector, name: name, object: self)
        }
    }

    open override func layoutIfNeeded() {
        super.layoutIfNeeded()
        applyTrafficLightsInset()
        updateToolbarVisibility()
    }

    open override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        super.setFrame(frameRect, display: flag)
        applyTrafficLightsInset()
    }

    open override func setFrame(_ frameRect: NSRect, display displayFlag: Bool, animate animateFlag: Bool) {
        if isInTitlebarDoubleClickZoom, let lastHandled = Self.lastHandledControlClickTimestamp, CACurrentMediaTime() - lastHandled < 2.0 {
            return
        }
        super.setFrame(frameRect, display: displayFlag, animate: animateFlag)
    }

    private var isInTitlebarDoubleClickZoom: Bool {
        guard let event = Platform.current.input.currentEvent as? NSEvent, event.type == .leftMouseDown || event.type == .leftMouseUp, event.clickCount >= 2 else { return false }
        return Thread.callStackSymbols.contains { $0.contains("_zoomToScreen") || $0.contains("_handlePossibleDoubleClickForEvent") }
    }
}

