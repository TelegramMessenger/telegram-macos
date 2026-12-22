import Foundation
import LoomUI
import PlatformMac
import PlatformServices

public final class LoomWidgetHostView {
    public var returnToInput: (() -> Void)?
    public var released: (() -> Void)?
    public var captureHint: String? {
        didSet { game?.inputCaptureHint = captureHint }
    }
    public private(set) var game: LoomView?
    private var held: [UInt16: PlatformInputEvent] = [:]
    private var capturedGestures: Set<PlatformEventKind> = []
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
            for event in held.values { event.nativeEvent.map { game?.routeGameKey($0, down: false) } }
            held.removeAll()
        }
    }

    private var hostLoomView: LoomView? {
        var view = game?.superview
        while let current = view, !(current is LoomView) { view = current.superview }
        return view as? LoomView
    }

    @discardableResult
    public func route(_ event: PlatformInputEvent) -> Bool {
        guard let game, let window = game.window, window.firstResponder === game else { return false }
        switch event.kind {
        case .mouseDown, .rightMouseDown:
            if event.kind == .rightMouseDown { game.releasePointerLock() }
            let point = game.convert(event.locationInWindow, from: nil)
            if event.hostWindow !== window || !game.visibleRect.contains(point) { leave() }
            return false
        case .mouseMoved, .mouseDragged, .rightMouseDragged, .otherMouseDragged:
            return event.nativeEvent.map(game.routeCapturedPointer) ?? false
        case .scroll, .magnify, .rotate, .swipe:
            return routeGesture(event, to: game, in: window)
        case .keyDown, .keyUp:
            return routeKey(event, to: game, in: window)
        default:
            return false
        }
    }

    private func routeGesture(_ event: PlatformInputEvent, to game: LoomView, in window: PlatformWindow) -> Bool {
        guard let native = event.nativeEvent else { return false }
        if game.routeCapturedPointer(native) { return true }
        if let target = event.hostWindow, target !== window { return false }
        let wheel = event.scrollPhase == .none && event.momentumScrollPhase == .none
        if wheel || event.scrollPhase == .began || event.scrollPhase == .mayBegin {
            let point = game.convert(event.locationInWindow, from: nil)
            if game.visibleRect.contains(point), game.capturesGesture(native) {
                capturedGestures.insert(event.kind)
            } else {
                capturedGestures.remove(event.kind)
            }
        }
        guard capturedGestures.contains(event.kind) else { return false }
        game.deliverCapturedGesture(native)
        return true
    }

    private func routeKey(_ event: PlatformInputEvent, to game: LoomView, in window: PlatformWindow) -> Bool {
        guard event.hostWindow === window, window.isKeyWindow, let native = event.nativeEvent, let key = event.keyPress else { return false }
        let down = event.kind == .keyDown
        if !down, let pressed = held.removeValue(forKey: key)?.nativeEvent {
            game.routeGameKey(pressed, down: false)
            return true
        }
        let printable = event.charactersIgnoringModifiers?.first?.isLetter == true || event.charactersIgnoringModifiers?.first?.isNumber == true
        guard event.modifiers.intersection([.command, .control, .option]).isEmpty,
              printable || [49, 53, 123, 124, 125, 126].contains(key) else { return false }
        if down {
            held[key] = event
            game.routeGameKey(native, down: true)
            if key == 53 {
                leave()
                returnToInput?()
            }
        }
        return true
    }
}
