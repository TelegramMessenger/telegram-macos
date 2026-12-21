import Foundation

class NewsRow {
    let initialSize: NSSize
    let stableId: AnyHashable
    var index: Int = -1
    private(set) var measured: CGFloat = 0

    init(_ initialSize: NSSize, stableId: AnyHashable) {
        self.initialSize = initialSize
        self.stableId = stableId
    }

    var width: CGFloat {
        return measured == 0 ? initialSize.width : measured
    }

    var isMeasured: Bool {
        return measured != 0
    }

    @discardableResult
    func makeSize(_ width: CGFloat = .greatestFiniteMagnitude) -> Bool {
        measured = width
        return true
    }

    var height: CGFloat {
        return 0
    }
}

enum NewsFeedScroll {
    case keep
    case saveVisible
    case top
    case bottom(AnyHashable)

    var keepsPosition: Bool {
        switch self {
        case .keep, .saveVisible:
            return true
        case .top, .bottom:
            return false
        }
    }
}

struct NewsFeedUpdate {
    let deleted: [Int]
    let inserted: [(Int, NewsRow)]
    let updated: [(Int, NewsRow)]
    let scroll: NewsFeedScroll

    var onlyUpdates: Bool { deleted.isEmpty && inserted.isEmpty }
    var changesRows: Bool { !onlyUpdates || !updated.isEmpty }

    func keepingScroll() -> NewsFeedUpdate {
        NewsFeedUpdate(deleted: deleted, inserted: inserted, updated: updated, scroll: .keep)
    }
}

extension NewsRow {
    var feedPost: NewsPost? {
        if let item = self as? NewsPostRowItem {
            return item.post
        }
        if let panel = self as? NewsPostFeedbackRowItem {
            return panel.post
        }
        return nil
    }
}
