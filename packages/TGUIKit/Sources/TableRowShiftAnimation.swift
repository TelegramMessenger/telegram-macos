import Cocoa

struct TableRowShiftBase: Equatable {
    let beginTime: CFTimeInterval
    let duration: CFTimeInterval
    let speed: Float
}

enum TableRowShiftPlan: Equatable {
    case settle(from: CGFloat, duration: CFTimeInterval)
    case retargetPending(shift: CGFloat)
    case retarget(shift: CGFloat, beginTime: CFTimeInterval, duration: CFTimeInterval)

    static let minimumRetargetDuration: CFTimeInterval = 1.0 / 120.0

    static func make(shift: CGFloat, duration: CFTimeInterval, base: TableRowShiftBase?, now: CFTimeInterval) -> TableRowShiftPlan {
        guard let base else {
            return .settle(from: -shift, duration: duration)
        }
        if base.beginTime == 0 {
            return .retargetPending(shift: shift)
        }
        let speed = base.speed > 0 ? CFTimeInterval(base.speed) : 1
        let remaining = base.beginTime + base.duration / speed - now
        if remaining > minimumRetargetDuration {
            return .retarget(shift: shift, beginTime: now, duration: remaining)
        }
        return .settle(from: -shift, duration: duration)
    }

    static func nearestShift(to index: Int, pivot: Int, in shifts: [(index: Int, shift: CGFloat)]) -> CGFloat? {
        let sameSide = shifts.filter { ($0.index > pivot) == (index > pivot) && $0.index != pivot }
        return sameSide.min(by: { abs($0.index - index) < abs($1.index - index) })?.shift
    }
}

extension CALayer {
    static let tableRowShiftKey = "inputHeight.position.y"

    private var tableRowShiftKeys: [String] {
        return (animationKeys() ?? []).filter { $0.hasPrefix(CALayer.tableRowShiftKey) }
    }

    func removeTableRowShifts() {
        for key in tableRowShiftKeys {
            removeAnimation(forKey: key)
        }
    }

    func reapplyTableRowShifts() {
        for key in tableRowShiftKeys {
            guard let animation = animation(forKey: key) else {
                continue
            }
            removeAnimation(forKey: key)
            add(animation, forKey: key)
        }
    }

    private var overridingVerticalPositionAnimation: CABasicAnimation? {
        for key in (animationKeys() ?? []).reversed() {
            guard let animation = animation(forKey: key) as? CABasicAnimation, !animation.isAdditive else {
                continue
            }
            if animation.keyPath == "position" || animation.keyPath == "position.y" {
                return animation
            }
        }
        return nil
    }

    private var nextTableRowShiftKey: String {
        let base = CALayer.tableRowShiftKey
        guard animation(forKey: base) != nil else {
            return base
        }
        var index = 1
        while animation(forKey: "\(base).\(index)") != nil {
            index += 1
        }
        return "\(base).\(index)"
    }

    private static func verticalValue(_ y: CGFloat, keyPath: String?) -> Any {
        if keyPath == "position" {
            return NSValue(point: NSPoint(x: 0, y: y))
        }
        return NSNumber(value: Double(y))
    }

    func animateTableRowShift(_ shift: CGFloat, duration: CFTimeInterval) {
        guard abs(shift) > 0.25 else {
            return
        }
        let base = overridingVerticalPositionAnimation
        let plan = TableRowShiftPlan.make(
            shift: shift,
            duration: duration,
            base: base.map { TableRowShiftBase(beginTime: $0.beginTime, duration: $0.duration, speed: $0.speed) },
            now: convertTime(CACurrentMediaTime(), from: nil)
        )
        let animation: CABasicAnimation
        switch plan {
        case let .settle(from, duration):
            animation = CABasicAnimation(keyPath: "position.y")
            animation.fromValue = NSNumber(value: Double(from))
            animation.toValue = NSNumber(value: 0)
            animation.duration = duration
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        case let .retargetPending(shift):
            guard let base, let copy = base.copy() as? CABasicAnimation else {
                return
            }
            animation = copy
            animation.delegate = nil
            animation.fromValue = CALayer.verticalValue(0, keyPath: base.keyPath)
            animation.toValue = CALayer.verticalValue(shift, keyPath: base.keyPath)
            animation.byValue = nil
        case let .retarget(shift, beginTime, duration):
            animation = CABasicAnimation(keyPath: "position.y")
            animation.fromValue = NSNumber(value: 0)
            animation.toValue = NSNumber(value: Double(shift))
            animation.beginTime = beginTime
            animation.duration = duration
            animation.timingFunction = base?.timingFunction ?? CAMediaTimingFunction(name: .easeOut)
            animation.isRemovedOnCompletion = base?.isRemovedOnCompletion ?? true
            animation.fillMode = base?.fillMode ?? .removed
        }
        animation.isAdditive = true
        add(animation, forKey: nextTableRowShiftKey)
    }
}
