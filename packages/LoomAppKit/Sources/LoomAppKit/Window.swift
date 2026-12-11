import Cocoa
import SwiftSignalKit
import KeyboardKey
import IdentifiedEquatable

private final class WeakOwner<T: AnyObject> {
    weak var value: T?

    init(value: T?) {
        self.value = value
    }
}

public protocol WindowFocusedEventResponder: AnyObject {
    func routeFocusedEvent(_ event: NSEvent) -> Bool
}

public class AppWindow : Window {

}

public enum HandlerPriority: Int, ValueComparable {
    case low = 0
    case medium = 1
    case high = 2
    case modal = 3
    case supreme = 4
}

extension HandlerPriority {
    public func isValueLess(than rhs: HandlerPriority) -> Bool {
        let lhs = self
        return lhs.rawValue < rhs.rawValue
    }
}

private final class KeyHandler : ValueComparable, ValueEquatable {
    #if DEBUG
    fileprivate(set) var handler: (NSEvent) -> KeyHandlerResult
    #else
    let handler:(NSEvent)->KeyHandlerResult
    #endif
    let object:WeakOwner<NSObject>
    let priority:HandlerPriority
    let modifierFlags:NSEvent.ModifierFlags?
    let date: TimeInterval
    init(_ handler:@escaping(NSEvent)->KeyHandlerResult, _ object:NSObject?, _ priority:HandlerPriority, _ flags:NSEvent.ModifierFlags?) {
        self.handler = handler
        self.object = WeakOwner(value: object)
        self.priority = priority
        self.modifierFlags = flags
        self.date = Date().timeIntervalSince1970
    }
}
extension KeyHandler {
    func isValueEqual(to rhs: KeyHandler) -> Bool {
        let lhs = self
        return lhs.priority == rhs.priority
    }
    func isValueLess(than rhs: KeyHandler) -> Bool {
        let lhs = self
        if lhs.priority == rhs.priority {
            return lhs.date < rhs.date
        }
        return lhs.priority < rhs.priority
    }
}

private final class ResponderObserver : ValueComparable, ValueEquatable {
    let handler:()->NSResponder?
    let ignoreKeys:[KeyboardKey]
    let object:WeakOwner<NSObject>
    let priority:HandlerPriority
    let date: TimeInterval
    init(_ handler:@escaping()->NSResponder?, _ object:NSObject?, _ priority:HandlerPriority, _ ignoreKeys: [KeyboardKey]) {
        self.handler = handler
        self.ignoreKeys = ignoreKeys
        self.object = WeakOwner(value: object)
        self.priority = priority
        self.date = Date().timeIntervalSince1970
    }
}
extension ResponderObserver {
    func isValueEqual(to rhs: ResponderObserver) -> Bool {
        let lhs = self
        return lhs.priority == rhs.priority
    }
    func isValueLess(than rhs: ResponderObserver) -> Bool {
        let lhs = self
        if lhs.priority == rhs.priority {
            return lhs.date < rhs.date
        }
        return lhs.priority < rhs.priority
    }
}

private final class MouseObserver : ValueComparable, ValueEquatable {
    let handler:(NSEvent)->KeyHandlerResult
    let object:WeakOwner<NSObject>
    let priority:HandlerPriority
    let type:NSEvent.EventType?
    let date: TimeInterval
    init(_ handler:@escaping(NSEvent)->KeyHandlerResult, _ object:NSObject?, _ priority:HandlerPriority, _ type:NSEvent.EventType) {
        self.handler = handler
        self.object = WeakOwner(value: object)
        self.priority = priority
        self.type = type
        self.date = Date().timeIntervalSince1970
    }
}
extension MouseObserver {
    func isValueEqual(to rhs: MouseObserver) -> Bool {
        let lhs = self
        return lhs.priority == rhs.priority
    }
    func isValueLess(than rhs: MouseObserver) -> Bool {
        let lhs = self
        if lhs.priority == rhs.priority {
            return lhs.date < rhs.date
        }
        return lhs.priority < rhs.priority
    }
}

public enum KeyHandlerResult {
    case invoked
    case rejected
    case invokeNext
}

open class Window: NSWindow {
    public var name: String = "TGUIKit.Window"
    private var keyHandlers:[KeyboardKey:[KeyHandler]] = [:]
    public var swipeRouting: (any WindowSwipeRouting)?
    public var closeModalPresentations: ((Window) -> Void)?

    public func abortSwiping() {
        swipeRouting?.abortSwiping()
    }

    public var inLiveSwiping: Bool {
        return swipeRouting?.inLiveSwiping ?? false
    }
    public var keyUpHandler:((NSEvent)->Void)?
    private var responders:[ResponderObserver] = []
    private var mouseHandlers:[UInt:[MouseObserver]] = [:]
    private var isWindowFrameMouseGesture = false
    private var isSystemWindowDragGesture = false
    static var dragsOnControlCommandGesture: () -> Bool = { UserDefaults.standard.bool(forKey: "NSWindowShouldDragOnGesture") }
    private var saver:WindowSaver?
    public  var initFromSaver:Bool = false
    public  var copyhandler:(()->Void)? = nil
    private var copyHandlers: [(owner: WeakOwner<NSObject>, action: () -> Void)] = []
    public  var pastehandler:(()->Bool)? = nil

    public var closeInterceptor:(()->Bool)? = nil
    public weak var rootViewController: (any LoomControllerHost)?
    public var firstResponderFilter:(NSResponder?)->NSResponder? = { $0 }
    public var onToggleFullScreen:((Bool)->Void)? = nil

    public var isPushToTalkEquaivalent:((NSEvent)->Bool)?

    private let visibleObserver: ValuePromise<Bool> = ValuePromise(true, ignoreRepeated: true)

    public static var lastHandledControlClickTimestamp: CFTimeInterval?

    public var acceptFirstMouse: Bool = true

    private var _trafficLightsInset: NSPoint?
    private var _trafficLightsDefaults: [NSWindow.ButtonType: NSPoint] = [:]
    public func setTrafficLightsInset(_ inset: NSPoint?) {
        _trafficLightsInset = inset
        applyTrafficLightsInset()
    }

    private func applyTrafficLightsInset() {
        guard let inset = _trafficLightsInset, !isFullScreen else { return }
        let kinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        for kind in kinds {
            guard let button = standardWindowButton(kind) else { continue }

            if _trafficLightsDefaults[kind] == nil {
                _trafficLightsDefaults[kind] = button.frame.origin
            }
            let base = _trafficLightsDefaults[kind] ?? button.frame.origin
            button.setFrameOrigin(NSPoint(x: base.x + inset.x, y: base.y - inset.y))
        }
    }

    public static var controlsInset: CGFloat {
        return 70
    }

    public enum ChromeMode {
        case compact
        case standard
    }

    public func applyChrome(_ mode: ChromeMode) {
        let previousFrame = self.frame
        defer {
            if !isFullScreen, self.frame != previousFrame {
                self.setFrame(previousFrame, display: false)
            }
        }
        switch mode {
        case .compact:
            self.toolbar = nil
            self.styleMask.remove(.fullSizeContentView)
            self.titlebarAppearsTransparent = false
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
                self.setTrafficLightsInset(self is AppWindow ? NSPoint(x: 15, y: 8) : NSPoint(x: 10, y: 6))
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
        var copy:[ResponderObserver] = []
        for observer in responders {
            copy.append(observer)
        }
        for i in stride(from: copy.count - 1, to: -1, by: -1) {
            if copy[i].object.value == object || copy[i].object.value == nil  {
                responders.remove(at: i)
            }
        }
    }

    public func set(handler:@escaping(NSEvent) -> KeyHandlerResult, with object:NSObject, for key:KeyboardKey, priority:HandlerPriority = .low, modifierFlags:NSEvent.ModifierFlags? = nil) -> Void {
        var handlers:[KeyHandler]? = keyHandlers[key]
        if handlers == nil {
            handlers = []
            keyHandlers[key] = handlers
        }

        keyHandlers[key]?.append(KeyHandler(handler, object, priority, modifierFlags))

        if key == .Return {
            set(handler: handler, with: object, for: .KeypadEnter, priority: priority, modifierFlags: modifierFlags)
        }

    }

    public func set(copyHandler: @escaping () -> Void, with owner: NSObject) {
        copyHandlers.removeAll { $0.owner.value == nil || $0.owner.value === owner }
        copyHandlers.append((WeakOwner(value: owner), copyHandler))
    }

    public func removeAllHandlers(for object:NSObject) {
        copyHandlers.removeAll { $0.owner.value == nil || $0.owner.value === object }
        var newKeyHandlers:[KeyboardKey:[KeyHandler]] = [:]
        for (key, handlers) in keyHandlers {
            newKeyHandlers[key] = handlers
        }

        for (key, handlers) in keyHandlers {
            var copy:[KeyHandler] = []
            for handle in handlers {
                copy.append(handle)
            }
            for i in stride(from: copy.count - 1, to: -1, by: -1) {
                if copy[i].object.value === object || copy[i].object.value == nil {
                    newKeyHandlers[key]?.remove(at: i)
                }
            }
        }
        self.keyHandlers = newKeyHandlers

        var newMouseHandlers:[UInt:[MouseObserver]] = [:]
        for (key, handlers) in mouseHandlers {
            newMouseHandlers[key] = handlers
        }

        for (key, handlers) in mouseHandlers {
            var copy:[MouseObserver] = []
            for handle in handlers {
                copy.append(handle)
            }
            for i in stride(from: copy.count - 1, to: -1, by: -1) {
                if copy[i].object.value === object || copy[i].object.value == nil {
                    newMouseHandlers[key]?.remove(at: i)
                }
            }
        }
        self.mouseHandlers = newMouseHandlers

        swipeRouting?.removeHandlers(for: object)
        self.responders = responders.filter {
            $0.object.value !== object && $0.object.value != nil
        }
    }

    public func remove(object:NSObject, for key:KeyboardKey, modifierFlags: NSEvent.ModifierFlags? = nil, forceCheckFlags: Bool = false) {
        let handlers = keyHandlers[key]
        if let handlers = handlers {
            var copy:[KeyHandler] = []
            for handle in handlers {
                copy.append(handle)
            }
            for i in stride(from: copy.count - 1, to: -1, by: -1) {
                if (copy[i].object.value == object || copy[i].object.value == nil) && ((forceCheckFlags || modifierFlags == nil) && modifierFlags == copy[i].modifierFlags) {
                    keyHandlers[key]?.remove(at: i)
                }
            }
        }
        if key == .Return {
            self.remove(object: object, for: .KeypadEnter, modifierFlags: modifierFlags, forceCheckFlags: forceCheckFlags)
        }
    }

    private func cleanUndefinedHandlers() {
        var newKeyHandlers:[KeyboardKey:[KeyHandler]] = [:]
        for (key, handlers) in keyHandlers {
            newKeyHandlers[key] = handlers
        }

        for (key, handlers) in keyHandlers {
            var copy:[KeyHandler] = []
            for handle in handlers {
                copy.append(handle)
            }
            for i in stride(from: copy.count - 1, to: -1, by: -1) {
                if copy[i].object.value == nil  {
                    newKeyHandlers[key]?.remove(at: i)
                }
            }
        }
        self.keyHandlers = newKeyHandlers

        var newMouseHandlers:[UInt:[MouseObserver]] = [:]
        for (key, handlers) in mouseHandlers {
            newMouseHandlers[key] = handlers
        }

        for (key, handlers) in mouseHandlers {
            var copy:[MouseObserver] = []
            for handle in handlers {
                copy.append(handle)
            }
            for i in stride(from: copy.count - 1, to: -1, by: -1) {
                if copy[i].object.value == nil  {
                    newMouseHandlers[key]?.remove(at: i)
                }
            }
        }
        self.mouseHandlers = newMouseHandlers

        swipeRouting?.removeReleasedHandlers()

    }

    public func set(mouseHandler:@escaping(NSEvent) -> KeyHandlerResult, with object:NSObject, for type:NSEvent.EventType, priority:HandlerPriority = .low) -> Void {
        var handlers:[MouseObserver]? = mouseHandlers[type.rawValue]
        if handlers == nil {
            handlers = []
            mouseHandlers[type.rawValue] = handlers
        }
        mouseHandlers[type.rawValue]?.append(MouseObserver(mouseHandler, object, priority, type))
    }

    public func remove(object:NSObject, for type:NSEvent.EventType) {
        let handlers = mouseHandlers[type.rawValue]
        if let handlers = handlers {
            var copy:[MouseObserver] = []
            for handle in handlers {
                copy.append(handle)
            }
            for i in stride(from: copy.count - 1, to: -1, by: -1) {
                if copy[i].object.value == object || copy[i].object.value == nil  {
                    mouseHandlers[type.rawValue]?.remove(at: i)
                }
            }
        }
    }

    public func applyResponderIfNeeded(_ event: NSEvent? = nil) ->Void {
        if event != nil, let editor = firstResponder as? NSTextView, editor.isEditable {
            return
        }
        let sorted = responders.sorted(by: >)

        if let event = event, event.modifierFlags.contains(.option) || event.modifierFlags.contains(.command)
         || event.modifierFlags.contains(.control) {
            return
        }
        for observer in sorted {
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
            super.close()
        } else {
            super.close()
        }
        self.visibleObserver.set(self.isVisible)
    }

    @objc public func pasteToFirstResponder(_ sender: Any) {
        if let pastehandler = pastehandler {
            if pastehandler() {
                return
            }
        }
        if (firstResponder as? NSTextView)?.isEditable != true {
            applyResponderIfNeeded()
        }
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

    private func isWindowFrameEvent(_ event: NSEvent) -> Bool {
        guard let contentView = contentView, let frameView = contentView.superview else {
            return false
        }
        let point = frameView.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
        guard let hitView = frameView.hitTest(point) else {
            return false
        }
        return hitView !== contentView && !hitView.isDescendant(of: contentView)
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
        if let globalHandlers = keyHandlers[.All]?.sorted(by: >) {
            for handler in globalHandlers {
                let specific = keyHandlers[key]?.sorted(by: >).first
                if let specific = specific, handler.priority < specific.priority { continue }
                if let flags = specific?.modifierFlags, event.modifierFlags.contains(flags), handler.priority != .supreme { continue }
                let result = handler.handler(event)
                if result != .rejected { return result }
            }
        }
        if let handlers = keyHandlers[key]?.sorted(by: >) {
            for handler in handlers {
                if let flags = handler.modifierFlags, !event.modifierFlags.contains(flags) { continue }
                guard isKeyWindow() else { continue }
                let result = handler.handler(event)
                if result != .rejected { return result }
            }
        }
        return .invokeNext
    }

    open override func sendEvent(_ event: NSEvent) {

        if routesToSystemWindowDrag(event) {
            super.sendEvent(event)
            return
        }

        if sheets.isEmpty, let responder = firstResponder as? WindowFocusedEventResponder {
            switch event.type {
            case .keyDown, .keyUp, .leftMouseDown, .rightMouseDown, .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
                 .scrollWheel, .magnify, .rotate, .swipe:
                if responder.routeFocusedEvent(event) { return }
            default: break
            }
        }

        if event.type == .keyUp {
            self.keyUpHandler?(event)
        }

        let eventType = event.type
        if eventType == .leftMouseDown {
            isWindowFrameMouseGesture = isWindowFrameEvent(event)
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
                    event.window?.isKeyWindow ?? (event.keyCode == KeyboardKey.LeftBracket.rawValue && self.isKeyWindow)
                }) == .invoked {
                    return
                }
            } else if eventType == .scrollWheel, let swipeRouting = swipeRouting, swipeRouting.hasHandlers  {
                let blocksNavigation = event.phase == .began && swipeRouting.blocksNavigationSwipe(in: self)

                if let handlers = mouseHandlers[eventType.rawValue] {
                    let sorted = handlers.sorted(by: >)
                    loop: for handle in sorted {
                        switch handle.handler(event) {
                        case .invoked:
                            return
                        case .rejected:
                            continue
                        case .invokeNext:
                            break loop
                        }
                    }
                }

                swipeRouting.handleScroll(event, blocksNavigation: blocksNavigation)
            } else if let handlers = mouseHandlers[eventType.rawValue] {
                let sorted = handlers.sorted(by: >)
                loop: for handle in sorted {
                    switch handle.handler(event) {
                    case .invoked:
                        return
                    case .rejected:
                        continue
                    case .invokeNext:
                        break loop
                    }
                }
            }
            if eventType == .rightMouseDown {
                swipeRouting?.handleRightMouseDown(event)
            }

            super.sendEvent(event)
        } else {

        }

    }

    open override func swipe(with event: NSEvent) {
        super.swipe(with: event)
    }

    public func set(escape handler:@escaping(NSEvent) -> KeyHandlerResult, with object:NSObject, priority:HandlerPriority = .low, modifierFlags:NSEvent.ModifierFlags? = nil) -> Void {
        set(handler: handler, with: object, for: .Escape, priority:priority, modifierFlags:modifierFlags)
    }

    open override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
    }

    public var _canBecomeKey = true
    open override var canBecomeKey: Bool {
        return _canBecomeKey
    }
    public var _canBecomeMain = true
    open override var canBecomeMain: Bool {
        return _canBecomeMain
    }

    open override func deminiaturize(_ sender: Any?) {
        super.deminiaturize(sender)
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

    @objc func windowWillEnterFullScreen(_ notification: Notification) {
        toolbar?.isVisible = false
    }

    @objc func windowDidEnterFullScreen(_ notification: Notification) {
        toolbar?.isVisible = false
        isFullScreenValue.set(true)
    }

    @objc func windowDidExitFullScreen(_ notification: Notification) {
        toolbar?.isVisible = true
        isFullScreenValue.set(false)
        applyTrafficLightsInset()
        _windowDidExitFullScreen?()
        _windowDidExitFullScreen = nil
    }

    @objc func windowDidNeedSaveState(_ notification: Notification) {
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
        super.init(contentRect: contentRect, styleMask: style, backing: bufferingType, defer: flag)
        WindowColorSpace.apply(to: self)

        self.acceptsMouseMovedEvents = true
        occlusionStateValue.set(self.occlusionState)
        isOpaque = true

        self.contentView?.allowedTouchTypes = [.direct]
        NotificationCenter.default.addObserver(self, selector: #selector(windowDidNeedSaveState(_:)), name: NSWindow.didMoveNotification, object: self)
        NotificationCenter.default.addObserver(self, selector: #selector(windowDidNeedSaveState(_:)), name: NSWindow.didResizeNotification, object: self)

        NotificationCenter.default.addObserver(self, selector: #selector(windowDidBecomeKey), name: NSWindow.didBecomeKeyNotification, object: self)
        NotificationCenter.default.addObserver(self, selector: #selector(windowDidResignKey), name: NSWindow.didResignKeyNotification, object: self)

        NotificationCenter.default.addObserver(self, selector: #selector(windowWillEnterFullScreen(_:)), name: NSWindow.willEnterFullScreenNotification, object: self)
        NotificationCenter.default.addObserver(self, selector: #selector(windowDidEnterFullScreen(_:)), name: NSWindow.didEnterFullScreenNotification, object: self)
        NotificationCenter.default.addObserver(self, selector: #selector(windowDidExitFullScreen(_:)), name: NSWindow.didExitFullScreenNotification, object: self)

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
            let mouseLocation = self.mouseLocationOutsideOfEventStream
            if let hit = self.contentView?.hitTest(mouseLocation),
               findInteractiveControlAncestor(of: hit) != nil {
                return
            }
        }
        super.setFrame(frameRect, display: displayFlag, animate: animateFlag)
    }

    private var isInTitlebarDoubleClickZoom: Bool {
        guard let application = NSApp, let event = application.currentEvent, event.type == .leftMouseDown || event.type == .leftMouseUp, event.clickCount >= 2 else {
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

private func findInteractiveControlAncestor(of view: NSView?) -> NSView? {
    var current = view
    while let value = current {
        if let control = value as? WindowTitlebarControl, control.preventsTitlebarDoubleClickZoom {
            return value
        }
        current = value.superview
    }
    return nil
}

public protocol WindowSwipeRouting: AnyObject {
    var hasHandlers: Bool { get }
    var inLiveSwiping: Bool { get }
    func blocksNavigationSwipe(in window: Window) -> Bool
    func handleScroll(_ event: NSEvent, blocksNavigation: Bool)
    func handleRightMouseDown(_ event: NSEvent)
    func abortSwiping()
    func removeHandlers(for object: NSObject)
    func removeReleasedHandlers()
}

public protocol WindowTitlebarControl: AnyObject {
    var preventsTitlebarDoubleClickZoom: Bool { get }
}

public extension NSWindow {
    var bounds: NSRect {
        return NSMakeRect(0, 0, frame.width, frame.height)
    }
}
