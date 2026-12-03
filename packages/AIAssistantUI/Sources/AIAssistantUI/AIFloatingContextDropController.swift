import Cocoa
import LoomUI

public final class AIFloatingContextDropController {
    public enum DropState: Equatable {
        case freeFloating
        case docked(windowNumber: Int, targetID: String, zone: AssistantContextZone, chipTitle: String)
    }

    public static let dragUpdateInterval: TimeInterval = 1.0 / 120.0

    public private(set) var state: DropState = .freeFloating
    public private(set) var hoveredTarget: AssistantDropTarget?
    public private(set) var highlightRectInScreen: NSRect?
    public private(set) var attachedTarget: AssistantDropTarget?
    public private(set) weak var dockedWindow: NSWindow?

    public var onHighlightChange: ((AssistantDropTarget?, NSRect?) -> Void)?
    public var onDetach: (() -> Void)?
    public var onDockedWindowMoved: ((NSWindow) -> Void)?

    private var windowObservers: [NSObjectProtocol] = []

    public var chipTitle: String? {
        attachedTarget?.chipTitle
    }

    public var chipSymbol: String? {
        attachedTarget?.symbol
    }

    public var isHighlighted: Bool {
        hoveredTarget != nil
    }

    public var isDocked: Bool {
        if case .docked = state { return dockedWindow != nil }
        return false
    }

    public init() {}

    deinit {
        removeWindowObservers()
    }

    public func beginDrag() {
        clearHover()
    }

    @discardableResult
    public func updateDrag(over window: NSWindow?, atWindowPoint point: NSPoint) -> AssistantDropTarget? {
        guard let window, window.isVisible || window.contentView != nil else {
            clearHover()
            return nil
        }
        guard let target = AssistantContextResolver.resolve(in: window, atWindowPoint: point) else {
            clearHover()
            return nil
        }
        let screenRect = target.highlightRectInScreen ?? window.frame
        let changed = hoveredTarget?.id != target.id || highlightRectInScreen != screenRect
        hoveredTarget = target
        highlightRectInScreen = screenRect
        if changed {
            onHighlightChange?(target, screenRect)
        }
        return target
    }

    @discardableResult
    public func endDrag() -> AssistantDropTarget? {
        guard let target = hoveredTarget else {
            undockKeepingContext()
            return nil
        }
        clearHover()
        dock(to: target)
        return target
    }

    public func attachDirectly(_ target: AssistantDropTarget) {
        clearHover()
        dock(to: target)
    }

    public func undockKeepingContext() {
        clearHover()
        removeWindowObservers()
        dockedWindow = nil
        state = .freeFloating
    }

    public func detach() {
        clearHover()
        removeWindowObservers()
        dockedWindow = nil
        let hadAttachment = attachedTarget != nil
        attachedTarget = nil
        state = .freeFloating
        if hadAttachment {
            onDetach?()
        }
    }

    public static func dockedBubbleCenter(for windowFrame: NSRect, in overlayBounds: NSRect, bubbleSize: NSSize, margin: CGFloat = 18) -> CGPoint {
        let halfW = bubbleSize.width / 2
        let halfH = bubbleSize.height / 2
        let desiredX = windowFrame.maxX - margin - halfW
        let desiredY = windowFrame.minY + margin + halfH + 22
        let minX = overlayBounds.minX + margin + halfW
        let maxX = max(minX, overlayBounds.maxX - margin - halfW)
        let minY = overlayBounds.minY + margin + halfH
        let maxY = max(minY, overlayBounds.maxY - margin - halfH)
        return CGPoint(
            x: min(max(desiredX, minX), maxX),
            y: min(max(desiredY, minY), maxY)
        )
    }

    private func clearHover() {
        guard hoveredTarget != nil || highlightRectInScreen != nil else { return }
        hoveredTarget = nil
        highlightRectInScreen = nil
        onHighlightChange?(nil, nil)
    }

    private func dock(to target: AssistantDropTarget) {
        removeWindowObservers()
        attachedTarget = target
        dockedWindow = target.window
        if let window = target.window {
            state = .docked(windowNumber: window.windowNumber, targetID: target.id, zone: target.zone, chipTitle: target.chipTitle)
            observe(window)
        } else {
            state = .freeFloating
        }
    }

    private func observe(_ window: NSWindow) {
        let center = NotificationCenter.default
        let move = center.addObserver(forName: NSWindow.didMoveNotification, object: window, queue: .main) { [weak self, weak window] _ in
            guard let self, let window else { return }
            self.onDockedWindowMoved?(window)
        }
        let resize = center.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self, weak window] _ in
            guard let self, let window else { return }
            self.onDockedWindowMoved?(window)
        }
        let close = center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
            self?.detach()
        }
        windowObservers = [move, resize, close]
    }

    private func removeWindowObservers() {
        for observer in windowObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        windowObservers.removeAll()
    }
}
