import Foundation
import TelegramRust

public struct MorphSpring: Equatable {
    public let omega: Double
    public let damping: Double

    public static let position = MorphSpring(omega: 21.0, damping: 0.84)
    public static let width = MorphSpring(omega: 22.5, damping: 0.74)
    public static let height = MorphSpring(omega: 19.0, damping: 0.76)
    public static let roundness = MorphSpring(omega: 15.0, damping: 0.92)
    public static let openness = MorphSpring(omega: 21.0, damping: 1.0)
    public static let collapse = MorphSpring(omega: 23.56, damping: 1.0)

    public init(omega: Double, damping: Double) { (self.omega, self.damping) = (omega, damping) }

    public func solve(_ t: Double, displacement x0: Double, velocity v0: Double) -> (x: Double, v: Double) {
        var input = TelegramMorphSpringInput(omega: omega, damping: damping, a: t, b: x0, c: v0), out = TelegramMorphSpringState(x: x0, v: v0)
        _ = telegram_morph_plan(0, &input, MemoryLayout<TelegramMorphSpringInput>.size, &out, MemoryLayout<TelegramMorphSpringState>.size)
        return (out.x, out.v)
    }

    public func settlingTime(displacement x0: Double, velocity v0: Double, tolerance: Double) -> Double {
        var input = TelegramMorphSpringInput(omega: omega, damping: damping, a: x0, b: v0, c: tolerance), out = 0.0
        _ = telegram_morph_plan(1, &input, MemoryLayout<TelegramMorphSpringInput>.size, &out, 8)
        return out
    }
}

public struct MorphState: Equatable {
    public var center: CGPoint, size: CGSize
    public var roundness: CGFloat, openness: CGFloat

    public static let zero = MorphState(center: CGPoint(), size: CGSize(), roundness: 0, openness: 0)

    public init(center: CGPoint, size: CGSize, roundness: CGFloat, openness: CGFloat) {
        (self.center, self.size, self.roundness, self.openness) = (center, size, roundness, openness)
    }

    public init(rect: CGRect, cornerRadius: CGFloat, openness: CGFloat) {
        let half = min(rect.size.width, rect.size.height) / 2
        self.init(center: CGPoint(x: NSMidX(rect), y: NSMidY(rect)), size: rect.size, roundness: half > 0 ? max(0, min(1, cornerRadius / half)) : 0, openness: openness)
    }

    init(_ raw: TelegramMorphValues) {
        self.init(center: CGPoint(x: raw.v.0, y: raw.v.1), size: CGSize(width: raw.v.2, height: raw.v.3), roundness: CGFloat(raw.v.4), openness: CGFloat(raw.v.5))
    }

    var raw: TelegramMorphValues { TelegramMorphValues(v: (Double(center.x), Double(center.y), Double(size.width), Double(size.height), Double(roundness), Double(openness))) }

    public var rect: CGRect { NSMakeRect(center.x - size.width / 2, center.y - size.height / 2, size.width, size.height) }
    public var cornerRadius: CGFloat { max(0, min(1, roundness)) * min(size.width, size.height) / 2 }
    public static func == (a: MorphState, b: MorphState) -> Bool { a.values == b.values }
    public var values: [Double] { [center.x, center.y, size.width, size.height, roundness, openness].map { Double($0) } }
}

public struct MorphPlan: Equatable {
    public static let step = 1.0 / 120.0, maximumDuration = 2.0

    public let from: MorphState, to: MorphState, duration: Double
    private let velocity: MorphState, expanding: Bool

    public init(from: MorphState, to: MorphState, velocity: MorphState = .zero, expanding: Bool) {
        var input = TelegramMorphSample(from: from.raw, to: to.raw, velocity: velocity.raw, duration: 0, t: 0), duration = 0.0
        _ = telegram_morph_plan(expanding ? 2 : 3, &input, MemoryLayout<TelegramMorphSample>.size, &duration, 8)
        (self.from, self.to, self.duration, self.velocity, self.expanding) = (from, to, duration, velocity, expanding)
    }

    public func state(at t: Double) -> MorphState {
        t > 0 ? (t < duration ? sample(expanding ? 4 : 5, at: t) : to) : from
    }

    public func velocity(at t: Double) -> MorphState {
        t < duration ? sample(expanding ? 6 : 7, at: t) : .zero
    }

    private func sample(_ op: UInt64, at t: Double) -> MorphState {
        var input = TelegramMorphSample(from: from.raw, to: to.raw, velocity: velocity.raw, duration: duration, t: t), out = TelegramMorphValues()
        _ = telegram_morph_plan(op, &input, MemoryLayout<TelegramMorphSample>.size, &out, MemoryLayout<TelegramMorphValues>.size)
        return MorphState(out)
    }

    public var times: [Double] {
        guard duration > 0 else { return [0] }
        return (0 ... max(1, Int((duration / Self.step).rounded(.up)))).map { min(duration, Double($0) * Self.step) }
    }
}
