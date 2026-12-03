import Foundation
import CoreGraphics

enum EntertainmentWindowedPanels {
    static let defaultsKey = "EntertainmentWindowedPanels"
    static let releaseGrace: Double = 8
    private static let stored: Bool = {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: defaultsKey) != nil else {
            return false
        }
        return defaults.bool(forKey: defaultsKey)
    }()
    static var labOverride: Bool?

    static var isEnabled: Bool {
        return labOverride ?? stored
    }
}

struct EmojiPanelRowGeometry {
    static let collapsedLines = 3
    static let statusLines = 5

    static func perLine(width: CGFloat, cellWidth: CGFloat) -> Int {
        return max(1, Int(floor(max(300, width - 20) / cellWidth)))
    }

    static func shown(count: Int, perLine: Int, collapsible: Bool, revealed: Bool, statusCap: Bool) -> (cells: Int, more: Int) {
        let count = max(0, count)
        let perLine = max(1, perLine)
        var cells = count
        if collapsible, !revealed, count > collapsedLines * perLine {
            cells = collapsedLines * perLine - 1
        }
        if statusCap, !revealed {
            cells = min(count, perLine * statusLines - 1)
        }
        return (cells, count - cells)
    }

    static func entries(count: Int, perLine: Int, collapsible: Bool, revealed: Bool, statusCap: Bool) -> Int {
        let shown = self.shown(count: count, perLine: perLine, collapsible: collapsible, revealed: revealed, statusCap: statusCap)
        return shown.cells + (shown.more > 0 ? 1 : 0)
    }

    static func height(titleHeight: CGFloat?, hasUnlock: Bool, cellHeight: CGFloat, entries: Int, perLine: Int) -> CGFloat {
        var height: CGFloat = 0
        if let titleHeight {
            height += titleHeight + (hasUnlock ? 15 : 5)
        }
        height += cellHeight * CGFloat(ceil(CGFloat(entries) / CGFloat(max(1, perLine))))
        if titleHeight != nil {
            height += 7
        }
        return height
    }

    static func wantedPrefix(count: Int, perLine: Int, collapsible: Bool, revealed: Bool) -> Int? {
        let shown = self.shown(count: count, perLine: perLine, collapsible: collapsible, revealed: revealed, statusCap: false)
        guard collapsible, !revealed, shown.more > 0 else {
            return nil
        }
        return shown.cells
    }
}

struct PanelSkeletonLayout: Equatable {
    private(set) var minY: [CGFloat] = []
    private(set) var maxY: [CGFloat] = []

    init() {
    }

    init(groups: [(minY: CGFloat, maxY: CGFloat)]) {
        self.minY = groups.map(\.minY)
        self.maxY = groups.map(\.maxY)
    }

    var count: Int {
        return self.minY.count
    }

    func groups(minY lower: CGFloat, maxY upper: CGFloat) -> Range<Int> {
        guard !self.minY.isEmpty, upper > lower else {
            return 0 ..< 0
        }
        var lo = 0
        var hi = self.maxY.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if self.maxY[mid] <= lower {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        let first = lo
        lo = first
        hi = self.minY.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if self.minY[mid] < upper {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return first < lo ? first ..< lo : 0 ..< 0
    }

    func distance(of group: Int, toMinY lower: CGFloat, maxY upper: CGFloat) -> CGFloat {
        if self.maxY[group] <= lower {
            return lower - self.maxY[group]
        }
        if self.minY[group] >= upper {
            return self.minY[group] - upper
        }
        return 0
    }
}

struct PanelWindowPlan: Equatable {
    var visible: Range<Int>
    var want: Range<Int>
    var fetch: [Int]
    var evict: [Int]
}

struct PanelWindowPlanner: Equatable {
    var leadScreens: CGFloat = 3
    var trailScreens: CGFloat = 1.5
    var velocityLead: CGFloat = 0.25
    var keepScreens: CGFloat = 5
    var itemBudget: Int = 1500
    var batchItems: Int = 400
    var batchGroups: Int = 8

    func wantRange(viewport: (minY: CGFloat, maxY: CGFloat), direction: PanelScrollDirection, speed: CGFloat) -> (minY: CGFloat, maxY: CGFloat) {
        let screen = max(1, viewport.maxY - viewport.minY)
        let lead = max(self.leadScreens * screen, abs(speed) * self.velocityLead)
        let trail = self.trailScreens * screen
        switch direction {
        case .up:
            return (viewport.minY - lead, viewport.maxY + trail)
        case .down, .none:
            return (viewport.minY - trail, viewport.maxY + lead)
        }
    }

    func plan(layout: PanelSkeletonLayout, viewport: (minY: CGFloat, maxY: CGFloat), direction: PanelScrollDirection, speed: CGFloat, weights: [Int], loaded: Set<Int>, present: Set<Int>? = nil, inFlight: Set<Int>, allowEvict: Bool) -> PanelWindowPlan {
        let present = present.map { $0.union(loaded) } ?? loaded
        guard layout.count > 0, viewport.maxY > viewport.minY else {
            return PanelWindowPlan(visible: 0 ..< 0, want: 0 ..< 0, fetch: [], evict: [])
        }
        let screen = viewport.maxY - viewport.minY
        let visible = layout.groups(minY: viewport.minY, maxY: viewport.maxY)
        let range = self.wantRange(viewport: viewport, direction: direction, speed: speed)
        let want = layout.groups(minY: range.minY, maxY: range.maxY)
        let weight: (Int) -> Int = { index in
            return index < weights.count ? max(0, weights[index]) : 0
        }
        let ahead: (Int) -> Bool = { index in
            switch direction {
            case .up:
                return layout.minY[index] < viewport.minY
            case .down, .none:
                return layout.maxY[index] > viewport.maxY
            }
        }
        let candidates = want.filter { !loaded.contains($0) && !inFlight.contains($0) }.sorted { lhs, rhs in
            let lv = visible.contains(lhs)
            let rv = visible.contains(rhs)
            if lv != rv {
                return lv
            }
            let ld = layout.distance(of: lhs, toMinY: viewport.minY, maxY: viewport.maxY)
            let rd = layout.distance(of: rhs, toMinY: viewport.minY, maxY: viewport.maxY)
            if ld != rd {
                return ld < rd
            }
            let la = ahead(lhs)
            let ra = ahead(rhs)
            if la != ra {
                return la
            }
            return lhs < rhs
        }
        var held = 0
        for index in want where present.contains(index) || inFlight.contains(index) {
            held += weight(index)
        }
        var fetch: [Int] = []
        for index in candidates {
            if !visible.contains(index), held + weight(index) > self.itemBudget {
                continue
            }
            held += weight(index)
            fetch.append(index)
        }
        let keepMin = viewport.minY - self.keepScreens * screen
        let keepMax = viewport.maxY + self.keepScreens * screen
        var outside: [Int] = []
        var remaining: [Int] = []
        for index in present.sorted() where !visible.contains(index) {
            if index >= layout.count || layout.maxY[index] <= keepMin || layout.minY[index] >= keepMax {
                outside.append(index)
            } else {
                remaining.append(index)
            }
        }
        var evict: [Int] = []
        if allowEvict {
            evict = outside
            var total = 0
            for index in remaining {
                total += weight(index)
            }
            for index in visible where present.contains(index) {
                total += weight(index)
            }
            for index in inFlight {
                total += weight(index)
            }
            if total > self.itemBudget {
                let distance: (Int) -> CGFloat = { layout.distance(of: $0, toMinY: viewport.minY, maxY: viewport.maxY) }
                let farthest = remaining.filter { !want.contains($0) }.sorted { distance($0) > distance($1) } + remaining.filter { want.contains($0) }.sorted { distance($0) > distance($1) }
                for index in farthest where total > self.itemBudget {
                    evict.append(index)
                    total -= weight(index)
                }
            }
            evict.sort()
        } else if outside.reduce(0, { $0 + weight($1) }) >= self.batchItems {
            evict = outside
        }
        return PanelWindowPlan(visible: visible, want: want, fetch: fetch, evict: evict)
    }

    func batch(_ fetch: [Int], visible: Range<Int>, weights: [Int]) -> [Int] {
        var result: [Int] = []
        var items = 0
        for index in fetch {
            let weight = index < weights.count ? weights[index] : 0
            if !result.isEmpty, !visible.contains(index), items + weight > self.batchItems || result.count >= self.batchGroups {
                break
            }
            result.append(index)
            items += weight
        }
        return result
    }

    static func initialGroups(heights: [CGFloat], weights: [Int], start: Int, startOffset: CGFloat, screen: CGFloat, leadScreens: CGFloat = 2, trailScreens: CGFloat = 0.5, budget: Int = 600) -> [Int] {
        guard start >= 0, start < heights.count, screen > 0 else {
            return []
        }
        var result: [Int] = [start]
        var items = start < weights.count ? weights[start] : 0
        var covered = max(0, heights[start] - startOffset)
        var index = start + 1
        while index < heights.count, covered < screen * (1 + leadScreens), items < budget {
            result.append(index)
            items += index < weights.count ? weights[index] : 0
            covered += heights[index]
            index += 1
        }
        var before: CGFloat = startOffset
        index = start - 1
        while index >= 0, before < screen * trailScreens, items < budget {
            result.append(index)
            items += index < weights.count ? weights[index] : 0
            before += heights[index]
            index -= 1
        }
        return result
    }
}

final class PanelLockedUpdate {
    private let lock = NSRecursiveLock()

    func perform<T>(_ f: () -> T) -> T {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return f()
    }
}

struct PanelWindowFetchGate {
    private(set) var isInFlight: Bool = false
    private(set) var needsReplan: Bool = false

    mutating func begin() -> Bool {
        if self.isInFlight {
            self.needsReplan = true
            return false
        }
        self.isInFlight = true
        self.needsReplan = false
        return true
    }

    mutating func complete() -> Bool {
        self.isInFlight = false
        let replan = self.needsReplan
        self.needsReplan = false
        return replan
    }

    mutating func reset() {
        self.isInFlight = false
        self.needsReplan = false
    }
}

struct PanelWindowSliceState: Equatable {
    var token: Int
    var limit: Int?

    func satisfies(token: Int, want: Int?) -> Bool {
        guard self.token == token else {
            return false
        }
        guard let limit = self.limit else {
            return true
        }
        guard let want else {
            return false
        }
        return limit >= want
    }
}

final class PanelWindowInconsistencies {
    static let shared = PanelWindowInconsistencies()
    private let lock = NSLock()
    private var count = 0

    var value: Int {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.count
    }

    func add() {
        self.lock.lock()
        self.count += 1
        self.lock.unlock()
    }
}

enum PanelWindowContent {
    static func reportInconsistency(_ text: @autoclosure () -> String) {
        PanelWindowInconsistencies.shared.add()
        #if DEBUG
        NSLog("EmojiPanelWindow inconsistent data: %@", text())
        #endif
    }

    static func packId(fromRowIdentifier identifier: String) -> Int64? {
        let prefixes = ["_id_section_", "_id_aemoji_block_"]
        for prefix in prefixes where identifier.hasPrefix(prefix) {
            var rest = identifier.dropFirst(prefix.count)
            if prefix == "_id_section_", let separator = rest.lastIndex(of: "_") {
                rest = rest[rest.startIndex ..< separator]
            }
            return Int64(rest)
        }
        return nil
    }

    static func chunks(total: Int, loaded: Int, size: Int = 1000) -> [(range: Range<Int>, loaded: Range<Int>)] {
        let total = max(0, total)
        let available = min(total, max(0, loaded))
        let size = max(1, size)
        guard total > 0 else {
            return []
        }
        var result: [(range: Range<Int>, loaded: Range<Int>)] = []
        var lower = 0
        while lower < total {
            let upper = min(total, lower + size)
            let loadedLower = min(lower, available)
            let loadedUpper = max(loadedLower, min(upper, available))
            result.append((lower ..< upper, loadedLower ..< loadedUpper))
            lower = upper
        }
        return result
    }

    static func items<T>(_ items: [T], in range: Range<Int>) -> (items: [T], consistent: Bool) {
        let lower = min(max(0, range.lowerBound), items.count)
        let upper = min(max(lower, range.upperBound), items.count)
        return (Array(items[lower ..< upper]), lower == range.lowerBound && upper == range.upperBound)
    }

    static func accepts(incoming: (token: Int, version: Int), current: (token: Int, version: Int)?, packToken: Int?) -> Bool {
        guard let packToken, packToken == incoming.token else {
            return false
        }
        if let current, current.token == incoming.token, current.version > incoming.version {
            return false
        }
        return true
    }

    static func appliesInitial(token: Int, applied: Int) -> Bool {
        return token != 0 && token != applied
    }

    static func sectionContent(packCount: Int, packToken: Int, slice: (token: Int, count: Int, loaded: Int)?) -> (count: Int, loaded: Int) {
        let fresh = slice.map { $0.token == packToken } ?? false
        let count = max(0, fresh ? slice!.count : packCount)
        let loaded = min(count, max(0, slice?.loaded ?? 0))
        return (count, loaded)
    }

}
