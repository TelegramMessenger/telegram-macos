import AppKit
import QuartzCore

enum LabWheel {
    enum Kind {
        case mayBegin
        case began
        case changed
        case ended
        case cancelled
        case momentumBegan
        case momentumChanged
        case momentumEnded
        case phaseless
    }

    static func event(_ kind: Kind, dy: Int32, dx: Int32 = 0, at time: CFTimeInterval = CACurrentMediaTime(), continuous: Bool = true) -> NSEvent? {
        guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: dx == 0 ? 1 : 2, wheel1: dy, wheel2: dx, wheel3: 0) else { return nil }
        cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: continuous ? 1 : 0)
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: scrollPhase(kind))
        cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentumPhase(kind))
        cg.timestamp = CGEventTimestamp(max(0, time) * 1_000_000_000)
        return NSEvent(cgEvent: cg)
    }

    private static func scrollPhase(_ kind: Kind) -> Int64 {
        switch kind {
        case .began: return 1
        case .changed: return 2
        case .ended: return 4
        case .cancelled: return 8
        case .mayBegin: return 128
        case .momentumBegan, .momentumChanged, .momentumEnded, .phaseless: return 0
        }
    }

    private static func momentumPhase(_ kind: Kind) -> Int64 {
        switch kind {
        case .momentumBegan: return 1
        case .momentumChanged: return 2
        case .momentumEnded: return 3
        case .mayBegin, .began, .changed, .ended, .cancelled, .phaseless: return 0
        }
    }
}
