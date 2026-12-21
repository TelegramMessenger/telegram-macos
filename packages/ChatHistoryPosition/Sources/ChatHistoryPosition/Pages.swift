struct PageRequests {
    private(set) var olderRequested = false
    private(set) var newerRequested = false

    mutating func settle(_ direction: PageDirection) {
        switch direction {
        case .older: olderRequested = false
        case .newer: newerRequested = false
        }
    }

    mutating func evaluate(aboveViewportPx above: Px, belowViewportPx below: Px, aheadPx: Px, travel: Int, edges: WindowEdges,
                           requireOlder: Bool, requireNewer: Bool, into requests: inout [AdapterRequest]) {
        if !edges.containsOldest, !olderRequested, (travel <= 0 && above < aheadPx) || requireOlder {
            olderRequested = true
            requests.append(.loadPage(.older))
        }
        if !edges.containsNewest, !newerRequested, (travel >= 0 && below < aheadPx) || requireNewer {
            newerRequested = true
            requests.append(.loadPage(.newer))
        }
    }
}
