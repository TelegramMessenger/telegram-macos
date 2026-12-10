import Cocoa
import LoomCore
import LoomUI
import SwiftSignalKit

enum NewsUnload {
    #if LOOM_BENCH
    static var enabled = ProcessInfo.processInfo.environment["TG_NEWS_UNLOAD"] == "1"
    static var delay: Double = ProcessInfo.processInfo.environment["TG_NEWS_UNLOAD_DELAY"].flatMap(Double.init) ?? 180
    #elseif DEBUG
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

struct NewsUnloadStats {
    let ms: Double
    let lists: Int
    let records: Int
    let fullRecords: Int
    let retained: Int
    let encodedBytes: Int

    init(snapshots: [NewsFeedListSnapshot], ms: Double) {
        self.ms = ms
        lists = snapshots.count
        records = snapshots.reduce(0) { $0 + $1.records.count }
        fullRecords = snapshots.reduce(0) { $0 + $1.fullRecords }
        retained = snapshots.reduce(0) { $0 + $1.retained.count }
        #if LOOM_BENCH
        encodedBytes = snapshots.reduce(0) { $0 + NewsUnloadStats.encodedSize(.list($1.records)) + NewsUnloadStats.encodedSize($1.avatars) }
        #else
        encodedBytes = 0
        #endif
    }

    static func encodedSize(_ value: Value) -> Int {
        switch value {
        case .null, .bool:
            return 1
        case let .int(number):
            return 1 + varintSize(UInt64(bitPattern: Int64((number << 1) ^ (number >> 63))))
        case .double:
            return 9
        case let .string(text):
            let bytes = text.utf8.count
            return 1 + varintSize(UInt64(bytes)) + bytes
        case let .list(items):
            return items.reduce(1 + varintSize(UInt64(items.count))) { $0 + encodedSize($1) }
        case let .record(record):
            let keys = record.keys
            return keys.reduce(1 + varintSize(UInt64(keys.count))) { total, key in
                let bytes = key.utf8.count
                return total + varintSize(UInt64(bytes)) + bytes + encodedSize(record[key] ?? .null)
            }
        case let .spans(spans):
            return encodedSize(spans.asValueList())
        }
    }

    private static func varintSize(_ value: UInt64) -> Int {
        var remaining = value
        var size = 1
        while remaining >= 0x80 {
            remaining >>= 7
            size += 1
        }
        return size
    }
}
