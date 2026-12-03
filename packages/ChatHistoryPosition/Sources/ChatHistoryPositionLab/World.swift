import Foundation
import ChatHistoryPosition

public struct InnerLayout: Hashable, Codable {
    public var headerPt: Double
    public var appendixPt: Double

    public init(headerPt: Double, appendixPt: Double = 0) {
        self.headerPt = headerPt
        self.appendixPt = appendixPt
    }

    public static let standard = InnerLayout(headerPt: 6)
}

public struct WorldRow: Codable, Hashable {
    public var key: Int64
    public var heightPt: Double
    public var flags: RowFlags
    public var order: HistoryOrder
    public var inner: InnerLayout?

    public init(key: Int64, heightPt: Double, flags: RowFlags = [], order: HistoryOrder, inner: InnerLayout? = nil) {
        self.key = key
        self.heightPt = heightPt
        self.flags = flags
        self.order = order
        self.inner = inner
    }
}

public struct Viewport: Codable, Hashable {
    public var heightPt = 800.0
    public var topPt = 60.0
    public var bottomPt = 720.0
    public var widthPt = 640.0
    public var restGapPt = 20.0
    public var topClearancePt = 40.0
    public var scale: Int64 = 2

    public init() {}

    public var pixelScale: PixelScale { PixelScale(factor: scale) }

    public var lines: Lines {
        let s = pixelScale
        return Lines(viewportPx: s.px(heightPt), topPx: s.px(topPt), bottomPx: s.px(bottomPt), restGapPx: s.px(restGapPt),
                     topClearancePx: s.px(topClearancePt), scale: s)
    }
}

public struct World: Codable, Hashable {
    public var history: [WorldRow]
    public var loaded: Range<Int>
    public var viewport: Viewport
    public var firstUnread: Int?

    public init(history: [WorldRow], loaded: Range<Int>? = nil, viewport: Viewport = Viewport(), firstUnread: Int? = nil) {
        self.history = history
        self.loaded = loaded ?? 0..<history.count
        self.viewport = viewport
        self.firstUnread = firstUnread
    }

    public static let w300Heights: [Double] = [44, 62, 88, 120, 36, 200, 54, 300, 72, 140]

    public static func w300() -> World {
        World(history: (0..<300).map { k in
            WorldRow(key: 1_000 + Int64(k), heightPt: w300Heights[k % 10], order: HistoryOrder(major: 1_700_000_000 + Int64(k) * 60), inner: .standard)
        })
    }

    public static func w300d() -> World {
        var rows: [WorldRow] = []
        for k in 0..<300 {
            if k % 12 == 0 {
                rows.append(WorldRow(key: 500_000 + Int64(k), heightPt: 30, flags: [.dateHeader, .notAnchorable],
                                     order: HistoryOrder(major: 1_700_000_000 + Int64(k) * 60, minor: -1)))
            }
            rows.append(WorldRow(key: 1_000 + Int64(k), heightPt: w300Heights[k % 10], order: HistoryOrder(major: 1_700_000_000 + Int64(k) * 60), inner: .standard))
        }
        return World(history: rows)
    }

    public static func w5() -> World {
        World(history: (0..<5).map { k in
            WorldRow(key: 1_000 + Int64(k), heightPt: 60, order: HistoryOrder(major: 1_700_000_000 + Int64(k) * 60), inner: .standard)
        })
    }

    public var scale: PixelScale { viewport.pixelScale }
    public var lines: Lines { viewport.lines }

    public var windowEdges: WindowEdges {
        WindowEdges(containsOldest: loaded.lowerBound == 0, containsNewest: loaded.upperBound == history.count)
    }

    public func index(of key: Int64) -> Int? {
        history.firstIndex { $0.key == key }
    }

    public func rowSpec(_ row: WorldRow, isArrival: Bool = false) -> RowSpec {
        RowSpec(key: RowKey(row.key), heightPx: scale.heightPx(row.heightPt), flags: row.flags, order: row.order, isArrival: isArrival)
    }

    public func loadedSpecs() -> [RowSpec] {
        history[loaded].map { rowSpec($0) }
    }

    public func inner(of key: Int64) -> InnerLayout? {
        history.first { $0.key == key }?.inner
    }
}
