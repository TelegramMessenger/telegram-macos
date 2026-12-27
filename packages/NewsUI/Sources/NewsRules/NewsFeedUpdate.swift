import Foundation

package enum NewsScroll {
    case initial, keep, top
    case bottom(AnyHashable)
}

package enum NewsFeedScroll {
    case keep, saveVisible, top
    case bottom(AnyHashable)

    package var keepsPosition: Bool {
        switch self {
        case .keep, .saveVisible: return true
        case .top, .bottom: return false
        }
    }
}

package struct NewsFeedUpdate {
    package let deleted: [Int]
    package let inserted: [(Int, NewsRow)]
    package let updated: [(Int, NewsRow)]
    package let scroll: NewsFeedScroll

    package init(deleted: [Int], inserted: [(Int, NewsRow)], updated: [(Int, NewsRow)], scroll: NewsFeedScroll) {
        (self.deleted, self.inserted, self.updated, self.scroll) = (deleted, inserted, updated, scroll)
    }

    package var onlyUpdates: Bool { deleted.isEmpty && inserted.isEmpty }
    package var changesRows: Bool { !onlyUpdates || !updated.isEmpty }

    package func keepingScroll() -> NewsFeedUpdate {
        NewsFeedUpdate(deleted: deleted, inserted: inserted, updated: updated, scroll: .keep)
    }
}

package func newsFeedScroll(_ scroll: NewsScroll, leftIds: [AnyHashable], rightIds: [AnyHashable], preservesPrepends: Bool) -> NewsFeedScroll {
    switch scroll {
    case .initial: return .keep
    case .top: return .top
    case let .bottom(stableId): return .bottom(stableId)
    case .keep:
        guard preservesPrepends, !leftIds.isEmpty, !rightIds.isEmpty else { return .keep }
        var codes: [AnyHashable: Int64] = [:]
        codes.reserveCapacity(leftIds.count + rightIds.count)
        var next: Int64 = 0
        let out = newsRunChanges(leftCount: leftIds.count, rightCount: rightIds.count, preservesPrepends: true) { input in
            for id in leftIds {
                let code = codes[id] ?? { next += 1; codes[id] = next; return next }()
                input.append(contentsOf: [1, 0, UInt64(bitPattern: code)])
            }
            for id in rightIds {
                let code = codes[id] ?? { next += 1; codes[id] = next; return next }()
                input.append(contentsOf: [1, 0, UInt64(bitPattern: code)])
            }
        }
        return out.count >= 4 && out[3] != 0 ? .saveVisible : .keep
    }
}
