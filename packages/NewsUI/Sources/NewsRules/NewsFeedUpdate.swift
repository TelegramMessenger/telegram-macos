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
