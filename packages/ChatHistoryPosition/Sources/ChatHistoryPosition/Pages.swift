import Foundation

struct PageRequests {
    enum State: Hashable {
        case idle
        case requested(since: PositionTime)
    }

    var older = State.idle
    var newer = State.idle

    mutating func settle(_ direction: PageDirection) {
        switch direction {
        case .older: older = .idle
        case .newer: newer = .idle
        }
    }

    mutating func reset() {
        older = .idle
        newer = .idle
    }

    mutating func evaluate(aboveViewportPx above: Px, belowViewportPx below: Px, aheadPx: Px, travel: Int, edges: WindowEdges,
                           now: PositionTime, requireOlder: Bool, requireNewer: Bool, into requests: inout [AdapterRequest]) {
        if !edges.containsOldest, case .idle = older, (travel <= 0 && above < aheadPx) || requireOlder {
            older = .requested(since: now)
            requests.append(.loadPage(.older))
        }
        if !edges.containsNewest, case .idle = newer, (travel >= 0 && below < aheadPx) || requireNewer {
            newer = .requested(since: now)
            requests.append(.loadPage(.newer))
        }
    }

    var outstanding: [PageDirection] {
        var result: [PageDirection] = []
        if case .requested = older { result.append(.older) }
        if case .requested = newer { result.append(.newer) }
        return result
    }
}
