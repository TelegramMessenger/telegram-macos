#if canImport(AppKit) && !LOOM_PORTABLE
import AppKit
import PlatformMac
#endif
import Foundation
import PlatformServices

public enum TestWheel {
    public static func event(_ delta: CGFloat = 0, x: CGFloat = 0, phase: PlatformScrollPhase = .none, momentum: PlatformScrollPhase = .none, timestamp: TimeInterval = PlatformClock.now) -> PlatformInputEvent {
        #if canImport(AppKit) && !LOOM_PORTABLE
        let phases: [PlatformScrollPhase: Int64] = [.began: 1, .active: 2, .ended: 4, .cancelled: 8]
        let momentums: [PlatformScrollPhase: Int64] = [.began: 1, .active: 2, .ended: 3]
        let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(delta), wheel2: Int32(x), wheel3: 0)!
        event.timestamp = CGEventTimestamp(timestamp * 1_000_000_000)
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phases[phase] ?? 0)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentums[momentum] ?? 0)
        return NSEvent(cgEvent: event)!
        #else
        return DesktopInputEvent(typeMask: PlatformEventKind.scroll.mask, kind: .scroll, timestamp: timestamp, scrollingDeltaX: x, scrollingDeltaY: delta, hasPreciseScrollingDeltas: true, location: .zero, scrollPhase: phase, momentumScrollPhase: momentum)
        #endif
    }
}
