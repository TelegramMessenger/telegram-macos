import Foundation

package enum NewsScroll {
    case initial
    case keep
    case top
    case bottom(AnyHashable)
}

package enum NewsFeedScroll {
    case keep
    case saveVisible
    case top
    case bottom(AnyHashable)

    package var keepsPosition: Bool {
        switch self {
        case .keep, .saveVisible:
            return true
        case .top, .bottom:
            return false
        }
    }
}

package struct NewsFeedUpdate {
    package let deleted: [Int]
    package let inserted: [(Int, NewsRow)]
    package let updated: [(Int, NewsRow)]
    package let scroll: NewsFeedScroll

    package init(deleted: [Int], inserted: [(Int, NewsRow)], updated: [(Int, NewsRow)], scroll: NewsFeedScroll) {
        self.deleted = deleted
        self.inserted = inserted
        self.updated = updated
        self.scroll = scroll
    }

    package var onlyUpdates: Bool { deleted.isEmpty && inserted.isEmpty }
    package var changesRows: Bool { !onlyUpdates || !updated.isEmpty }

    package func keepingScroll() -> NewsFeedUpdate {
        NewsFeedUpdate(deleted: deleted, inserted: inserted, updated: updated, scroll: .keep)
    }
}

package func newsFeedScroll(_ scroll: NewsScroll, leftIds: [AnyHashable], rightIds: [AnyHashable], preservesPrepends: Bool) -> NewsFeedScroll {
    switch scroll {
    case .initial:
        return .keep
    case .top:
        return .top
    case let .bottom(stableId):
        return .bottom(stableId)
    case .keep:
        let common = Set(leftIds).intersection(rightIds)
        let keepsOrder = leftIds.filter { common.contains($0) } == rightIds.filter { common.contains($0) }
        let prepended = (rightIds.firstIndex(where: { common.contains($0) }) ?? 0) > 0
        return (!keepsOrder || prepended) && preservesPrepends ? .saveVisible : .keep
    }
}
