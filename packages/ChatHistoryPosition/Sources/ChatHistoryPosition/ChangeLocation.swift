public enum ChangeLocation: Hashable, Codable {
    case end
    case start
    case at(Px)
    case whole
    case reflow

    public func map(pointPx p: Px, oldHeightPx h: Px, newHeightPx h2: Px) -> Px {
        let newHeight = max(0, h2)
        let delta = newHeight - h
        let point: Px
        switch self {
        case .end, .whole:
            point = p
        case .start:
            point = p + delta
        case .at(let y):
            if p < y {
                point = p
            } else if delta < 0 && p < y - delta {
                point = y
            } else {
                point = p + delta
            }
        case .reflow:
            guard h > 0 else { return 0 }
            let scaled = (max(p, 0) * newHeight + h / 2) / h
            return min(scaled, newHeight)
        }
        return min(max(point, 0), newHeight)
    }

    public func mapIntoRegroup(memberOffsetPx: Px, pointPx: Px, runHeightPx: Px, newHeightPx: Px) -> Px {
        map(pointPx: memberOffsetPx + pointPx, oldHeightPx: runHeightPx, newHeightPx: newHeightPx)
    }
}
