import Foundation
import NewsRules

final class NewsFixtureRow: NewsRow {
    private let fixedHeight: CGFloat

    init(_ id: String, height: CGFloat) {
        fixedHeight = height
        super.init(NSSize(width: 600, height: height), stableId: id)
        _ = makeSize(600)
    }

    override var height: CGFloat { fixedHeight }

    static func rows(_ prefix: String, count: Int) -> [NewsFixtureRow] {
        (0 ..< count).map { NewsFixtureRow("\(prefix)\($0)", height: 220 + CGFloat(($0 * 137) % 420)) }
    }

    static func prepend(_ prefix: String, count: Int) -> NewsFeedUpdate {
        NewsFeedUpdate(deleted: [], inserted: rows(prefix, count: count).enumerated().map { ($0.offset, $0.element as NewsRow) }, updated: [], scroll: .saveVisible)
    }
}
