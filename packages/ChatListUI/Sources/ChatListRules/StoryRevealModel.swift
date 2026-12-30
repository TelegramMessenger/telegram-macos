import Foundation
import TelegramRust

package struct StoryRevealInput: Equatable {
    public enum Phase: Equatable {
        case none, mayBegin, began, changed, stationary, ended, cancelled

        fileprivate var code: Double {
            switch self {
            case .none: return 0
            case .mayBegin: return 1
            case .began: return 2
            case .changed: return 3
            case .stationary: return 4
            case .ended: return 5
            case .cancelled: return 6
            }
        }
    }

    public enum Momentum: Equatable {
        case none, began, changed, ended

        fileprivate var code: Double {
            switch self {
            case .none: return 0
            case .began: return 1
            case .changed: return 2
            case .ended: return 3
            }
        }
    }

    public var phase: Phase
    public var momentum: Momentum
    var deltaX: CGFloat
    public var deltaY: CGFloat
    var precise: Bool
    public var time: Double
}

package struct StoryRevealSpring: Equatable {
    public var target: CGFloat
    var start: Double
}

package struct StoryRevealGlide: Equatable {
    var fromFraction: CGFloat
    var speed: Double
}

package final class StoryRevealModel {
    enum Axis: Equatable { case undecided, vertical, horizontal }
    package enum Decision: Equatable { case passThrough, consumed }
    package enum Presentation: Equatable { case revealed, concealed, moving(fraction: CGFloat, opening: Bool, tracking: Bool) }

    package static let span: CGFloat = 75
    package static let topTolerance: CGFloat = 0.5
    package static let scrolledAwayOffset: CGFloat = 4
    #if os(Android)
    package static let opensAfterScroll = true
    #else
    package static let opensAfterScroll = false
    #endif

    private let handle: UInt64

    package var enabled: Bool = true {
        didSet { _ = step(0, enabled ? 1 : 0) }
    }

    package private(set) var fraction: CGFloat
    package private(set) var spring: StoryRevealSpring?
    package private(set) var glide: StoryRevealGlide?
    private(set) var axis: Axis = .undecided
    private(set) var gestureDrivesHeader: Bool = false
    package private(set) var isAnimating: Bool = false
    private(set) var isTracking: Bool = false
    private(set) var isSettledRevealed: Bool
    package private(set) var presentation: Presentation

    package init(revealed: Bool = false, opensAfterScroll: Bool = StoryRevealModel.opensAfterScroll) {
        let flags: UInt64 = (revealed ? 1 : 0) | (opensAfterScroll ? 2 : 0)
        var dummy: UInt8 = 0
        self.handle = telegram_story_reveal_open(flags, &dummy, 0).object ?? 0
        self.fraction = revealed ? 1 : 0
        self.isSettledRevealed = revealed
        self.presentation = revealed ? .revealed : .concealed
    }

    deinit {
        if handle != 0 { _ = loom_bridge_free(handle) }
    }

    private func step(_ op: Double, _ a0: Double = 0, _ a1: Double = 0, _ a2: Double = 0, _ a3: Double = 0, _ a4: Double = 0, _ a5: Double = 0, _ a6: Double = 0) -> (Bool, Double) {
        guard handle != 0 else { return (false, 0) }
        var input = (op, a0, a1, a2, a3, a4, a5, a6)
        var out = (0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)
        guard telegram_story_reveal_step(handle, &input, 64, &out, 56) == TELEGRAM_RUST_DONE else { return (false, 0) }
        let flags = UInt32(out.1)
        fraction = CGFloat(out.0)
        spring = (flags & 1) != 0 ? StoryRevealSpring(target: CGFloat(out.3), start: out.4) : nil
        glide = (flags & 2) != 0 ? StoryRevealGlide(fromFraction: CGFloat(out.5), speed: out.6) : nil
        isAnimating = (flags & 4) != 0
        isTracking = (flags & 8) != 0
        isSettledRevealed = (flags & 16) != 0
        gestureDrivesHeader = (flags & 32) != 0
        let axisBits = (flags >> 6) & 3
        axis = axisBits == 1 ? .vertical : (axisBits == 2 ? .horizontal : .undecided)
        if op != 7 {
            let presBits = (flags >> 8) & 3
            if presBits == 0 {
                presentation = .revealed
            } else if presBits == 1 {
                presentation = .concealed
            } else {
                presentation = .moving(fraction: CGFloat(out.2), opening: (flags & (1 << 10)) != 0, tracking: (flags & (1 << 11)) != 0)
            }
        }
        return ((flags & (1 << 12)) != 0, out.2)
    }

    func takeTableDelta() -> CGFloat? {
        let (hasDelta, delta) = step(7)
        return hasDelta ? CGFloat(delta) : nil
    }

    func stopGlide() { _ = step(6) }

    package func handle(_ input: StoryRevealInput, tableOffset: CGFloat) -> Decision {
        step(1, input.phase.code, input.momentum.code, Double(input.deltaX), Double(input.deltaY), input.precise ? 1 : 0, input.time, Double(tableOffset)).0 ? .consumed : .passThrough
    }

    package func tableDidScroll(offset: CGFloat, time: Double) { _ = step(2, Double(offset), time) }
    package func setRevealed(_ revealed: Bool, animated: Bool, time: Double) { _ = step(3, revealed ? 1 : 0, animated ? 1 : 0, time) }
    package func finishIfPartial(time: Double) { _ = step(4, time) }

    @discardableResult
    func advance(to time: Double) -> Bool { step(5, time).0 }
}
