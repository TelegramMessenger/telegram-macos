import AppKit
import LoomUI

public final class LoomWidgetHostView: NSView {
    public var returnToInput: (() -> Void)?
    public var captureHint: String? {
        didSet { game?.inputCaptureHint = captureHint }
    }
    public private(set) var game: LoomView?
    private let ring = CALayer()
    private var observers: [NSObjectProtocol] = []
    private var held: [UInt16: NSEvent] = [:]
    private var capturedGestures: Set<UInt> = []
    private var inViewport = true

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        ring.borderWidth = 1.5
        ring.cornerRadius = 9
        ring.opacity = 0
        ring.zPosition = 1
        ring.actions = ["position": NSNull(), "bounds": NSNull(), "opacity": NSNull()]
        layer?.addSublayer(ring)
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        for token in observers { NotificationCenter.default.removeObserver(token) }
    }

    public func display(_ view: LoomView) {
        guard view !== game else { return }
        (view.superview as? LoomWidgetHostView)?.detachGame()
        detachGame()
        game = view
        ring.borderColor = view.theme.color(nil, default: "accent")
        view.inputCaptureHint = captureHint
        view.onKeyboardFocus = { [weak self] focused in self?.focusChanged(focused) }
        addSubview(view)
        view.frame = bounds
        refresh()
    }

    private func detachGame() {
        leave()
        game?.onKeyboardFocus = nil
        game?.setPlaybackActive(false)
        game?.removeFromSuperview()
        game = nil
    }

    public func setInViewport(_ visible: Bool) {
        inViewport = visible
        refresh()
    }

    public override func layout() {
        super.layout()
        game?.frame = bounds
        ring.frame = bounds.insetBy(dx: 1, dy: 1)
        refresh()
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window { leave() }
        super.viewWillMove(toWindow: newWindow)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        for token in observers { NotificationCenter.default.removeObserver(token) }
        observers.removeAll()
        if let window {
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, NSWindow.didChangeOcclusionStateNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in self?.refresh() })
            }
        }
        refresh()
    }

    public override func viewDidHide() {
        super.viewDidHide()
        refresh()
    }

    public override func viewDidUnhide() {
        super.viewDidUnhide()
        refresh()
    }

    private func refresh() {
        let active = inViewport && window?.isKeyWindow == true && window?.occlusionState.contains(.visible) == true
            && !isHiddenOrHasHiddenAncestor && !visibleRect.isEmpty
        if !active { leave() }
        game?.setPlaybackActive(active)
    }

    private func leave() {
        guard let game, let window, window.firstResponder === game else { return }
        window.makeFirstResponder(nil)
    }

    private func focusChanged(_ focused: Bool) {
        capturedGestures.removeAll()
        if focused {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 0.12
            ring.add(fade, forKey: "focus")
            game?.showInputCaptureHint()
        } else {
            for event in held.values { game?.routeGameKey(event, down: false) }
            held.removeAll()
            ring.removeAnimation(forKey: "focus")
        }
        ring.opacity = focused ? 1 : 0
    }

    @discardableResult
    public func route(_ event: NSEvent) -> Bool {
        guard let game, let window, window.firstResponder === game else { return false }
        switch event.type {
        case .leftMouseDown, .rightMouseDown:
            if event.type == .rightMouseDown { game.releasePointerLock() }
            let point = convert(event.locationInWindow, from: nil)
            if event.window !== window || !visibleRect.contains(point) { leave() }
            return false
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            return game.routeCapturedPointer(event)
        case .scrollWheel, .magnify, .rotate, .swipe:
            return routeGesture(event, to: game, in: window)
        case .keyDown, .keyUp:
            return routeKey(event, to: game, in: window)
        default:
            return false
        }
    }

    private func routeGesture(_ event: NSEvent, to game: LoomView, in window: NSWindow) -> Bool {
        if game.routeCapturedPointer(event) { return true }
        if let target = event.window, target !== window { return false }
        let kind = event.type.rawValue
        let wheel = event.phase.isEmpty && event.momentumPhase.isEmpty
        if wheel || event.phase.contains(.began) || event.phase.contains(.mayBegin) {
            let point = convert(event.locationInWindow, from: nil)
            if visibleRect.contains(point), game.capturesGesture(event) {
                capturedGestures.insert(kind)
            } else {
                capturedGestures.remove(kind)
            }
        }
        guard capturedGestures.contains(kind) else { return false }
        game.deliverCapturedGesture(event)
        return true
    }

    private func routeKey(_ event: NSEvent, to game: LoomView, in window: NSWindow) -> Bool {
        guard event.window === window, window.isKeyWindow else { return false }
        let down = event.type == .keyDown
        if !down, let pressed = held.removeValue(forKey: event.keyCode) {
            game.routeGameKey(pressed, down: false)
            return true
        }
        let printable = event.charactersIgnoringModifiers?.first?.isLetter == true || event.charactersIgnoringModifiers?.first?.isNumber == true
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
              printable || [49, 53, 123, 124, 125, 126].contains(event.keyCode) else { return false }
        if down {
            held[event.keyCode] = event
            game.routeGameKey(event, down: true)
            if event.keyCode == 53 {
                leave()
                returnToInput?()
            }
        }
        return true
    }
}
