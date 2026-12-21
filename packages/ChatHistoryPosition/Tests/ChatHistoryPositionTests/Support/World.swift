import Foundation
import ChatHistoryPosition

struct WorldRow: Hashable {
    var key: Int64
    var heightPt: Double
    var flags: RowFlags = []
    var order: HistoryOrder

    func spec(scale: PixelScale, isArrival: Bool = false) -> RowSpec {
        RowSpec(key: RowKey(key), heightPx: scale.heightPx(heightPt), flags: flags, order: order, isArrival: isArrival)
    }
}

struct Viewport: Hashable {
    var heightPt = 800.0
    var topPt = 60.0
    var bottomPt = 720.0
    var restGapPt = 20.0
    var topClearancePt = 40.0
    var scale: Int64 = 2

    var pixelScale: PixelScale { PixelScale(factor: scale) }

    var lines: Lines {
        let s = pixelScale
        return Lines(viewportPx: s.px(heightPt), topPx: s.px(topPt), bottomPx: s.px(bottomPt), restGapPx: s.px(restGapPt),
                     topClearancePx: s.px(topClearancePt), scale: s)
    }
}

struct World: Hashable {
    var history: [WorldRow]
    var loaded: Range<Int>
    var viewport: Viewport

    init(history: [WorldRow], loaded: Range<Int>? = nil, viewport: Viewport = Viewport()) {
        self.history = history
        self.loaded = loaded ?? 0..<history.count
        self.viewport = viewport
    }

    static func w300(loaded: Range<Int>? = nil, top: Double? = nil) -> World {
        let heights: [Double] = [44, 62, 88, 120, 36, 200, 54, 300, 72, 140]
        var viewport = Viewport()
        if let top { viewport.topPt = top }
        return World(history: (0..<300).map { message($0, height: heights[$0 % 10]) }, loaded: loaded, viewport: viewport)
    }

    static func w300d() -> World {
        var rows: [WorldRow] = []
        for (k, msg) in w300().history.enumerated() {
            if k % 12 == 0 {
                rows.append(WorldRow(key: 500_000 + Int64(k), heightPt: 30, flags: [.dateHeader, .notAnchorable],
                                     order: HistoryOrder(major: 1_700_000_000 + Int64(k) * 60, minor: -1)))
            }
            rows.append(msg)
        }
        return World(history: rows)
    }

    static func w5() -> World { World(history: (0..<5).map { message($0, height: 60) }) }

    private static func message(_ index: Int, height: Double) -> WorldRow {
        WorldRow(key: 1_000 + Int64(index), heightPt: height, order: HistoryOrder(major: 1_700_000_000 + Int64(index) * 60))
    }

    var scale: PixelScale { viewport.pixelScale }
    var lines: Lines { viewport.lines }
    var windowEdges: WindowEdges { WindowEdges(containsOldest: loaded.lowerBound == 0, containsNewest: loaded.upperBound == history.count) }
    func loadedSpecs() -> [RowSpec] { history[loaded].map { $0.spec(scale: scale) } }
}
