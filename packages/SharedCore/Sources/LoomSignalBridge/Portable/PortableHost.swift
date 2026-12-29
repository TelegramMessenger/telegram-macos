import Foundation
import LoomCore
import LoomCoreAnimation
import LoomNavigation
import LoomUI
import PlatformServices
import Strings
import SwiftSignalKit
#if canImport(MacPixels)
import MacPixels
#endif

public typealias LoomSwipeTracker = LoomNavigation.LoomSwipeTracker

public extension LoomViewWindow {
    var isMainWindow: Bool { isKeyWindow }
    func convertToScreen(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: origin.x, dy: origin.y) }
    func convertFromScreen(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: -origin.x, dy: -origin.y) }
}

public extension LoomHostView {
    var slotName: String? {
        get { hostIdentifier }
        set { hostIdentifier = newValue }
    }

    func removeAllToolTips() {}
    func setAccessibilityElement(_ isElement: Bool) {}
    @_disfavoredOverload func setAccessibilitySelected(_ isSelected: Bool) {}
}

extension LoomHostView: @retroactive PlatformHost {
    public var exposedBounds: CGRect {
        guard let window else { return .zero }
        let whole = sequence(first: self) { $0.superview }.reduce(convert(bounds, to: nil)) { $0.intersection($1.convert($1.bounds, to: nil)) }
        return whole.isNull || whole.intersection(window.root.bounds).isNull ? .zero : convert(whole, from: nil)
    }

    public var isConcealed: Bool { isHiddenOrHasHiddenAncestor }
    public var hostWindow: PlatformWindow? { window as? PlatformWindow }
    public var parentHost: PlatformHost? { superview }
    public var subhosts: [PlatformHost] { subviews }

    public func isWithin(_ ancestor: PlatformHost) -> Bool { (ancestor as? LoomHostView).map(isDescendant) == true }
    public func point(_ point: CGPoint, toHost target: PlatformHost?) -> CGPoint { convert(point, to: target as? LoomHostView) }
    public func point(_ point: CGPoint, fromHost source: PlatformHost?) -> CGPoint { convert(point, from: source as? LoomHostView) }
    public func rect(_ rect: CGRect, toHost target: PlatformHost?) -> CGRect { convert(rect, to: target as? LoomHostView) }
    public func rect(_ rect: CGRect, fromHost source: PlatformHost?) -> CGRect { convert(rect, from: source as? LoomHostView) }
    public func attachSlot(_ slot: PlatformHost, below sibling: PlatformHost?) {
        (slot as? LoomHostView).map { addSubview($0, positioned: sibling == nil ? .above : .below, relativeTo: sibling as? LoomHostView) }
    }

    public func deliver(_ event: PlatformInputEvent) {
        guard let event = event.loomEvent else { return }
        guard event.eventKind == .keyDown, let input = (self as? LoomView)?.documentTextInput else { return deliver(event) }
        input.type(event)
    }

    public func host(at point: CGPoint) -> PlatformHost? { hitTest(CGPoint(x: point.x + frame.minX, y: point.y + frame.minY)) }
    public func observeLayout(_ changed: @escaping () -> Void) -> PlatformObservation { watch(LoomHostView.frameDidChangeNotification, of: self, changed) }
    public func observeHostWindow(_ changed: @escaping (PlatformWindow?) -> Void) -> PlatformObservation {
        watch(LoomHostView.didMoveToWindowNotification, of: self) { [weak self] in changed(self?.hostWindow) }
    }
}

private extension LoomDocumentTextInput {
    func type(_ event: LoomInputEvent) {
        let unmarked = NSRange(location: NSNotFound, length: 0)
        guard markedRange.location != NSNotFound else { return _ = handleKey(event) }
        switch LoomView.keyName(event) {
        case "return": unmark()
        case "delete", "escape": mark("", selecting: unmarked, replacing: unmarked)
        default: break
        }
    }
}

private func watch(_ name: Notification.Name, of object: AnyObject, _ changed: @escaping () -> Void) -> PlatformObservation {
    NotificationCenter.default.observe([name], object: object, changed)
}

final class HostInput: LoomInputEvent {
    private static let phases: [PlatformScrollPhase: LoomEventPhase] = [.began: .began, .active: .changed, .ended: .ended, .cancelled: .cancelled, .mayBegin: .mayBegin]
    private let source: PlatformInputEvent
    let eventWindow: LoomHostWindow?

    init(_ source: PlatformInputEvent) { (self.source, eventWindow) = (source, source.hostWindow as? LoomHostWindow) }

    var eventKind: LoomEventKind { source.kind.loomKind }
    var eventPhase: LoomEventPhase { Self.phases[source.scrollPhase] ?? [] }
    var eventMomentum: LoomEventPhase { Self.phases[source.momentumScrollPhase] ?? [] }
    var eventModifiers: LoomModifierFlags { LoomModifierFlags(rawValue: source.modifiers.rawValue) }
    var rawScrollDelta: (x: Double, y: Double, count: Int) { (Double(scrollingDeltaX), Double(scrollingDeltaY), 1) }
    var timestamp: TimeInterval { source.timestamp }
    var locationInWindow: CGPoint { source.locationInWindow }
    var eventNumber: Int { 0 }
    var clickCount: Int { source.clickCount }
    var deltaX: CGFloat { source.deltaX }
    var deltaY: CGFloat { source.deltaY }
    var scrollingDeltaX: CGFloat { source.scrollingDeltaX }
    var scrollingDeltaY: CGFloat { source.scrollingDeltaY }
    var hasPreciseScrollingDeltas: Bool { source.hasPreciseScrollingDeltas }
    var isDirectionInvertedFromDevice: Bool { false }
    var magnification: CGFloat { 0 }
    var rotation: Float { 0 }
    var keyCode: UInt16 { source.keyPress ?? 0 }
    var isARepeat: Bool { source.isARepeat }
    var characters: String? { source.characters }
    var charactersIgnoringModifiers: String? { source.charactersIgnoringModifiers }
}

final class PortableEvent: PlatformInputEvent, LoomInputEvent {
    private let source: LoomInputEvent
    let eventKind: LoomEventKind
    let eventModifiers: LoomModifierFlags
    let eventWindow: LoomHostWindow?
    let locationInWindow: CGPoint

    init(_ source: LoomInputEvent) {
        (self.source, eventKind, eventModifiers, eventWindow, locationInWindow) = (source, source.eventKind, source.eventModifiers, source.eventWindow, source.locationInWindow)
    }

    private init(_ event: PortableEvent, kind: LoomEventKind? = nil, modifiers: LoomModifierFlags? = nil, at point: CGPoint? = nil, in window: PlatformWindow? = nil) {
        source = event.source
        eventKind = kind ?? event.eventKind
        eventModifiers = modifiers ?? event.eventModifiers
        eventWindow = window as? LoomHostWindow ?? event.eventWindow
        locationInWindow = point ?? event.locationInWindow
    }

    var kind: PlatformEventKind { PlatformEventKind(eventKind) }
    var modifiers: PlatformModifierFlags { PlatformModifierFlags(rawValue: UInt(eventModifiers.rawValue)) }
    var hostWindow: PlatformWindow? { eventWindow as? PlatformWindow }
    var eventPhase: LoomEventPhase { source.eventPhase }
    var eventMomentum: LoomEventPhase { source.eventMomentum }
    var rawScrollDelta: (x: Double, y: Double, count: Int) { source.rawScrollDelta }
    var eventNumber: Int { source.eventNumber }
    var isDirectionInvertedFromDevice: Bool { source.isDirectionInvertedFromDevice }
    var magnification: CGFloat { source.magnification }
    var rotation: Float { source.rotation }
    var keyCode: UInt16 { source.keyCode }
    var timestamp: TimeInterval { source.timestamp }
    var clickCount: Int { source.clickCount }
    var stage: Int { 0 }
    var isARepeat: Bool { source.isARepeat }
    var characters: String? { source.characters }
    var charactersIgnoringModifiers: String? { source.charactersIgnoringModifiers }
    var scrollingDeltaX: CGFloat { source.scrollingDeltaX }
    var scrollingDeltaY: CGFloat { source.scrollingDeltaY }
    var hasPreciseScrollingDeltas: Bool { source.hasPreciseScrollingDeltas }
    var keyPress: UInt16? { eventKind == .keyDown || eventKind == .keyUp ? keyCode : nil }
    var displayLocation: CGPoint? { nil }
    var scrollPhase: PlatformScrollPhase { Self.phase(eventPhase) }
    var momentumScrollPhase: PlatformScrollPhase { Self.phase(eventMomentum) }
    var deltaX: CGFloat { source.deltaX }
    var deltaY: CGFloat { source.deltaY }
    var isFromHardware: Bool { true }

    func moved(to point: CGPoint, in window: PlatformWindow) -> PlatformInputEvent? { PortableEvent(self, at: point, in: window) }
    func replayed(as kind: PlatformEventKind, at point: CGPoint, in window: PlatformWindow) -> PlatformInputEvent? { PortableEvent(self, kind: kind.loomKind, at: point, in: window) }
    func removingModifiers(_ removed: PlatformModifierFlags) -> PlatformInputEvent? { PortableEvent(self, modifiers: eventModifiers.subtracting(LoomModifierFlags(rawValue: removed.rawValue))) }

    private static func phase(_ phase: LoomEventPhase) -> PlatformScrollPhase {
        if phase.contains(.began) { return .began }
        if phase.contains(.ended) { return .ended }
        if phase.contains(.cancelled) { return .cancelled }
        if phase.contains(.mayBegin) { return .mayBegin }
        return phase.isEmpty ? .none : .active
    }
}

open class PortableWindow: LoomPresentedWindow, DocumentWindow, DialogWindow, DesktopWindow, PlatformTrackedWindow, PlatformAppearanceWindow {
    public static var commands: (PlatformInputEvent) -> [String] = { _ in [] }
    public static var menuKeys: (PortableWindow) -> Void = { _ in }
    public weak var rootController: LoomController?
    public var copyhandler: (() -> Void)?
    public var pastehandler: (() -> Bool)?
    public var undoHistory: UndoManager?
    public var modalInset: CGFloat = 0
    public var drawsToFile = false
    private var closeModals: ((HandlerWindow) -> Void)?
    private let shown = ValuePromise<Bool>(true, ignoreRepeated: true)
    private let key = ValuePromise<Bool>(true, ignoreRepeated: true)
    private var observers: [PlatformObservation] = []
    private var attached: [PortableWindow] = []
    private var wasKeyBeforeResign = false
    private var auxiliaryKind: PlatformAuxiliaryWindowKind?
    public weak var owner: PlatformWindow?
    public var onClose: (() -> Void)?, onEscape: (() -> Void)?

    public override init(size: CGSize) {
        super.init(size: size)
        PortableHosts.installBridge()
        router.commands = { $0.platformEvent.map(Self.commands) ?? [] }
        for (key, action) in [(KeyboardKey.C, { $0.copies() }), (.V, { $0.pastehandler?() == true })] as [(KeyboardKey, (PortableWindow) -> Bool)] {
            set(key, .command, with: self) { [weak self] event in
                event.modifiers.isDisjoint(with: [.shift, .option, .control]) && self.map(action) == true ? .invoked : .rejected
            }
        }
        set(.Z, .command, with: self) { [weak self] event in
            event.modifiers.isDisjoint(with: [.option, .control]) && self?.replaysHistory(backwards: !event.modifiers.contains(.shift)) == true ? .invoked : .rejected
        }
        Self.menuKeys(self)
        observers = [(Self.didBecomeKeyNotification, PlatformApplicationEvent.windowDidBecomeKey), (Self.didResignKeyNotification, .windowDidResignKey)].map { name, event in
            watch(name, of: self) { [weak self] in
                self.map { $0.key.set($0.isKeyWindow) }
                self?.announce(event)
                self?.track(event == .windowDidBecomeKey ? .raised : .changed)
            }
        } + [watch(LoomHostView.frameDidChangeNotification, of: root) { [weak self] in self?.announce(.windowDidResize) }]
        let exposureEvents = [Self.didChangeOcclusionStateNotification, Self.didMiniaturizeNotification, Self.didDeminiaturizeNotification]
        let application = Platform.current.application
        observers += [
            NotificationCenter.default.observe(exposureEvents, object: self) { [weak self] in
                guard let self else { return }
                shown.set(isExposed)
                announce(.windowDidChangeOcclusion)
            },
            NotificationCenter.default.observe([application.notification(.didResignActive)]) { [weak self] in self?.programResigned() },
            NotificationCenter.default.observe([application.notification(.didBecomeActive)]) { [weak self] in self?.programBecameActive() },
        ]
    }

    private func programResigned() {
        wasKeyBeforeResign = isKeyWindow
        if isKeyWindow { isKeyWindow = false }
    }

    private func programBecameActive() {
        guard wasKeyBeforeResign else { return }
        wasKeyBeforeResign = false
        guard isVisible, canBecomeKey else { return }
        if let presenter = Self.presenter {
            if !presenter.hasKeyWindow { presenter.becameKey(self) }
        } else {
            isKeyWindow = true
        }
    }

    deinit { observers.forEach { $0.cancel() } }

    open override var selectedText: String? { (focusTarget as? PortableHosts.FocusAnchor)?.selected() }

    private func copies() -> Bool {
        guard let copy = router.copy ?? copyhandler ?? (focusTarget as? PortableHosts.FocusAnchor)?.copied else { return false }
        copy()
        return true
    }

    private func replaysHistory(backwards: Bool) -> Bool {
        guard let undoHistory, !isEditingText, backwards ? undoHistory.canUndo : undoHistory.canRedo else { return false }
        if backwards { undoHistory.undo() } else { undoHistory.redo() }
        return true
    }

    private func announce(_ event: PlatformApplicationEvent) { NotificationCenter.default.post(name: Platform.current.application.notification(event), object: self) }

    private func track(_ change: PlatformWindowChange) { Platform.current.application.track(self, change) }

    private var input: LoomViewInput? { focusTarget as? LoomViewInput }
    private var editor: LoomDocumentTextInput? { focusedTextInput?.documentTextInput }
    public var isComposingText: Bool { editor.map { $0.markedRange.location != NSNotFound } == true }
    public var hasTextResponder: Bool { hasEditableTextResponder && input?.element?.kind != .timePicker }
    public var hasEditableTextResponder: Bool { input != nil || (editor as? LoomTypesetEditor)?.isEditable == true }
    public var isEditingText: Bool { hasEditableTextResponder }
    public var hasTypedText: Bool { (input?.element?.style.text ?? editor?.string)?.isEmpty == false }
    public var hasSearchFieldResponder: Bool { input?.element?.kind == .searchField }
    public var exposure: Signal<Bool, NoError> { shown.get() }
    public var keyWindowUpdater: Signal<Bool, NoError> { key.get() }
    public var mainNavigation: LoomNavigationHost? { rootController as? LoomNavigationHost }
    public func matchLevel(of window: PlatformWindow) {}
    public func onCloseModals(_ close: @escaping (HandlerWindow) -> Void) { closeModals = close }
    public func dimControls(alpha: CGFloat, for owner: ObjectIdentifier) {}
    public func hideSheets() {}
    public func place(_ frame: CGRect, below window: LoomHostWindow?) { setFrame(frame, display: true) }
    public func claimsDrag(_ view: LoomView, at point: CGPoint, within rect: CGRect) -> Bool { false }
    open override func shownChanged(_ isShown: Bool) {
        if !isShown { isKeyWindow = false }
        track(isShown ? .raised : .changed)
        for child in attached { isShown ? child.orderFront(nil) : child.orderOut(nil) }
        if !isShown, auxiliaryKind == .media { onClose?() }
    }

    fileprivate func startHidden(at origin: CGPoint = .zero) {
        (self.origin, isVisible) = (origin, false)
        shownChanged(false)
    }

    public func attach(_ child: DesktopWindow) {
        guard let child = child as? PortableWindow, !attached.contains(where: { $0 === child }) else { return }
        attached.append(child)
        if isVisible { child.orderFront(nil) }
    }

    public func detach(_ child: DesktopWindow) { attached.removeAll { $0 === child } }

    public func makeOverlay(_ content: LoomHost?, size: CGSize) -> DesktopWindow {
        let window = PortableWindow(size: size)
        window.startHidden()
        window._canBecomeKey = false
        content.map(window.mount)
        return window
    }

    public func makeBrowser(_ frame: CGRect) -> BrowserWindow {
        let window = PortableBrowserWindow(size: frame.size)
        window.startHidden(at: frame.origin)
        window.minSize = frame.size
        return window
    }

    public static func view(of content: LoomHost) -> LoomHostView? { content.hostView ?? (content as? LoomController)?.view }
    public func mount(_ content: LoomHost) { Self.view(of: content).map(fill) }
    public func observeResize(_ changed: @escaping () -> Void) -> PlatformObservation { watch(LoomHostView.frameDidChangeNotification, of: root, changed) }
    public func deliver(_ event: LoomInputEvent) { _ = send(event) }
    public func setAccessibilityTitle(_ title: String?) { self.title = title ?? "" }

    open override func willClose() {
        announce(.windowWillClose)
        attached.forEach { $0.close() }
        closeModals?(self)
        track(.closing)
        if isVisible, let auxiliaryKind, auxiliaryKind != .media { onClose?() }
    }

    public func deminiaturize(_ sender: Any?) { makeKeyAndOrderFront(sender) }
    public func performClose(_ sender: Any?) { close() }
    public func setTyping(_ typing: Bool, over main: PlatformWindow) {}
    public func sendEvent(_ event: PlatformInputEvent) { event.loomEvent.map { _ = send($0) } }
    public override var visibleScreenFrame: CGRect? {
        if let visible = super.visibleScreenFrame { return visible }
        guard let screen = monitor, frame.width <= screen.frame.width + 1, frame.height <= screen.frame.height + 1 else { return nil }
        return screenFrame(screen.visibleFrame)
    }

    public func screenFrame(_ frame: CGRect) -> CGRect {
        guard let top = Platform.current.screens.primary?.frame.maxY else { return frame }
        return CGRect(x: frame.minX, y: top - frame.maxY, width: frame.width, height: frame.height)
    }

    public var contentHost: PlatformHost? { root }
    public func hasFocus(in host: PlatformHost) -> Bool {
        guard let host = host as? LoomHostView, let view = focusTarget as? LoomHostView ?? input?.view else { return false }
        return view.isDescendant(of: host)
    }

    public var pointerLocation: CGPoint { mouseLocationOutsideOfEventStream }
    public var isExposed: Bool { isVisible && !isMiniaturized && isOccluded != true }
    public var isPutAway: Bool { isVisible && isOccluded == true }
    public var hasSheet: Bool { false }
    public var titlebarButtonFrames: [CGRect] { [] }
    public func host(at point: CGPoint) -> PlatformHost? { root.hitTest(point) }
    public func deliverScroll(_ event: PlatformInputEvent, at screenPoint: CGPoint) {
        event.moved(to: convertPoint(fromScreen: screenPoint), in: self).map(sendEvent)
    }

    public func observeFocus(_ changed: @escaping () -> Void) -> PlatformObservation {
        let previous = onFocusChange
        var active = true
        onFocusChange = { target in
            previous?(target)
            if active { changed() }
        }
        return PlatformBlockObservation { active = false }
    }

    public override var isFullScreen: Bool { super.isFullScreen ?? isShownFullScreen }
    open func setTitle(_ title: String) { self.title = title }
    public func apply(appearance: PlatformAppearance, background: PlatformColor, titlebar: PlatformColor) { root.background = background.cgColor }
    public func layoutAfterAppearanceChange() { root.layoutSubtreeIfNeeded() }

    public func markDocumentEdited(_ edited: Bool) {}
    public func presentDocument(_ content: LoomScreenHost, installHandlers: () -> Void) {
        present(content)
        installHandlers()
        makeKeyAndOrderFront(nil)
    }

    public func present(_ content: LoomScreenHost) {
        rootController = content
        content.storedWindow = self
        content.loadViewIfNeeded(root.bounds)
        content.view.frame = root.bounds
        root.addSubview(content.view)
    }

    public func detachDocument(_ content: LoomScreenHost) { content.removeFromSuperview() }
    public func presentDialog(size: CGSize) {
        setFrame(CGRect(origin: origin, size: size), display: true)
        makeKeyAndOrderFront(nil)
    }

    public func show(_ view: LoomView) {
        view.frame = root.bounds
        root.addSubview(view)
    }
}

extension PortableWindow: PlatformAuxiliaryWindow {
    public var isManagedBySystem: Bool { auxiliaryKind != nil }

    convenience init?(_ kind: PlatformAuxiliaryWindowKind, contentRect: CGRect, title: String) {
        guard kind != .effect, LoomPresentedWindow.presenter != nil else { return nil }
        self.init(size: contentRect.size)
        auxiliaryKind = kind
        startHidden(at: contentRect.origin)
        self.title = title
        if kind == .media {
            (isBorderless, staysOnTop) = (true, true)
            root.backgroundColor = .black
        }
        closeInterceptor = { [weak self] in self?.asksOwner() == true }
        guard kind == .dialog else { return }
        set(.Escape, nil, with: self) { [weak self] _ in
            guard let escape = self?.onEscape else { return .rejected }
            escape()
            return .invoked
        }
    }

    private func asksOwner() -> Bool {
        guard isVisible, let onClose else { return false }
        auxiliaryKind == .media ? hide() : onClose()
        return true
    }

    public var content: PlatformHost? {
        get { root.subviews.first }
        set {
            root.subviews.forEach { $0.removeFromSuperview() }
            (newValue as? LoomHostView).map(fill)
        }
    }

    public var minimumContentSize: CGSize { get { limits.minimum } set { limits.minimum = newValue } }
    public var maximumContentSize: CGSize { get { limits.maximum } set { limits.maximum = newValue } }
    public var aspectRatio: CGSize { get { limits.aspectRatio } set { limits.aspectRatio = newValue } }
    public var isFloating: Bool { get { staysOnTop } set { staysOnTop = newValue } }

    public func frameRect(forContentRect rect: CGRect) -> CGRect { rect }
    public func contentRect(forFrameRect rect: CGRect) -> CGRect { rect }
    public func setFrame(_ frame: CGRect) { setFrame(frame, display: true) }
    public func glide(to frame: CGRect) { if !frame.isEmpty { setFrame(frame) } }

    public func show(makingKey: Bool) { makingKey ? makeKeyAndOrderFront(nil) : orderFront(nil) }
    public func hide() { orderOut(nil) }
    public func drag(with event: PlatformInputEvent) { drag() }
}

private final class PortableBrowserWindow: PortableWindow, BrowserWindow {
    private var observation: PlatformObservation?
    var staysHidden = true

    override func makeKeyAndOrderFront(_ sender: Any?) { if !staysHidden { super.makeKeyAndOrderFront(sender) } }

    func host(_ content: LoomHost, resized: @escaping (CGSize) -> Void) {
        guard let view = Self.view(of: content) else { return }
        if view.window !== self { fill(with: view) }
        observation?.cancel()
        observation = observeResize { [weak view] in view.map { resized($0.bounds.size) } }
        resized(view.bounds.size)
    }
}

private final class PortablePopup: PortableWindow, PopupWindow {
    private weak var opener: LoomPresentedWindow?
    private let retainedOwner: AnyObject?

    init(_ frame: CGRect, holding owner: AnyObject? = nil) {
        self.retainedOwner = owner
        super.init(size: frame.size)
        origin = frame.origin
        (_canBecomeKey, isVisible, isKeyWindow) = (false, false, false)
    }

    func show(below window: LoomHostWindow) {
        opener = window as? LoomPresentedWindow
        orderFront(nil)
    }

    func takeMain() {
        _canBecomeKey = true
        makeKeyAndOrderFront(nil)
    }

    func leave(restoring preferred: HandlerWindow?) {
        orderOut(nil)
        (preferred as? LoomPresentedWindow ?? opener)?.makeKeyAndOrderFront(nil)
    }
}

private final class PortableOverlay: PortableWindow, OverlayWindow {
    private(set) weak var host: HandlerWindow?
    let margin: CGFloat = 0

    init(over host: HandlerWindow) {
        self.host = host
        super.init(size: host.frame.size)
        (_canBecomeKey, isVisible, isKeyWindow) = (false, false, false)
        (root.autoresizingMask, root.isEventLess) = ([.width, .height], true)
        followHost()
    }

    override func show(_ view: LoomView) {
        super.show(view)
        (view.autoresizingMask, view.passesThroughNonInteractive) = ([.width, .height], true)
    }

    override var pointerLocation: CGPoint { host.map { point($0.pointerLocation, from: $0) } ?? super.pointerLocation }
    var isAttached: Bool { root.superview != nil }
    func attach() {
        followHost()
        (host as? LoomViewWindow)?.root.addSubview(root)
    }

    func detach() { root.removeFromSuperview() }
}

extension LoomPopoverSurface: PopoverPanel {
    public func appear(_ motion: PopoverMotion, from source: CGRect, of owner: LoomHost, completion: @escaping (Bool) -> Void) {
        let motions: [PopoverMotion: Motion] = [.classic: .classic, .reveal: .reveal, .bottomRight: .bottomRight]
        appear(motions[motion]!, from: source, of: owner, completion: completion)
    }
}

final class PortableHosts: HostProvider {

    func setAppearance(_ appearance: PlatformAppearance, of window: LoomHostWindow?) {}
    func setAppearance(_ appearance: PlatformAppearance, of host: LoomPlatformView) {}
    func useSystemGlass(in context: inout LoomUIContext, palette: @escaping () -> PlatformSurfacePalette) {}
    func removeSystemGlass(from context: inout LoomUIContext) {}
    func symbol(_ name: String, color: PlatformColor, size: CGFloat, weight: LoomFontWeight) -> LoomPixelImage? { LoomImage(symbol: name, size: size, weight: weight)?.precomposed(color.cgColor) }
    func lineFragments(of paragraph: LoomTextKitParagraph) -> [(frame: CGRect, text: String)] { paragraph.container.lineFragments }
    func widgetSurface(_ view: LoomView) -> LoomView & PlatformWidgetSurface { view }
    func tooltip(_ rects: [CGRect], in view: LoomView, text: @escaping () -> String) -> AnyObject { view.hostTooltips(rects, text) }
    func dragFile(_ path: String, from view: LoomView, owner: AnyObject, event: PlatformInputEvent, frame: CGRect, image: LoomPixelImage, ended: @escaping () -> Void) -> AnyObject? {
        guard view.dragFiles([path], picture: (image, frame)) else { return nil }
        let completion = DispatchWorkItem(block: ended)
        DispatchQueue.main.async(execute: completion)
        return completion
    }

    func overlay(_ layer: LoomHostLayer, on host: PlatformHost) -> Bool {
        guard let layer = layer as? SimpleLayer, let surface = (host as? LoomHostView)?.layer else { return false }
        layer.frame = host.bounds
        layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        surface.addSublayer(layer)
        return true
    }

    func sourceUnderCursor(fits: (CGSize) -> Bool) -> WindowSource? { nil }
    func pageStrip() -> PageStrip { PortablePageStrip() }
    func confirmCritical(_ title: String, _ text: String, keep: String, destroy: String) -> Bool { false }
    func followPresses(on slot: LoomLayerSlot, accepts: @escaping (CGPoint) -> Bool, begin: @escaping (CGPoint) -> Bool, move: @escaping (CGPoint, Bool) -> Bool,
                       cancel: @escaping () -> Void, zoom: @escaping (Bool, Bool, CGFloat) -> Bool) {}
    func shade(_ color: PlatformColor, in view: LoomPlatformView) -> SIMD3<Float>? {
        guard let first = color.components.first else { return nil }
        return color.components.count < 3 ? SIMD3(repeating: Float(first)) : SIMD3(color.components.prefix(3).map(Float.init))
    }

    func picture(_ image: LoomImage) -> PlatformImage {
        guard image.size.width > 0, let pixels = image.cgImage(scale: SimpleLayer.screenScale) else { return .empty }
        let picture = PlatformImage(pixels)
        return PlatformImage(width: picture.width, height: picture.height, scale: CGFloat(picture.width) / image.size.width, storage: picture.storage)
    }

    func spriteProgram(_ name: String) -> SpriteProgram? { name == "lockdown" ? LockdownPainter() : nil }
    func spriteSurface(_ program: SpriteProgram?, framebufferOnly: Bool, hasBackdrop: Bool, onResize: @escaping (CGSize) -> Void) -> SpriteSurface { PortableSurface(onResize: onResize) }
    func texturePainter(vertex: String, fragment: String, images: [String]) -> TexturePainter? { RainPainter(vertex: vertex, fragment: fragment, images: images) }

    func onAccessibility(_ view: LoomView, press: @escaping () -> Bool, showMenu: @escaping () -> Bool) { (view.accessibility.press, view.accessibility.showMenu) = (press, showMenu) }
    func setAccessibility(_ view: LoomView, role: PlatformAccessibilityRole?, actions: [PlatformAccessibilityAction]?) {
        view.accessibility.role = role?.rawValue
        view.accessibility.actions = actions?.map { ($0.name, $0.perform) } ?? []
    }

    func popover(_ content: LoomHost, in parent: LoomHost, frame: CGRect, corner: CGFloat, background: LoomColor) -> PopoverPanel {
        LoomPopoverSurface(content, in: parent, frame: frame, corner: corner, background: background)
    }

    fileprivate final class FocusAnchor: LoomFocusObserver {
        let copied: () -> Void, selected: () -> String?, resigned: () -> Void
        init(copied: @escaping () -> Void, selected: @escaping () -> String?, resigned: @escaping () -> Void) { (self.copied, self.selected, self.resigned) = (copied, selected, resigned) }
        func focusChanged(_ focused: Bool) { if !focused { resigned() } }
    }

    private var focusedEvents: LoomEventMonitor?
    init() { Self.installBridge() }

    func popupWindow(_ rect: CGRect) -> PopupWindow { PortablePopup(rect) }
    func popupPanel(_ rect: CGRect, holding owner: AnyObject?) -> PlatformWindow { PortablePopup(rect, holding: owner) }
    func overlayWindow(over host: HandlerWindow, margin: CGFloat) -> OverlayWindow? { PortableOverlay(over: host) }
    func documentWindow(name: String, title: String, size: CGSize, minimum: CGSize) -> DocumentWindow {
        let window = PortableWindow(size: size)
        (window.name, window.title, window.minSize) = (name, title, minimum)
        return window
    }

    func dialogWindow(_ content: LoomView, title: String, background: PlatformColor, isDark: Bool) -> DialogWindow {
        let window = PortableWindow(size: content.frame.size)
        (window.title, window.root.background) = (title, background.cgColor)
        window.show(content)
        return window
    }

    func galleryWindow(_ frame: CGRect, title: String, on screen: PlatformScreen?) -> StageWindow { stageWindow(frame, title: title, on: screen) }

    func playbackWindow(_ frame: CGRect, on screen: PlatformScreen, routingKeysTo parent: HandlerWindow?) -> StageWindow {
        let window = parent as? PortableWindow ?? stageWindow(frame, on: screen)
        if !window.isShownFullScreen { window.toggleFullScreen(nil) }
        return window
    }

    private func stageWindow(_ frame: CGRect, title: String = "", on screen: PlatformScreen?) -> PortableWindow {
        let window = PortableWindow(size: frame.size), corner = screen?.frame.origin ?? .zero
        (window.title, window.isBorderless) = (title, true)
        window.startHidden(at: CGPoint(x: corner.x + frame.minX, y: corner.y + frame.minY))
        if frame.size == screen?.frame.size { window.toggleFullScreen(nil) }
        return window
    }

    func pickerWindow(_ content: LoomScreenHost, name: String, size: CGSize) -> HandlerWindow {
        let window = PortableWindow(size: size)
        (window.name, window.minSize) = (name, size)
        window.present(content)
        content.storedWindow = nil
        return window
    }

    func modalOverlay(for window: HandlerWindow) -> ModalOverlay? { nil }
    func notice(_ content: LoomScreenHost, size: CGSize, key: String?, closable: Bool, fades: Bool, in window: PlatformWindow, disappeared: (() -> Void)?) -> (() -> Void)? {
        guard let window = window as? PortableWindow, let notice = LoomModalView.present(content.view, size: size, for: window, style: .init(dim: nil, closable: closable, shadow: false), appear: fades ? .alpha : .scaleCenter, key: key, options: [.contentBelowBackground, .redirectMouseAfterClosing]) else { return nil }
        notice.onDisappear = disappeared
        return { [weak notice] in notice?.close() }
    }

    func focusAnchor(copied: @escaping () -> Void, selected: @escaping () -> String?, resigned: @escaping () -> Void) -> LoomFocusTarget { FocusAnchor(copied: copied, selected: selected, resigned: resigned) }
    var controlsInset: CGFloat { 0 }
    var flipsScreenY: Bool { true }
    func controlClickHandled() {}
    func clip(_ host: LoomHost) { host.hostView?.masksToBounds = true }
    func layOut(_ host: LoomPlatformView) {
        if let view = host as? LoomView { view.layoutSubtreeIfNeeded() } else { host.subviews.forEach(layOut) }
    }

    func transitionEnd(of host: LoomPlatformView, from now: CFTimeInterval) -> CFTimeInterval { host.transitionEnd(from: now) }
    func beforeCommit(order: Int, idle: Bool, _ action: @escaping () -> Void) -> () -> Void {
        let item = DispatchWorkItem(block: action)
        DispatchQueue.main.async(execute: item)
        return item.cancel
    }

    func routeFocusedEvents(_ route: @escaping (LoomView) -> (PlatformInputEvent) -> Bool) {
        focusedEvents = LoomView.input.monitor([.keyDown, .keyUp, .primaryDown, .secondaryDown, .moved, .primaryDragged, .secondaryDragged, .otherDragged, .scroll, .swipe, .magnify, .rotate]) { event in
            guard let view = (event.eventWindow as? LoomViewWindow)?.focusTarget as? LoomView, let event = event.platformEvent else { return false }
            return route(view)(event)
        }
    }

    func passRightClick(_ event: PlatformInputEvent, after view: LoomView) {
        guard let event = event.loomEvent else { return }
        _ = sequence(first: view as LoomHostView) { $0.superview }.dropFirst().contains { host in
            (host as? LoomView).map { $0.onHostSecondaryPointer?(event, $0.convert(event.locationInWindow, from: nil)) == true } == true
        }
    }

    func type(_ event: PlatformInputEvent, in target: LoomFocusTarget?) {}
    func protectFromCapture(_ host: LoomHost, _ enabled: Bool) { host.hostView?.preventsCapture = enabled }
    func protectFromCapture(_ view: LoomView, element id: String, _ enabled: Bool) { view.protectFromCapture(element: id, enabled) }
    func stage(_ view: LoomView, springPivot: @escaping (String, LoomPlatformView) -> CGPoint?) { view.clipsContent(false) }
    func pressRegions(_ regions: [LoomHostedSubviewPressRegion], in view: LoomView) {}
    func dropAppearAnimations(_ view: LoomView) { view.dropAppearAnimations() }
    func dropStaleMoves(_ view: LoomView) {}
    func morphLayer(of host: PlatformHost) -> LoomHostLayer? { (host as? LoomHostView)?.layer }
    func morphImage(of host: PlatformHost) -> LoomPixelImage? { host is LoomInteractionView ? (host as? LoomInteractionView)?.elementSnapshot : (host as? LoomHostView)?.layer?.picture }
    func windowImage(of window: PlatformWindow) -> LoomPixelImage? { (window as? PortableWindow).flatMap { $0.drawsToFile ? nil : LoomModalMorph.controlImage($0.root, scale: 1) } }

    func floatingPicture(_ image: LoomPixelImage, frame: CGRect) -> FloatingPicture? { PortableFloatingPicture(image, frame: frame, in: Platform.current.application.keyWindow as? LoomViewWindow) }
    func trackHover(_ view: LoomView, moved: ((CGPoint?) -> Void)?, exited: @escaping () -> Void) -> AnyObject { (view as LoomHostView).trackHover(moved: moved, exited: exited) as AnyObject }
    func acceptDrops(_ handler: PlatformDropHandler, on view: LoomView) -> AnyObject? { PortableDropTarget(handler, on: view) }
    func dragToken(_ token: String, _ type: PlatformPasteboardType, from view: LoomView, owner: AnyObject, event: PlatformInputEvent, frame: CGRect, image: LoomPixelImage, size: CGSize,
                   moved: @escaping (CGPoint) -> Void, ended: @escaping (CGPoint, CGRect?) -> Void) -> AnyObject? {
        PortableDrag(token, type, from: view, owner: owner, at: event.locationInWindow, frame: frame, image: image, size: size, moved: moved, ended: ended)
    }

    private static let bridge: Void = {
        LoomView.windowBridge = .routed
        ControllerSignals.install()
        Platform.textEditors = PortableTextEditors()
        Platform.hostTextStyles = PortableTextStyles()
        Platform.mapSurface = MapSurface.init
        Platform.auxiliaryWindow = PortableWindow.init(_:contentRect:title:)
    }()

    static func installBridge() { _ = bridge }
}
