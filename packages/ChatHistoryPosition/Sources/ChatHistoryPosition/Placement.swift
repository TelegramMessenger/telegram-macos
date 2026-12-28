public struct FocusRect: Hashable, Codable {
    public var minPx: Px
    public var maxPx: Px

    public init(minPx: Px, maxPx: Px) {
        self.minPx = minPx
        self.maxPx = maxPx
    }

    public var midPx: Px { floorDivide(minPx + maxPx, 2) }
}

public enum Placement: Hashable, Codable {
    case newestEdge
    case oldestEdge
    case top(RowKey, gapPx: Px)
    case bottom(RowKey, gapPx: Px)
    case center(RowKey)
    case rect(RowKey, FocusRect)
    case minimalVisible(RowKey)
    case keep(RowKey)

    public var key: RowKey? {
        switch self {
        case .newestEdge, .oldestEdge:
            return nil
        case .top(let k, _), .bottom(let k, _), .center(let k), .rect(let k, _), .minimalVisible(let k), .keep(let k):
            return k
        }
    }
}
