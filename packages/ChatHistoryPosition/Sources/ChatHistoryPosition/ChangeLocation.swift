import Foundation

public enum ChangeLocation: Hashable, Codable {
    case end
    case start
    case at(Px)
    case whole
    case reflow

    public func map(pointPx p: Px, oldHeightPx h: Px, newHeightPx h2: Px) -> Px {
        let newHeight = max(0, h2)
        let delta = newHeight - h
        switch self {
        case .end, .whole:
            return min(max(p, 0), newHeight)
        case .start:
            return min(max(p + delta, 0), newHeight)
        case .at(let y):
            if p < y {
                return min(max(p, 0), newHeight)
            }
            if delta >= 0 {
                return min(p + delta, newHeight)
            }
            if p < y - delta {
                return min(max(y, 0), newHeight)
            }
            return min(max(p + delta, 0), newHeight)
        case .reflow:
            guard h > 0 else { return 0 }
            let scaled = (max(p, 0) * newHeight + h / 2) / h
            return min(scaled, newHeight)
        }
    }

    public func mapIntoRegroup(memberOffsetPx: Px, pointPx: Px, runHeightPx: Px, newHeightPx: Px) -> Px {
        map(pointPx: memberOffsetPx + pointPx, oldHeightPx: runHeightPx, newHeightPx: newHeightPx)
    }
}
