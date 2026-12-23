import PlatformServices
import Cocoa
import LoomCore
import LoomUI
import SwiftSignalKit
import Strings

public weak var mw: Window?
public var mainWindow: Window {
    guard let window = NSApp.keyWindow as? Window ?? NSApp.mainWindow as? Window ?? mw else { fatalError("window not found") }
    return window
}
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

private protocol WindowHandler {
    associatedtype Order: Comparable
    var priority: HandlerPriority { get }
    var order: Order { get }
}

private extension WindowHandler {
    static func runsBefore(_ lhs: Self, _ rhs: Self) -> Bool {
        lhs.priority == rhs.priority ? lhs.order > rhs.order : lhs.priority > rhs.priority
    }
}

private final class EventHandler: WindowHandler {
    let handler: (PlatformInputEvent) -> KeyHandlerResult
    weak var object: AnyObject?
    let priority:HandlerPriority
    let modifierFlags: PlatformModifierFlags?
    let order: TimeInterval
    init(_ handler: @escaping (PlatformInputEvent) -> KeyHandlerResult, _ object: AnyObject?, _ priority: HandlerPriority, _ flags: PlatformModifierFlags?) {
        self.handler = handler
        self.object = object
        self.priority = priority
        self.modifierFlags = flags
        self.order = Date().timeIntervalSince1970
    }
}

private final class ShortcutHandler: WindowHandler {
    let handler: (PlatformInputEvent?) -> KeyHandlerResult
    weak var object: AnyObject?
    let priority: HandlerPriority
    let order: Int
    init(_ handler: @escaping (PlatformInputEvent?) -> KeyHandlerResult, _ object: AnyObject, _ priority: HandlerPriority, _ order: Int) {
        self.handler = handler
        self.object = object
        self.priority = priority
        self.order = order
    }
}

private final class ResponderObserver: WindowHandler {
    let handler:()->NSResponder?
    let ignoreKeys:[KeyboardKey]
    weak var object: AnyObject?
    let priority:HandlerPriority
    let order: TimeInterval
    init(_ handler:@escaping()->NSResponder?, _ object:AnyObject?, _ priority:HandlerPriority, _ ignoreKeys: [KeyboardKey]) {
        self.handler = handler
        self.ignoreKeys = ignoreKeys
        self.object = object
        self.priority = priority
        self.order = Date().timeIntervalSince1970
    }
}

open class Window: NSWindow, PlatformNamedWindow {
    public static var routeFocusedEvent: (LoomView) -> (NSEvent) -> Bool = { $0.routeCapturedPointer }
    public var name: String = "TGUIKit.Window"
    private var keyHandlers:[KeyboardKey:[EventHandler]] = [:]
    private var shortcutHandlers: [String: [ShortcutHandler]] = [:]
    private var shortcutHandlerOrder = 0
    public var shortcuts: Shortcuts = .shared
    public var blocksNavigationSwipe: ((Window) -> Bool)?
    public private(set) var navigationSwipeBlocked = false
    private weak var swipeOwner: AnyObject?
    private var swipe: ((NSEvent?) -> Void)?
    public var closeModalPresentations: ((Window) -> Void)?

    public func abortSwiping() {
        let previous = swipe
        swipe = nil
        previous?(nil)
    }

    public var inLiveSwiping: Bool {
        swipe != nil && swipeOwner != nil
    }
    public weak var keyRoutingParent: Window?
    private var responders:[ResponderObserver] = []
    private var mouseHandlers: [PlatformEventKind: [EventHandler]] = [:]
    private var isWindowFrameMouseGesture = false
    private var isSystemWindowDragGesture = false
    fileprivate private(set) var hitTestsWindowDragRegions = false
    private weak var claimedDragHit: PlatformHost?
    static var dragsOnControlCommandGesture: () -> Bool = { UserDefaults.standard.bool(forKey: "NSWindowShouldDragOnGesture") }
    private var saver:WindowSaver?
    public  var initFromSaver:Bool = false
    public  var copyhandler:(()->Void)? = nil
    private var copyHandlers: [(owner: Weak<AnyObject>, action: () -> Void)] = []
    public  var pastehandler:(()->Bool)? = nil

    public var closeInterceptor:(()->Bool)? = nil
    public weak var rootViewController: LoomController?
    public var undoHistory: UndoManager?
    public override var undoManager: UndoManager? { undoHistory ?? super.undoManager }
    public var firstResponderFilter:(NSResponder?)->NSResponder? = { $0 }
    public var onToggleFullScreen:((Bool)->Void)? = nil

    public var isPushToTalkEquaivalent:((NSEvent)->Bool)?

    private let visibleObserver: ValuePromise<Bool> = ValuePromise(true, ignoreRepeated: true)

    public static var lastHandledControlClickTimestamp: CFTimeInterval?

    public var acceptFirstMouse: Bool = true

    public static func makeGroupCallWindow(rect: CGRect, minSize: CGSize, name: String) -> Window {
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

    public func set(responder:@escaping() -> LoomFocusTarget?, with object:AnyObject?, priority:HandlerPriority, ignoreKeys: [KeyboardKey] = []) {
        responders.append(ResponderObserver({ responder() as? NSResponder }, object, priority, ignoreKeys + [.Escape, .LeftArrow, .RightArrow, .Tab, .UpArrow, .DownArrow, .Space]))
    }

    public func removeObserver(for object:AnyObject) {
        responders = responders.filter { observer in
            guard let owner = observer.object else { return false }
            return owner !== object
        }
    }

    public func set(handler: @escaping (PlatformInputEvent) -> KeyHandlerResult, with object: AnyObject, for key: KeyboardKey, priority: HandlerPriority = .low, modifierFlags: PlatformModifierFlags? = nil) {
        keyHandlers[key, default: []].append(EventHandler(handler, object, priority, modifierFlags))

        if key == .Return {
            set(handler: handler, with: object, for: .KeypadEnter, priority: priority, modifierFlags: modifierFlags)
        }

    }

    public func set(shortcut command: String, with object: AnyObject, priority: HandlerPriority = .low, handler: @escaping (PlatformInputEvent?) -> KeyHandlerResult) {
        shortcutHandlerOrder += 1
        shortcutHandlers[command, default: []].append(ShortcutHandler(handler, object, priority, shortcutHandlerOrder))
    }

    public func remove(shortcut command: String, object: AnyObject) {
        shortcutHandlers[command]?.removeAll { $0.object == nil || $0.object === object }
    }

    public func perform(shortcut command: String, event: PlatformInputEvent? = nil) -> KeyHandlerResult {
        let handlers = (shortcutHandlers[command] ?? []).filter { $0.object != nil }.sorted(by: ShortcutHandler.runsBefore)
        for handler in handlers {
            let result = handler.handler(event)
            if result != .rejected { return result }
        }
        return .rejected
    }

    public func set(copyHandler: @escaping () -> Void, with owner: AnyObject) {
        copyHandlers.removeAll { $0.owner.value == nil || $0.owner.value === owner }
        copyHandlers.append((Weak(owner), copyHandler))
    }

    public func removeAllHandlers(for object:AnyObject) {
        copyHandlers.removeAll { $0.owner.value == nil || $0.owner.value === object }
        for command in Array(shortcutHandlers.keys) {
            remove(shortcut: command, object: object)
        }
        removeEventHandlers(for: object)
        self.responders = responders.filter {
            $0.object !== object && $0.object != nil
        }
    }

    public func remove(object: AnyObject, for key:KeyboardKey, modifierFlags: PlatformModifierFlags? = nil, forceCheckFlags: Bool = false) {
        if forceCheckFlags || modifierFlags == nil {
            keyHandlers[key]?.removeAll { ($0.object === object || $0.object == nil) && $0.modifierFlags == modifierFlags }
        }
        if key == .Return {
            self.remove(object: object, for: .KeypadEnter, modifierFlags: modifierFlags, forceCheckFlags: forceCheckFlags)
        }
    }

    private func cleanUndefinedHandlers() {
        for (command, handlers) in shortcutHandlers where handlers.contains(where: { $0.object == nil }) {
            shortcutHandlers[command] = handlers.filter { $0.object != nil }
        }
        removeEventHandlers(for: nil)
    }

    private func removeEventHandlers(for object: AnyObject?) {
        if swipeOwner == nil || swipeOwner === object { swipe = nil }
        func shouldRemove(_ handler: EventHandler) -> Bool {
            guard let owner = handler.object else { return true }
            return owner === object
        }
        for (key, handlers) in keyHandlers where handlers.contains(where: shouldRemove) {
            keyHandlers[key] = handlers.filter { !shouldRemove($0) }
        }
        for (type, handlers) in mouseHandlers where handlers.contains(where: shouldRemove) {
            mouseHandlers[type] = handlers.filter { !shouldRemove($0) }
        }
    }

    public func trackSwipe(for owner: AnyObject, _ update: @escaping (NSEvent?) -> Void) {
        swipeOwner = owner
        swipe = update
    }

    public func set(mouseHandler: @escaping (PlatformInputEvent) -> KeyHandlerResult, with object: AnyObject, for type: PlatformEventKind, priority: HandlerPriority = .low) {
        if priority == .gesture { mouseHandlers[type]?.removeAll { $0.priority == priority && $0.object === object } }
        mouseHandlers[type, default: []].append(EventHandler(mouseHandler, object, priority, nil))
    }

    public func remove(object: AnyObject, for type: PlatformEventKind) {
        mouseHandlers[type]?.removeAll { $0.object === object || $0.object == nil }
    }

    public func sendEvent(_ event: PlatformInputEvent) { (event as? NSEvent).map { sendEvent($0) } }

    public func applyResponderIfNeeded(_ event: NSEvent? = nil) ->Void {
        if event != nil, hasEditableTextResponder { return }
        if let event = event, event.modifierFlags.contains(.option) || event.modifierFlags.contains(.command)
         || event.modifierFlags.contains(.control) {
            return
        }
        for observer in responders.sorted(by: ResponderObserver.runsBefore) {
            if let event = event, let code = KeyboardKey(rawValue: event.keyCode), observer.ignoreKeys.contains(code) {
                continue
            }
            if observer.object == nil {
                continue
            }
            if let responder = observer.handler() {
                if self.firstResponder != responder {
                    let _ = self.resignFirstResponder()
                    if responder.responds(to: NSSelectorFromString("window")) {
                        let window:NSWindow? = responder.value(forKey: "window") as? NSWindow
                        if window != self {
                            continue
                        }
                    }
                    _ = self.makeFirstResponder(responder)
                    if let responder = responder as? NSTextField {
                        responder.setCursorToEnd()
                    }
                }
            }
            break
        }
    }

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
        return super.makeFirstResponder(self.firstResponderFilter(responder))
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
        if let copy = copyHandlers.last(where: { $0.owner.value != nil })?.action ?? copyhandler {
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
        hitTestsWindowDragRegions = isMovable && !isFullScreen && sheets.isEmpty && event.clickCount == 1 && !event.modifierFlags.contains(.control)
        defer {
            hitTestsWindowDragRegions = false
            claimedDragHit = nil
        }
        let point = frameView.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
        guard let hitView = frameView.hitTest(point) else { return .content }
        if hitTestsWindowDragRegions, hitView === claimedDragHit { return .windowDragRegion }
        return hitView === contentView || hitView.isDescendant(of: contentView) ? .content : .windowFrame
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

    public var textFieldOwner: AnyObject? { (firstResponder as? NSText)?.delegate }
    public var isEditingText: Bool { (firstResponder as? NSTextView)?.isEditable == true }
    public var hasTypedText: Bool { (firstResponder as? NSTextView)?.string.isEmpty == false }
    public var isComposingText: Bool { (firstResponder as? NSTextInputClient)?.hasMarkedText() == true }

    func routeKeyDown(_ event: NSEvent, isKeyWindow: () -> Bool) -> KeyHandlerResult {
        applyResponderIfNeeded(event)
        cleanUndefinedHandlers()

        if belongsToInputMethod(event) { return .invokeNext }
        guard let key = KeyboardKey(rawValue: event.keyCode) else { return .invokeNext }
        let pressed = KeyboardShortcut(key, PlatformModifierFlags(rawValue: event.modifierFlags.rawValue))
        let commands = shortcuts.commands(for: pressed)
        let bound = commands.isEmpty ? [] : commands.flatMap { shortcutHandlers[$0] ?? [] }.filter { $0.object != nil }.sorted(by: ShortcutHandler.runsBefore)
        if let globalHandlers = keyHandlers[.All]?.sorted(by: EventHandler.runsBefore) {
            for handler in globalHandlers {
                let specific = keyHandlers[key]?.sorted(by: EventHandler.runsBefore).first
                if let specific = specific, handler.priority < specific.priority { continue }
                if let flags = specific?.modifierFlags, event.modifiers.contains(flags), handler.priority != .supreme { continue }
                if let top = bound.first, handler.priority != .supreme || handler.priority < top.priority { continue }
                let result = handler.handler(event)
                if result != .rejected { return result }
            }
        }
        var legacy = keyHandlers[key]?.sorted(by: EventHandler.runsBefore)[...] ?? []
        var shortcut = bound[...]
        while !legacy.isEmpty || !shortcut.isEmpty {
            if let next = shortcut.first, legacy.first.map({ next.priority.rawValue >= $0.priority.rawValue }) ?? true {
                shortcut.removeFirst()
                guard isKeyWindow() else { continue }
                let result = next.handler(event)
                if result != .rejected { return result }
            } else if let handler = legacy.popFirst() {
                if let flags = handler.modifierFlags, !event.modifiers.contains(flags) { continue }
                guard isKeyWindow() else { continue }
                let result = handler.handler(event)
                if result != .rejected { return result }
            }
        }
        if pressed.menuKeyEquivalent == nil, isKeyWindow(), let selector = commands.lazy.compactMap(shortcuts.menuSelector).first,
           Platform.current.application.sendAction(named: NSStringFromSelector(selector), from: self) {
            return .invoked
        }
        return .invokeNext
    }

    private func dispatchMouseHandlers(_ event: NSEvent) -> Bool {
        guard let handlers = mouseHandlers[event.kind] else { return false }
        for handler in handlers.sorted(by: EventHandler.runsBefore) {
            switch handler.handler(event) {
            case .invoked: return true
            case .rejected: continue
            case .invokeNext: return false
            }
        }
        return false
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
                performDrag(with: event)
                return
            }
        }

        if sheets.isEmpty, let responder = firstResponder as? LoomView {
            switch event.type {
            case .keyDown, .keyUp, .leftMouseDown, .rightMouseDown, .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
                 .scrollWheel, .magnify, .rotate, .swipe:
                if Window.routeFocusedEvent(responder)(event) { return }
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
            } else {
                let began = eventType == .scrollWheel && event.phase == .began
                if began, inLiveSwiping { abortSwiping() }
                navigationSwipeBlocked = began && blocksNavigationSwipe?(self) == true
                if dispatchMouseHandlers(event) { return }
                if inLiveSwiping && (eventType == .rightMouseDown || (eventType == .scrollWheel && !began)) {
                    swipe?(event)
                    if eventType == .rightMouseDown || event.phase == .ended || event.phase == .cancelled { swipe = nil }
                }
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

    public var isFullScreen: Bool {
        return styleMask.contains(.fullScreen)
    }

    private func updateToolbarVisibility() {
        toolbar?.isVisible = !isFullScreen
    }

    @discardableResult public func initSaver() -> Bool {
        self.initFromSaver = true
        self.saver = .find(for: self)
        if let saver = saver {
            self.setFrame(saver.rect, display: true)
            if saver.isFullScreen {
                toggleFullScreen(self)
            }
            return true
        }
        return false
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
        guard let event = Platform.current.input.currentEvent as? NSEvent, event.type == .leftMouseDown || event.type == .leftMouseUp, event.clickCount >= 2 else {
            return false
        }
        for symbol in Thread.callStackSymbols {
            if symbol.contains("_zoomToScreen") || symbol.contains("_handlePossibleDoubleClickForEvent") {
                return true
            }
        }
        return false
    }

}

private func menuView<T: PlatformHost>(_ host: PlatformHost) -> T? { host as? T }

public extension LoomMenuPresenter {
    func anchor(to host: PlatformHost) { morphOwner = menuView(host) }
    @discardableResult func handleKeyDown(_ event: PlatformInputEvent) -> Bool { (event as? NSEvent).map { handleKeyDown($0) } == true }
    func show(event: PlatformInputEvent, fromHost host: PlatformHost) { if let event = event as? NSEvent { menuView(host).map { show(event: event, from: $0) } } }
}
