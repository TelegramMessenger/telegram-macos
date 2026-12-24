import Foundation
import LoomUI
import PlatformServices
@testable import LoomPlugins

final class PluginMemoryWindow: PlatformAuxiliaryWindow, LoomHostWindow {
    let kind: PlatformAuxiliaryWindowKind?
    let title: String
    private(set) var frame: CGRect
    private(set) var isVisible = false
    private(set) var isKeyWindow = false
    private(set) var closed = false
    private(set) var dragged: [PlatformInputEvent] = []
    private(set) var edited: [String] = []
    var content: PlatformHost?
    var minimumContentSize = CGSize.zero
    var maximumContentSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    var isFloating = false
    var owner: PlatformWindow?
    var onClose: (() -> Void)?
    var onEscape: (() -> Void)?
    var onFrameChange: (() -> Void)?
    var onResizeEnd: (() -> Void)?
    var hasSheet = false
    var isExposed = true
    let windowNumber: Int
    private static var count = 0

    init(_ kind: PlatformAuxiliaryWindowKind? = nil, frame: CGRect, title: String = "") {
        Self.count += 1
        (self.kind, self.frame, self.title, windowNumber) = (kind, frame, title, Self.count)
    }

    var focusTarget: LoomFocusTarget? { nil }
    var canBecomeKey: Bool { true }
    var backingScaleFactor: CGFloat { 2 }
    var visibleScreenFrame: CGRect? { CGRect(x: 0, y: 0, width: 1600, height: 1000) }
    var contentHost: PlatformHost? { content }
    var pointerLocation: CGPoint { .zero }
    func hasFocus(in host: PlatformHost) -> Bool { false }
    func orderFrontRegardless() { isVisible = true }
    func setCaptureExclusion(_ rect: CGRect?) -> Bool { false }
    func convertToScreen(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: frame.minX, dy: frame.minY) }
    func convertFromScreen(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: -frame.minX, dy: -frame.minY) }
    func host(at point: CGPoint) -> PlatformHost? { nil }
    func replaceEditedText(of field: AnyObject, with text: String) { edited.append(text) }
    func makeKeyAndOrderFront(_ sender: Any?) { show(makingKey: true) }
    func convertPoint(toScreen point: CGPoint) -> CGPoint { CGPoint(x: point.x + frame.minX, y: point.y + frame.minY) }
    func convertPoint(fromScreen point: CGPoint) -> CGPoint { CGPoint(x: point.x - frame.minX, y: point.y - frame.minY) }
    func frameRect(forContentRect rect: CGRect) -> CGRect { CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height + 20) }
    func contentRect(forFrameRect rect: CGRect) -> CGRect { CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height - 20) }

    func setFrame(_ frame: CGRect) {
        self.frame = frame
        onFrameChange?()
    }

    func show(makingKey: Bool) {
        (isVisible, isKeyWindow) = (true, isKeyWindow || makingKey)
        (content as? LoomView)?.layoutSubtreeIfNeeded()
    }

    func hide() { (isVisible, isKeyWindow) = (false, false) }
    func close() { hide(); closed = true }
    func drag(with event: PlatformInputEvent) { dragged.append(event) }
}

final class PluginMemoryWindows {
    private(set) var all: [PluginMemoryWindow] = []
    var available = true

    func make(_ kind: PlatformAuxiliaryWindowKind, _ rect: CGRect, _ title: String) -> PlatformAuxiliaryWindow? {
        guard available else { return nil }
        let window = PluginMemoryWindow(kind, frame: rect, title: title)
        all.append(window)
        return window
    }
}

final class PluginTestEvent: PlatformInputEvent {
    let kind: PlatformEventKind
    let hostWindow: PlatformWindow?
    let keyPress: UInt16?
    let characters: String?
    let modifiers: PlatformModifierFlags
    let isARepeat: Bool
    let isFromHardware: Bool

    init(_ kind: PlatformEventKind, window: PlatformWindow? = nil, characters: String? = nil, keyPress: UInt16? = nil,
         modifiers: PlatformModifierFlags = [], isARepeat: Bool = false, isFromHardware: Bool = false) {
        (self.kind, hostWindow, self.characters, self.keyPress) = (kind, window, characters, keyPress)
        (self.modifiers, self.isARepeat, self.isFromHardware) = (modifiers, isARepeat, isFromHardware)
    }

    var charactersIgnoringModifiers: String? { characters }
    var timestamp: TimeInterval { 0 }
    var clickCount: Int { 1 }
    var stage: Int { 0 }
    var scrollingDeltaX: CGFloat { 0 }
    var scrollingDeltaY: CGFloat { 0 }
    var hasPreciseScrollingDeltas: Bool { false }
    var locationInWindow: CGPoint { .zero }
    var scrollPhase: PlatformScrollPhase { .none }
    var momentumScrollPhase: PlatformScrollPhase { .none }
    var deltaX: CGFloat { 0 }
    var deltaY: CGFloat { 0 }
    func removingModifiers(_ removed: PlatformModifierFlags) -> PlatformInputEvent? { nil }
}

final class PluginTestSurface: PlatformSurface {
    var frame = CGRect.zero
    var isShown = true
    var shownOpacity: Float = 1
    var fillAlpha: CGFloat = 0
    var hasContents = false
    var isMoving = false
    weak var parent: PluginTestSurface?
    private(set) var children: [PluginTestSurface] = []

    var parentSurface: PlatformSurface? { parent }
    var childSurfaces: [PlatformSurface] { children }

    @discardableResult
    func add(_ child: PluginTestSurface) -> PluginTestSurface {
        child.parent = self
        children.append(child)
        return child
    }
}

final class PluginTestCompositor: PlatformCompositor {
    var supportsExclusion = true
    private(set) var excluded: [[CGRect]] = []
    private(set) var paused: [Bool] = []

    func begin(animated: Bool?) {}
    func afterAnimations(_ action: @escaping () -> Void) { action() }
    func commit() {}
    func flush() {}
    func openImplicit() {}
    func beforeCommit(_ body: @escaping () -> Void) { body() }
    func exclude(_ rects: [CGRect], from host: PlatformHost) -> Bool {
        excluded.append(rects)
        return supportsExclusion || rects.isEmpty
    }
    func setPaused(_ value: Bool, for host: PlatformHost) { paused.append(value) }
}
