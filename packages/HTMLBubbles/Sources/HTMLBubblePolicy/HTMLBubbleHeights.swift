package struct HTMLBubbleHeights {
    package enum Change {
        case none
        case first
        case changed
    }

    package var liveKey: String?
    private var last: Double = 0
    private var known: [String: Double] = [:]

    package init() {}

    package func isKnown(_ key: String) -> Bool {
        return known[key] != nil
    }

    package func height(width: Double) -> Double? {
        return HTMLBubbleLayoutPolicy.matchingLayout(liveKey: liveKey, layouts: known, width: width)
    }

    package func expected(width: Double, hint: Double, webKit: Bool) -> Double {
        if let height = height(width: width) {
            return height
        }
        return last > 0 ? last : max(hint, webKit ? HTMLBubbleLayoutPolicy.webKitFallbackHeight : 0)
    }

    @discardableResult
    package mutating func prepare(_ height: Double, key: String) -> Change {
        guard height > 0 else {
            return .none
        }
        if last == 0 {
            last = height
        }
        guard let previous = known.updateValue(height, forKey: key) else {
            return .first
        }
        return previous == height ? .none : .changed
    }

    package mutating func show(_ height: Double) -> Bool {
        let changed = HTMLBubbleLayoutPolicy.heightChanged(from: last, to: height)
        if height > 0 {
            last = height
            if let liveKey {
                known[liveKey] = height
            }
        }
        return changed
    }

    package mutating func forget() {
        known.removeAll()
    }
}
