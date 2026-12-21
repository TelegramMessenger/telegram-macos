import AppKit
import LoomUI

public final class LoomWidgetHostView {
    public var returnToInput: (() -> Void)?
    public var released: (() -> Void)?
    public var captureHint: String? {
        didSet { game?.inputCaptureHint = captureHint }
    }
    public private(set) var game: LoomView?
    private var held: [UInt16: NSEvent] = [:]
    private var capturedGestures: Set<UInt> = []
    private var inViewport = true
    private var playable = false
    private static let routers = NSMapTable<LoomView, LoomWidgetHostView>.weakToWeakObjects()

    public init() {}

    public static func router(for view: LoomView) -> LoomWidgetHostView? {
        routers.object(forKey: view)
    }

    public func display(_ view: LoomView) {
        guard view !== game else { return }
        if let previous = Self.router(for: view), previous !== self {
            previous.detachGame()
            previous.released?()
        }
        detachGame()
        game = view
        Self.routers.setObject(self, forKey: view)
        view.inputCaptureHint = captureHint
        view.onKeyboardFocus = { [weak self] focused in self?.focusChanged(focused) }
        view.onWindowWillChange = { [weak self, weak view] newWindow in
            if newWindow !== view?.window { self?.leave() }
        }
        playable = false
        refresh()
    }

    private func detachGame() {
        leave()
        if let game {
            game.onKeyboardFocus = nil
            game.onWindowWillChange = nil
            game.setPlaybackActive(false)
            if Self.router(for: game) === self { Self.routers.removeObject(forKey: game) }
        }
        game = nil
    }

    public func setInViewport(_ visible: Bool) {
        inViewport = visible
        refresh()
    }

    public func setPlayable(_ playable: Bool) {
        self.playable = playable
        refresh()
    }

    private func refresh() {
        guard let game else { return }
        let active = inViewport && playable && game.window != nil && !game.isHiddenOrHasHiddenAncestor && !game.visibleRect.isEmpty
        if !active { leave() }
        game.setPlaybackActive(active)
    }

    private func leave() {
        guard let game, let window = game.window, window.firstResponder === game else { return }
        window.makeFirstResponder(nil)
    }

    private func focusChanged(_ focused: Bool) {
        capturedGestures.removeAll()
        _ = hostLoomView?.handle("widgetFocus", [.bool(focused)])
        if focused {
            game?.showInputCaptureHint()
        } else {
            for event in held.values { game?.routeGameKey(event, down: false) }
            held.removeAll()
        }
    }

    private var hostLoomView: LoomView? {
        var view = game?.superview
        while let current = view, !(current is LoomView) { view = current.superview }
        return view as? LoomView
    }

    @discardableResult
    public func route(_ event: NSEvent) -> Bool {
        guard let game, let window = game.window, window.firstResponder === game else { return false }
        switch event.type {
        case .leftMouseDown, .rightMouseDown:
            if event.type == .rightMouseDown { game.releasePointerLock() }
            let point = game.convert(event.locationInWindow, from: nil)
            if event.window !== window || !game.visibleRect.contains(point) { leave() }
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
            let point = game.convert(event.locationInWindow, from: nil)
            if game.visibleRect.contains(point), game.capturesGesture(event) {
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
