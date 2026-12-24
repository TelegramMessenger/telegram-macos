public struct DiamondBursts {
    public private(set) var items: [DiamondStarBurst] = []
    private var seed: UInt32 = 1

    public init(style: DiamondStyle? = nil, reduced: Bool = false) {
        if let style, !reduced, style.animationMode == .entrance, style.backgroundStars, style.starOpacity > 0.001 {
            items = [DiamondStarBurst(startTime: 0, seed: 0)]
        }
    }

    public mutating func emit(at time: Float, tap: Bool, style: DiamondStyle, completing: Bool, reduced: Bool) {
        guard time.isFinite, !reduced, style.starOpacity > 0.001,
              style.backgroundStars || completing || (tap && style.tapToSpin) else { return }
        if items.count >= 3 { items.removeFirst() }
        items.append(DiamondStarBurst(startTime: time, seed: seed, isFromTap: tap))
        seed = (seed + 1) % 65536
    }

    public mutating func expire(at time: Float) {
        items.removeAll { time - $0.startTime >= DiamondStarBurst.lifetime }
    }

    public mutating func clear(taps: Bool? = nil) {
        items.removeAll { taps == nil || $0.isFromTap == taps }
    }
}

public struct DiamondGrowth {
    public private(set) var scale: Float = 1
    private var velocity: Float = 0
    public var active: Bool { scale != 1 || velocity != 0 }

    public init() {}

    public mutating func reset(dragging: Bool, style: DiamondStyle) {
        scale = dragging ? style.dragGrow : 1
        velocity = 0
    }

    public mutating func advance(_ dt: Float, dragging: Bool, style: DiamondStyle, reduced: Bool) {
        if reduced { return reset(dragging: dragging, style: style) }
        guard dt.isFinite, dt > 0, style.dragGrow != 1 || active else { return }
        let target: Float = dragging ? style.dragGrow : 1
        var remaining = min(dt, 0.05)
        while remaining > 0 {
            let step = min(remaining, 1 / Float(240))
            velocity += ((target - scale) * 196 - 2 * style.growDamping * 14 * velocity) * step
            scale += velocity * step
            remaining = max(0, remaining - step)
        }
        if abs(scale - target) < 0.0001 && abs(velocity) < 0.0001 {
            scale = target
            velocity = 0
        }
    }
}
