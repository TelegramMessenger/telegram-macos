import Foundation
import LoomCore
import LoomUI
import SwiftSignalKit
import NewsRules

enum NewsUnload {
    #if DEBUG
    static let enabled = true
    static let delay: Double = 180
    #else
    static let enabled = false
    static let delay: Double = 180
    #endif
    static let teardownMargin: Double = 5
    static let band: CGFloat = 0.5
}

struct NewsFeedListSnapshot {
    let records: [Value]
    let avatars: Value
    let retained: [Int: NewsRow]
    let keyMap: [AnyHashable: Int]
    let nextKey: Int
    let anchor: LoomView.LoomScrollPosition?
    let scrollOffset: CGFloat
    let topIdentity: String?

    var fullRecords: Int {
        records.reduce(0) { count, record in
            guard case let .record(fields) = record, fields["kind"]?.asString != "stub" else { return count }
            return count + 1
        }
    }
}

struct NewsReaderSnapshot {
    let pages: [NewsFeedListSnapshot?]
    let pills: [Int?]
    let size: NSSize
    let front: Int
    let feed: Int
    let mode: Value?
    let reading: Value
    let readingAnchor: NewsFeedModeAnchor?
    let rows: NewsReaderRows?
}

struct NewsReaderRows {
    let preparers: [NewsReaderPreparer]
    let generation: Atomic<Int>
}
