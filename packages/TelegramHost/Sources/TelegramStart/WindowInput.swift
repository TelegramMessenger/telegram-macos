import Foundation
import LoomCore
import LoomSignalBridge
import LoomUI
import PlatformServices
#if os(Windows)
import PlatformWindows
extension WindowInput: DesktopKeyLayoutHost {}
#endif

public final class WindowInput: DesktopInputHost {
    private static var monitor: LoomEventMonitor?
    private var isDispatching = false

    public static func start() -> PlatformInput {
        let host = WindowInput(), input = DesktopInput(host: host)
        monitor = LoomPlatformView.input.monitor([
            .primaryDown, .primaryDragged, .primaryUp, .secondaryDown, .secondaryDragged, .secondaryUp, .otherDown, .otherDragged, .otherUp,
            .moved, .scroll, .magnify, .rotate, .swipe, .keyDown, .keyUp, .modifiersChanged,
        ]) { event in
            let desktopEvent = Self.event(event)
            host.follow(event.eventKind, desktopEvent)
            guard !host.isDispatching else { return false }
            host.isDispatching = true
            defer { host.isDispatching = false }
            return desktopEvent.map { input.dispatchLocal($0, isHardware: true) == nil } == true
        }
        return input
    }

    func follow(_ kind: LoomEventKind, _ event: DesktopInputEvent? = nil) {
        if ![.moved, .secondaryDragged].contains(kind) { lastPress = [.primaryDown, .secondaryDown].contains(kind) ? event : nil }
        switch kind {
        case .primaryDown, .primaryDragged: trackedMouseButtons |= 1
        case .primaryUp: trackedMouseButtons &= ~1
        case .secondaryDown, .secondaryDragged: trackedMouseButtons |= 2
        case .secondaryUp: trackedMouseButtons &= ~2
        case .otherDown, .otherDragged: trackedMouseButtons |= 4
        case .otherUp: trackedMouseButtons &= ~4
        case .moved: trackedMouseButtons = 0
        default: break
        }
    }

    private static func event(_ event: LoomInputEvent) -> DesktopInputEvent? {
        guard let event = event.platformEvent else { return nil }
        let held = [DesktopKeyModifiers.shift, .control, .alt, .meta].filter { event.modifiers.isSuperset(of: $0.platformFlags) }
        return DesktopInputEvent(typeMask: event.kind.mask, kind: event.kind, timestamp: event.timestamp, hostWindow: event.hostWindow, clickCount: event.clickCount, isARepeat: event.isARepeat, characters: event.characters,
                                 charactersIgnoringModifiers: event.charactersIgnoringModifiers, scrollingDeltaX: event.scrollingDeltaX, scrollingDeltaY: event.scrollingDeltaY, hasPreciseScrollingDeltas: event.hasPreciseScrollingDeltas,
                                 keyPress: event.keyPress, modifiers: DesktopKeyModifiers(held), location: event.locationInWindow, scrollPhase: event.scrollPhase, momentumScrollPhase: event.momentumScrollPhase, deltaX: event.deltaX, deltaY: event.deltaY, isFromHardware: event.isFromHardware)
    }

    public let keyboardLanguages: [String] = [], keyboardLanguage: String? = nil, idleTime: TimeInterval = 0
    private var trackedMouseButtons = 0
    public var pressedMouseButtons: Int { trackedMouseButtons | LoomHostPointerButtons.pressed }
    public let keyboardSelectionDidChange = Notification.Name("WindowInputKeyboardSelectionDidChange")
    private var lastPress: DesktopInputEvent?
    public var currentEvent: DesktopInputEvent? { LoomPlatformView.input.currentEvent.map(Self.event) ?? lastPress }
    public var mouseLocation: CGPoint { LoomPlatformView.input.pointer }
    public func postEvent(_ event: DesktopInputEvent, atStart: Bool) {}
}
