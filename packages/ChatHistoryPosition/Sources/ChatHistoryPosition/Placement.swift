import Foundation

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

    public func replacingKey(_ key: RowKey) -> Placement {
        switch self {
        case .newestEdge, .oldestEdge:
            return self
        case .top(_, let gap):
            return .top(key, gapPx: gap)
        case .bottom(_, let gap):
            return .bottom(key, gapPx: gap)
        case .center:
            return .center(key)
        case .rect(_, let rect):
            return .rect(key, rect)
        case .minimalVisible:
            return .minimalVisible(key)
        case .keep:
            return .keep(key)
        }
    }
}

enum EdgeClamp: UInt8, Hashable {
    case newest
    case oldest
}

struct PlacementFrame: Hashable {
    var lines: Lines
    var offsetPx: Px
    var bottomSlackPx: Px
    var pin: PinTarget
    var scanLimit: Int
}

struct PlacementResult: Hashable {
    var offsetPx: Px
    var landing: Anchor?
    var clamp: EdgeClamp?
}

extension RowGeometry {
    func scrollRange(in frame: PlacementFrame) -> ClosedRange<Px> {
        let newest = totalPx + frame.bottomSlackPx - frame.lines.pinLinePx
        let oldest = min(-frame.lines.topPx, newest)
        return oldest...newest
    }

    func pinOffset(in frame: PlacementFrame) -> Px {
        let newest = scrollRange(in: frame).upperBound
        guard let pinRow = lastPinTarget(scanLimit: frame.scanLimit) else { return newest }
        let hasTrailingSponsored = pinRow.index < count - 1
        if hasTrailingSponsored && pinRow.bottomPx < frame.lines.readablePx {
            return newest
        }
        return min(pinRow.bottomPx - frame.lines.pinLinePx + frame.pin.revealedTrailingPx, newest)
    }

    func topClearance(of hit: RowHit, lines: Lines) -> Px {
        hit.flags.isDisjoint(with: .clearanceExempt) ? lines.topClearancePx : 0
    }

    func solve(_ anchor: Anchor, lines: Lines) -> Px? {
        guard let top = topPx(of: anchor.key) else { return nil }
        return top + anchor.pointPx - lines.y(anchor.line) - anchor.distancePx
    }

    func rebase(_ anchor: Anchor, at offset: Px, lines: Lines) -> Anchor {
        guard let top = topPx(of: anchor.key) else { return anchor }
        var rebased = anchor
        rebased.distancePx = top + anchor.pointPx - offset - lines.y(anchor.line)
        return rebased
    }

    func place(_ placement: Placement, in frame: PlacementFrame) -> PlacementResult? {
        let lines = frame.lines
        let raw: (offset: Px, landing: Anchor?)
        switch placement {
        case .newestEdge:
            raw = (pinOffset(in: frame), nil)
        case .oldestEdge:
            raw = (-lines.topPx, first().map { Anchor(key: $0.key, pointPx: 0, line: .top, distancePx: 0) })
        case .top(let key, let gap):
            guard let hit = hit(key) else { return nil }
            raw = topPlacement(hit, gap: max(gap, topClearance(of: hit, lines: lines)), lines: lines)
        case .bottom(let key, let gap):
            guard let hit = hit(key) else { return nil }
            raw = (hit.bottomPx - (lines.bottomPx - gap), Anchor(key: key, pointPx: hit.heightPx, line: .bottom, distancePx: -gap))
        case .center(let key):
            guard let hit = hit(key) else { return nil }
            raw = centerPlacement(hit, lines: lines)
        case .rect(let key, let rect):
            guard let hit = hit(key) else { return nil }
            if hit.heightPx <= lines.readablePx {
                raw = centerPlacement(hit, lines: lines)
            } else {
                let wanted = hit.topPx + rect.midPx - lines.midPx
                let lowest = hit.topPx - (lines.topPx + topClearance(of: hit, lines: lines))
                let highest = hit.bottomPx - lines.bottomPx
                let offset = max(lowest, min(wanted, highest))
                let landing = Anchor(key: key, pointPx: rect.midPx, line: .mid, distancePx: hit.topPx + rect.midPx - offset - lines.midPx)
                raw = (offset, landing)
            }
        case .minimalVisible(let key):
            guard let hit = hit(key) else { return nil }
            let current = frame.offsetPx
            let screenTop = hit.topPx - current
            let offset: Px
            if lines.isFullyVisible(screenTop: screenTop, screenBottom: screenTop + hit.heightPx) {
                offset = current
            } else if hit.heightPx > lines.readablePx || screenTop < lines.topPx {
                offset = hit.topPx - lines.topPx
            } else {
                offset = hit.bottomPx - lines.bottomPx
            }
            raw = (offset, Anchor(key: key, pointPx: 0, line: .top, distancePx: hit.topPx - offset - lines.topPx))
        case .keep(let key):
            guard let hit = hit(key) else { return nil }
            raw = (frame.offsetPx, Anchor(key: key, pointPx: 0, line: .top, distancePx: hit.topPx - frame.offsetPx - lines.topPx))
        }
        let range = scrollRange(in: frame)
        if raw.offset > range.upperBound {
            return PlacementResult(offsetPx: range.upperBound, landing: raw.landing.map { rebase($0, at: range.upperBound, lines: lines) }, clamp: .newest)
        }
        if raw.offset < range.lowerBound {
            return PlacementResult(offsetPx: range.lowerBound, landing: raw.landing.map { rebase($0, at: range.lowerBound, lines: lines) }, clamp: .oldest)
        }
        return PlacementResult(offsetPx: raw.offset, landing: raw.landing, clamp: nil)
    }

    private func topPlacement(_ hit: RowHit, gap: Px, lines: Lines) -> (offset: Px, landing: Anchor?) {
        (hit.topPx - (lines.topPx + gap), Anchor(key: hit.key, pointPx: 0, line: .top, distancePx: gap))
    }

    private func centerPlacement(_ hit: RowHit, lines: Lines) -> (offset: Px, landing: Anchor?) {
        if hit.heightPx > lines.readablePx {
            return topPlacement(hit, gap: topClearance(of: hit, lines: lines), lines: lines)
        }
        let point = hit.heightPx / 2
        return (hit.topPx + point - lines.midPx, Anchor(key: hit.key, pointPx: point, line: .mid, distancePx: 0))
    }
}
