import LoomUI
import LoomCore

public final class LoomWidgetHostView {
    public var returnToInput: (() -> Void)?
    public var released: (() -> Void)?
    public var focusMoved: ((Bool) -> Void)?
    public var captureHint: String? { didSet { game?.inputCaptureHint = captureHint } }
    public private(set) var game: (any LoomPageView)?
    private var held: [UInt16: LoomInputEvent] = [:]
    private var capturedGestures: [LoomEventKind: Bool] = [:]
    private struct Router { weak var host: LoomWidgetHostView? }
    private static var routers: [ObjectIdentifier: Router] = [:]

    public init() {}

    public static func router(for view: any LoomPageView) -> LoomWidgetHostView? {
        routers[ObjectIdentifier(view)]?.host
    }

    public func display(_ view: any LoomPageView) {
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
        view.onWindowWillChange = { [weak self] _ in self?.resignFocus() }
        setPlayable(false)
    }

    private func resignFocus() {
        if let game, let window = game.window, window.firstResponder === game { window.makeFirstResponder(nil) }
    }

    private func detachGame() {
        guard let game else { return }
        resignFocus()
        game.onKeyboardFocus = nil
        game.onWindowWillChange = nil
        game.setPlaybackActive(false)
        Self.routers[ObjectIdentifier(game)] = nil
        self.game = nil
    }

    public func setPlayable(_ playable: Bool) {
        guard let game else { return }
        let active = playable && game.window != nil && !game.isHiddenOrHasHiddenAncestor && !game.visibleRect.isEmpty
        if !active { resignFocus() }
        game.setPlaybackActive(active)
    }

    private func focusChanged(_ focused: Bool) {
        capturedGestures.removeAll()
        focusMoved?(focused)
        if focused {
            game?.showInputCaptureHint()
        } else {
            for event in held.values { game?.routeGameKey(event, down: false) }
            held.removeAll()
        }
    }

    @discardableResult
    public func route(_ event: LoomInputEvent) -> Bool {
        guard let game, let window = game.window, window.firstResponder === game else { return false }
        func inside() -> Bool { game.visibleRect.contains(game.convert(event.locationInWindow, from: nil)) }
        switch event.eventKind {
        case .primaryDown, .secondaryDown:
            if event.eventKind == .secondaryDown { game.releasePointerLock() }
            if event.eventWindow !== window || !inside() { resignFocus() }
            return false
        case .moved, .primaryDragged, .secondaryDragged, .otherDragged:
            return game.routeCapturedPointer(event)
        case .scroll, .magnify, .rotate, .swipe:
            if game.routeCapturedPointer(event) { return true }
            if let target = event.eventWindow, target !== window { return false }
            let wheel = event.eventPhase.isEmpty && event.eventMomentum.isEmpty
            if wheel || event.eventPhase == .began || event.eventPhase == .mayBegin {
                capturedGestures[event.eventKind] = inside() && game.capturesGesture(event)
            }
            guard capturedGestures[event.eventKind] == true else { return false }
            game.deliverCapturedGesture(event)
        case .keyDown, .keyUp:
            guard event.eventWindow === window, window.isKeyWindow else { return false }
            let key = event.keyCode
            if event.eventKind == .keyUp, let pressed = held.removeValue(forKey: key) {
                game.routeGameKey(pressed, down: false)
                return true
            }
            let first = event.charactersIgnoringModifiers?.first
            guard event.eventModifiers.intersection([.command, .control, .option]).isEmpty,
                  first?.isLetter == true || first?.isNumber == true || [49, 53, 123, 124, 125, 126].contains(key) else { return false }
            guard event.eventKind == .keyDown else { return true }
            held[key] = event
            game.routeGameKey(event, down: true)
            if key == 53 {
                resignFocus()
                returnToInput?()
            }
        default: return false
        }
        return true
    }
}
