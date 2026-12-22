import PlatformServices
import Cocoa
import LoomCore
import LoomUI
import SwiftSignalKit
import Strings

private final class WeakOwner<T: AnyObject> {
    weak var value: T?

    init(value: T?) {
        self.value = value
    }
}

public protocol WindowFocusedEventResponder: AnyObject {
    func routeFocusedEvent(_ event: NSEvent) -> Bool
}

public weak var mw: Window?
public var mainWindow: Window {
    guard let window = NSApp.keyWindow as? Window ?? NSApp.mainWindow as? Window ?? mw else { fatalError("window not found") }
    return window
}
public class AppWindow: Window {}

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
    let handler: (NSEvent) -> KeyHandlerResult
    let object:WeakOwner<NSObject>
    let priority:HandlerPriority
    let modifierFlags:NSEvent.ModifierFlags?
    let order: TimeInterval
    init(_ handler:@escaping(NSEvent)->KeyHandlerResult, _ object:NSObject?, _ priority:HandlerPriority, _ flags:NSEvent.ModifierFlags?) {
        self.handler = handler
        self.object = WeakOwner(value: object)
        self.priority = priority
        self.modifierFlags = flags
        self.order = Date().timeIntervalSince1970
    }
}

private final class ShortcutHandler: WindowHandler {
    let handler: (NSEvent?) -> KeyHandlerResult
    let object: WeakOwner<NSObject>
    let priority: HandlerPriority
    let order: Int
    init(_ handler: @escaping (NSEvent?) -> KeyHandlerResult, _ object: NSObject, _ priority: HandlerPriority, _ order: Int) {
        self.handler = handler
        self.object = WeakOwner(value: object)
        self.priority = priority
        self.order = order
    }
}

private final class ResponderObserver: WindowHandler {
    let handler:()->NSResponder?
    let ignoreKeys:[KeyboardKey]
    let object:WeakOwner<NSObject>
    let priority:HandlerPriority
    let order: TimeInterval
    init(_ handler:@escaping()->NSResponder?, _ object:NSObject?, _ priority:HandlerPriority, _ ignoreKeys: [KeyboardKey]) {
        self.handler = handler
        self.ignoreKeys = ignoreKeys
        self.object = WeakOwner(value: object)
        self.priority = priority
        self.order = Date().timeIntervalSince1970
    }
}

open class Window: NSWindow, PlatformNamedWindow {
    public var name: String = "TGUIKit.Window"
    private var keyHandlers:[KeyboardKey:[EventHandler]] = [:]
    private var shortcutHandlers: [String: [ShortcutHandler]] = [:]
    private var shortcutHandlerOrder = 0
    public var shortcuts: Shortcuts = .shared
    public var blocksNavigationSwipe: ((Window) -> Bool)?
    public private(set) var navigationSwipeBlocked = false
    private weak var swipeOwner: NSObject?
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
    private var mouseHandlers:[UInt:[EventHandler]] = [:]
    private var isWindowFrameMouseGesture = false
    private var isSystemWindowDragGesture = false
    fileprivate private(set) var hitTestsWindowDragRegions = false
    private weak var claimedDragHit: NSView?
    static var dragsOnControlCommandGesture: () -> Bool = { UserDefaults.standard.bool(forKey: "NSWindowShouldDragOnGesture") }
    private var saver:WindowSaver?
    public  var initFromSaver:Bool = false
    public  var copyhandler:(()->Void)? = nil
    private var copyHandlers: [(owner: WeakOwner<NSObject>, action: () -> Void)] = []
    public  var pastehandler:(()->Bool)? = nil

    public var closeInterceptor:(()->Bool)? = nil
    public weak var rootViewController: LoomController?
    public var firstResponderFilter:(NSResponder?)->NSResponder? = { $0 }
    public var onToggleFullScreen:((Bool)->Void)? = nil

    public var isPushToTalkEquaivalent:((NSEvent)->Bool)?

    private let visibleObserver: ValuePromise<Bool> = ValuePromise(true, ignoreRepeated: true)

    public static var lastHandledControlClickTimestamp: CFTimeInterval?

    public var acceptFirstMouse: Bool = true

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
        guard controls.swap(next) != next, let app = NSApp else { return }
        for case let window as Window in app.windows where window.usesStandardInset {
            window.applyStandardInset()
        }
    }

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
            guard trafficLightsOnRight != oldValue, let app = NSApp else { return }
            for case let window as Window in app.windows {
                window.applyTrafficLightsInset()
            }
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

    public func clampToScreen() {
        guard let screenFrame = self.screen?.visibleFrame else { return }
        var frame = self.frame
        var moved = false
        if frame.maxY > screenFrame.maxY {
            frame.origin.y = screenFrame.maxY - frame.height
            moved = true
        }
        if frame.minY < screenFrame.minY {
            frame.origin.y = screenFrame.minY
            moved = true
        }
        if frame.maxX > screenFrame.maxX {
            frame.origin.x = screenFrame.maxX - frame.width
            moved = true
        }
        if frame.minX < screenFrame.minX {
            frame.origin.x = screenFrame.minX
            moved = true
        }
        if moved {
            self.setFrame(frame, display: true)
        }
    }

    public weak var modalPresentationParent: Window?
    weak var modalOverlayPresentation: ModalOverlayPresentation?
    open var modalInset: CGFloat = 0

    private let isKeyWindowValue: ValuePromise<Bool> = ValuePromise(false, ignoreRepeated: true)
    public var keyWindowUpdater: Signal<Bool, NoError> {
        return self.isKeyWindowValue.get()
    }

    private let isFullScreenValue: ValuePromise<Bool> = ValuePromise(false, ignoreRepeated: true)
    public var fullScreen: Signal<Bool, NoError> {
        return self.isFullScreenValue.get()
    }

    private let occlusionStateValue: ValuePromise<NSWindow.OcclusionState> = ValuePromise(NSWindow.OcclusionState.visible, ignoreRepeated: true)

    public var takeOcclusionState: Signal<NSWindow.OcclusionState, NoError> {
        return occlusionStateValue.get()
    }

    public var visibility: Signal<Bool, NoError> {
        return visibleObserver.get()
    }

    open override func setIsVisible(_ flag: Bool) {
        super.setIsVisible(flag)
        self.visibleObserver.set(flag)
    }

    public func set(responder:@escaping() -> NSResponder?, with object:NSObject?, priority:HandlerPriority, ignoreKeys: [KeyboardKey] = []) {
        responders.append(ResponderObserver(responder, object, priority, ignoreKeys + [.Escape, .LeftArrow, .RightArrow, .Tab, .UpArrow, .DownArrow, .Space]))
    }

    public func removeObserver(for object:NSObject) {
        responders = responders.filter { observer in
            guard let owner = observer.object.value else { return false }
            return owner != object
        }
    }

    public func set(handler:@escaping(NSEvent) -> KeyHandlerResult, with object:NSObject, for key:KeyboardKey, priority:HandlerPriority = .low, modifierFlags:NSEvent.ModifierFlags? = nil) -> Void {
        keyHandlers[key, default: []].append(EventHandler(handler, object, priority, modifierFlags))

        if key == .Return {
            set(handler: handler, with: object, for: .KeypadEnter, priority: priority, modifierFlags: modifierFlags)
        }

    }

    public func set(shortcut command: String, with object: NSObject, priority: HandlerPriority = .low, handler: @escaping (NSEvent?) -> KeyHandlerResult) {
        shortcutHandlerOrder += 1
        shortcutHandlers[command, default: []].append(ShortcutHandler(handler, object, priority, shortcutHandlerOrder))
    }

    public func remove(shortcut command: String, object: NSObject) {
        shortcutHandlers[command]?.removeAll { $0.object.value == nil || $0.object.value === object }
    }

    public func perform(shortcut command: String, event: NSEvent? = nil) -> KeyHandlerResult {
        let handlers = (shortcutHandlers[command] ?? []).filter { $0.object.value != nil }.sorted(by: ShortcutHandler.runsBefore)
        for handler in handlers {
            let result = handler.handler(event)
            if result != .rejected { return result }
        }
        return .rejected
    }

    public func set(copyHandler: @escaping () -> Void, with owner: NSObject) {
        copyHandlers.removeAll { $0.owner.value == nil || $0.owner.value === owner }
        copyHandlers.append((WeakOwner(value: owner), copyHandler))
    }

    public func removeAllHandlers(for object:NSObject) {
        copyHandlers.removeAll { $0.owner.value == nil || $0.owner.value === object }
        for command in Array(shortcutHandlers.keys) {
            remove(shortcut: command, object: object)
        }
        removeEventHandlers(for: object)
        self.responders = responders.filter {
            $0.object.value !== object && $0.object.value != nil
        }
    }

    public func remove(object:NSObject, for key:KeyboardKey, modifierFlags: NSEvent.ModifierFlags? = nil, forceCheckFlags: Bool = false) {
        if let handlers = keyHandlers[key] {
            for i in handlers.indices.reversed() {
                if (handlers[i].object.value == object || handlers[i].object.value == nil) && ((forceCheckFlags || modifierFlags == nil) && modifierFlags == handlers[i].modifierFlags) {
                    keyHandlers[key]?.remove(at: i)
                }
            }
        }
        if key == .Return {
            self.remove(object: object, for: .KeypadEnter, modifierFlags: modifierFlags, forceCheckFlags: forceCheckFlags)
        }
    }

    private func cleanUndefinedHandlers() {
        for (command, handlers) in shortcutHandlers where handlers.contains(where: { $0.object.value == nil }) {
            shortcutHandlers[command] = handlers.filter { $0.object.value != nil }
        }
        removeEventHandlers(for: nil)
    }

    private func removeEventHandlers(for object: NSObject?) {
        if swipeOwner == nil || swipeOwner === object { swipe = nil }
        func shouldRemove(_ handler: EventHandler) -> Bool {
            guard let owner = handler.object.value else { return true }
            return owner === object
        }
        for (key, handlers) in keyHandlers where handlers.contains(where: shouldRemove) {
            keyHandlers[key] = handlers.filter { !shouldRemove($0) }
        }
        for (type, handlers) in mouseHandlers where handlers.contains(where: shouldRemove) {
            mouseHandlers[type] = handlers.filter { !shouldRemove($0) }
        }
    }

    public func trackSwipe(for owner: NSObject, _ update: @escaping (NSEvent?) -> Void) {
        swipeOwner = owner
        swipe = update
    }

    public func set(mouseHandler:@escaping(NSEvent) -> KeyHandlerResult, with object:NSObject, for type:NSEvent.EventType, priority:HandlerPriority = .low) -> Void {
        if priority == .gesture { mouseHandlers[type.rawValue]?.removeAll { $0.priority == priority && $0.object.value === object } }
        mouseHandlers[type.rawValue, default: []].append(EventHandler(mouseHandler, object, priority, nil))
    }

    public func remove(object:NSObject, for type:NSEvent.EventType) {
        if let handlers = mouseHandlers[type.rawValue] {
            for i in handlers.indices.reversed() {
                if handlers[i].object.value == object || handlers[i].object.value == nil  {
                    mouseHandlers[type.rawValue]?.remove(at: i)
                }
            }
        }
    }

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
            if observer.object.value == nil {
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
        if let pastehandler = pastehandler {
            if pastehandler() {
                return
            }
        }
        if !hasEditableTextResponder { applyResponderIfNeeded() }
        if let firstResponder = firstResponder, firstResponder.responds(to: NSSelectorFromString("paste:")) {
            firstResponder.performSelector(onMainThread: NSSelectorFromString("paste:"), with: sender, waitUntilDone: false)
        }
    }

    @objc public func copyFromFirstResponder(_ sender: Any) {
        if let copy = copyHandlers.last(where: { $0.owner.value != nil })?.action ?? copyhandler {
            copy()
        } else {
            if let firstResponder = firstResponder, firstResponder.responds(to: NSSelectorFromString("copy:")) {
                firstResponder.performSelector(onMainThread: NSSelectorFromString("copy:"), with: sender, waitUntilDone: false)
            }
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
        guard let contentView = contentView, let frameView = contentView.superview else {
            return .content
        }
        hitTestsWindowDragRegions = isMovable && !isFullScreen && sheets.isEmpty && event.clickCount == 1 && !event.modifierFlags.contains(.control)
        defer {
            hitTestsWindowDragRegions = false
            claimedDragHit = nil
        }
        let point = frameView.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
        guard let hitView = frameView.hitTest(point) else {
            return .content
        }
        if hitTestsWindowDragRegions, hitView === claimedDragHit {
            return .windowDragRegion
        }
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
        guard event.keyCode != KeyboardKey.Escape.rawValue, event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return false }
        guard let client = firstResponder as? NSTextInputClient else { return false }
        return client.hasMarkedText()
    }

    func routeKeyDown(_ event: NSEvent, isKeyWindow: () -> Bool) -> KeyHandlerResult {
        applyResponderIfNeeded(event)
        cleanUndefinedHandlers()

        if belongsToInputMethod(event) { return .invokeNext }
        guard let key = KeyboardKey(rawValue: event.keyCode) else { return .invokeNext }
        let pressed = KeyboardShortcut(key, event.modifierFlags)
        let commands = shortcuts.commands(for: pressed)
        let bound = commands.isEmpty ? [] : commands.flatMap { shortcutHandlers[$0] ?? [] }.filter { $0.object.value != nil }.sorted(by: ShortcutHandler.runsBefore)
        if let globalHandlers = keyHandlers[.All]?.sorted(by: EventHandler.runsBefore) {
            for handler in globalHandlers {
                let specific = keyHandlers[key]?.sorted(by: EventHandler.runsBefore).first
                if let specific = specific, handler.priority < specific.priority { continue }
                if let flags = specific?.modifierFlags, event.modifierFlags.contains(flags), handler.priority != .supreme { continue }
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
                if let flags = handler.modifierFlags, !event.modifierFlags.contains(flags) { continue }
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
        guard let handlers = mouseHandlers[event.type.rawValue] else { return false }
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

        if sheets.isEmpty, let responder = firstResponder as? WindowFocusedEventResponder {
            switch event.type {
            case .keyDown, .keyUp, .leftMouseDown, .rightMouseDown, .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
                 .scrollWheel, .magnify, .rotate, .swipe:
                if responder.routeFocusedEvent(event) { return }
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

    public func set(escape handler:@escaping(NSEvent) -> KeyHandlerResult, with object:NSObject, priority:HandlerPriority = .low, modifierFlags:NSEvent.ModifierFlags? = nil) -> Void {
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
        NotificationCenter.default.addObserver(self, selector: #selector(windowDidNeedSaveState), name: NSWindow.didMoveNotification, object: self)
        NotificationCenter.default.addObserver(self, selector: #selector(windowDidNeedSaveState), name: NSWindow.didResizeNotification, object: self)

        NotificationCenter.default.addObserver(self, selector: #selector(windowDidBecomeKey), name: NSWindow.didBecomeKeyNotification, object: self)
        NotificationCenter.default.addObserver(self, selector: #selector(windowDidResignKey), name: NSWindow.didResignKeyNotification, object: self)

        NotificationCenter.default.addObserver(self, selector: #selector(windowWillEnterFullScreen), name: NSWindow.willEnterFullScreenNotification, object: self)
        NotificationCenter.default.addObserver(self, selector: #selector(windowDidEnterFullScreen), name: NSWindow.didEnterFullScreenNotification, object: self)
        NotificationCenter.default.addObserver(self, selector: #selector(windowDidExitFullScreen), name: NSWindow.didExitFullScreenNotification, object: self)

        NotificationCenter.default.addObserver(self, selector: #selector(windowDidChangeOcclusionState), name: NSWindow.didChangeOcclusionStateNotification, object: self)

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
        if isInTitlebarDoubleClickZoom {
            if let lastHandled = Self.lastHandledControlClickTimestamp,
               CACurrentMediaTime() - lastHandled < 2.0 {
                return
            }
            var hit = contentView?.hitTest(mouseLocationOutsideOfEventStream)
            while let view = hit {
                if let control = view as? WindowTitlebarControl, control.preventsTitlebarDoubleClickZoom {
                    return
                }
                hit = view.superview
            }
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

protocol WindowTitlebarControl: AnyObject {
    var preventsTitlebarDoubleClickZoom: Bool { get }
}
