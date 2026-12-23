import LoomUI
import PlatformServices

public final class LoomWidgetHostView {
    public var returnToInput: (() -> Void)?
    public var released: (() -> Void)?
    public var captureHint: String? { didSet { game?.inputCaptureHint = captureHint } }
    public private(set) var game: (LoomView & PlatformWidgetSurface)?
    private var held: [UInt16: PlatformInputEvent] = [:]
    private var capturedGestures: [PlatformEventKind: Bool] = [:]
    private var inViewport = true, playable = false
    private struct Router { weak var host: LoomWidgetHostView? }
    private static var routers: [ObjectIdentifier: Router] = [:]

    public init() {}

    public static func router(for view: LoomView) -> LoomWidgetHostView? {
        routers[ObjectIdentifier(view)]?.host
    }

    public func display(_ view: LoomView & PlatformWidgetSurface) {
        guard view !== game else { return }
        if let previous = Self.router(for: view) {
            previous.detachGame()
            previous.released?()
        }
        detachGame()
        game = view
        Self.routers = Self.routers.filter { $0.value.host != nil }
        Self.routers[ObjectIdentifier(view)] = Router(host: self)
        view.inputCaptureHint = captureHint
        view.onKeyboardFocus = { [weak self] focused in self?.focusChanged(focused) }
        view.onWidgetWindowChange { [weak self] in self?.game?.resignWidgetFocus() }
        setPlayable(false)
    }

    private func detachGame() {
        guard let game else { return }
        game.resignWidgetFocus()
        game.onKeyboardFocus = nil
        game.onWidgetWindowChange(nil)
        game.setPlaybackActive(false)
        Self.routers[ObjectIdentifier(game)] = nil
        self.game = nil
    }

    public func setInViewport(_ visible: Bool) {
        inViewport = visible
        setPlayable(playable)
    }

    public func setPlayable(_ playable: Bool) {
        self.playable = playable
        guard let game else { return }
        let active = inViewport && playable && game.hostWindow != nil && !game.isConcealed && !game.exposedBounds.isEmpty
        if !active { game.resignWidgetFocus() }
        game.setPlaybackActive(active)
    }

    private func focusChanged(_ focused: Bool) {
        capturedGestures.removeAll()
        var parent = game?.parentHost
        while let current = parent, !(current is LoomView) { parent = current.parentHost }
        _ = (parent as? LoomView)?.handle("widgetFocus", [.bool(focused)])
        if focused {
            game?.showInputCaptureHint()
        } else {
            for event in held.values { game?.routeWidgetKey(event, down: false) }
            held.removeAll()
        }
    }

    @discardableResult
    public func route(_ event: PlatformInputEvent) -> Bool {
        guard let game, game.acceptsWidgetInput(event), let window = game.hostWindow else { return false }
        func inside() -> Bool { game.exposedBounds.contains(game.point(event.locationInWindow, fromHost: nil)) }
        switch event.kind {
        case .mouseDown, .rightMouseDown:
            if event.kind == .rightMouseDown { game.releasePointerLock() }
            if event.hostWindow !== window || !inside() { game.resignWidgetFocus() }
            return false
        case .mouseMoved, .mouseDragged, .rightMouseDragged, .otherMouseDragged:
            return game.routeWidgetPointer(event)
        case .scroll, .magnify, .rotate, .swipe:
            if game.routeWidgetPointer(event) { return true }
            if let target = event.hostWindow, target !== window { return false }
            let wheel = event.scrollPhase == .none && event.momentumScrollPhase == .none
            if wheel || event.scrollPhase == .began || event.scrollPhase == .mayBegin {
                capturedGestures[event.kind] = inside() && game.capturesWidgetGesture(event)
            }
            guard capturedGestures[event.kind] == true else { return false }
            game.deliverWidgetGesture(event)
        case .keyDown, .keyUp:
            guard event.hostWindow === window, window.isKeyWindow, let key = event.keyPress else { return false }
            if event.kind == .keyUp, let pressed = held.removeValue(forKey: key) {
                game.routeWidgetKey(pressed, down: false)
                return true
            }
            let first = event.charactersIgnoringModifiers?.first
            guard event.modifiers.intersection([.command, .control, .option]).isEmpty,
                  first?.isLetter == true || first?.isNumber == true || [49, 53, 123, 124, 125, 126].contains(key) else { return false }
            guard event.kind == .keyDown else { return true }
            held[key] = event
            game.routeWidgetKey(event, down: true)
            if key == 53 {
                game.resignWidgetFocus()
                returnToInput?()
            }
        default: return false
        }
        return true
    }
}
