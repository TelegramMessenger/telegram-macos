import XCTest
import CoreGraphics
@testable import PanelWindowing

private struct Seeded: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) {
        self.state = seed &+ 0x9E3779B97F4A7C15
    }
    mutating func next() -> UInt64 {
        self.state &+= 0x9E3779B97F4A7C15
        var z = self.state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

private func legacyEntries(count: Int, width: CGFloat, cellWidth: CGFloat, collapsible: Bool, revealed: Bool, statusCap: Bool) -> Int {
    let perline = Int(floor(max(300, width - 20) / cellWidth))
    var optimized = collapsible && !revealed && count > 3 * perline ? 3 * perline - 1 : count
    if statusCap, !revealed {
        optimized = min(count, perline * 5 - 1)
    }
    return optimized + (optimized != count ? 1 : 0)
}

private func legacyHeight(entries: Int, width: CGFloat, cellSize: CGSize, titleHeight: CGFloat?, unlock: Bool) -> CGFloat {
    var height: CGFloat = 0
    if let titleHeight {
        height += titleHeight + (unlock ? 15 : 5)
    }
    let perline: CGFloat = floor(max(300, width - 20) / cellSize.width)
    height += cellSize.height * CGFloat(ceil(CGFloat(entries) / perline))
    if titleHeight != nil {
        height += 7
    }
    return height
}

private func makeLayout(_ heights: [CGFloat], gap: CGFloat = 10, top: CGFloat = 0) -> PanelSkeletonLayout {
    var y = top
    var groups: [(minY: CGFloat, maxY: CGFloat)] = []
    for height in heights {
        groups.append((minY: y, maxY: y + height))
        y += height + gap
    }
    return PanelSkeletonLayout(groups: groups)
}

final class EmojiPanelRowGeometryTests: XCTestCase {
    func testGeometryMatchesTheLegacyRowFormula() {
        var random = Seeded(seed: 11)
        for _ in 0 ..< 4000 {
            let width = CGFloat(Int.random(in: 200 ... 900, using: &random))
            let big = Int.random(in: 0 ... 5, using: &random) == 0
            let cell = big ? CGSize(width: 66, height: 60) : CGSize(width: 40, height: 34)
            let count = Int.random(in: 0 ... 1200, using: &random)
            let collapsible = Bool.random(using: &random)
            let revealed = Bool.random(using: &random)
            let statusCap = Int.random(in: 0 ... 4, using: &random) == 0
            let title: CGFloat? = Bool.random(using: &random) ? 15 : nil
            let unlock = Bool.random(using: &random)
            let perLine = EmojiPanelRowGeometry.perLine(width: width, cellWidth: cell.width)
            XCTAssertEqual(perLine, PanelCellGrid.emojiPerLine(width: width, cellWidth: cell.width))
            let entries = EmojiPanelRowGeometry.entries(count: count, perLine: perLine, collapsible: collapsible, revealed: revealed, statusCap: statusCap)
            let legacy = legacyEntries(count: count, width: width, cellWidth: cell.width, collapsible: collapsible, revealed: revealed, statusCap: statusCap)
            XCTAssertEqual(entries, legacy, "count \(count) width \(width)")
            XCTAssertEqual(EmojiPanelRowGeometry.height(titleHeight: title, hasUnlock: unlock, cellHeight: cell.height, entries: entries, perLine: perLine), legacyHeight(entries: legacy, width: width, cellSize: cell, titleHeight: title, unlock: unlock))
        }
    }

    func testShownCellsPlusMoreCoverTheCount() {
        for count in 0 ..< 300 {
            for perLine in [7, 8, 12, 16] {
                for flags in 0 ..< 8 {
                    let shown = EmojiPanelRowGeometry.shown(count: count, perLine: perLine, collapsible: flags & 1 != 0, revealed: flags & 2 != 0, statusCap: flags & 4 != 0)
                    XCTAssertEqual(shown.cells + shown.more, count)
                    XCTAssertGreaterThanOrEqual(shown.cells, 0)
                }
            }
        }
    }

    func testCollapsedPrefixFollowsTheActualPerLineCount() {
        for perLine in 1 ... 30 {
            for count in 0 ..< 400 {
                let shown = EmojiPanelRowGeometry.shown(count: count, perLine: perLine, collapsible: true, revealed: false, statusCap: false)
                let want = EmojiPanelRowGeometry.wantedPrefix(count: count, perLine: perLine, collapsible: true, revealed: false)
                if shown.more > 0 {
                    XCTAssertEqual(want, shown.cells)
                } else {
                    XCTAssertNil(want)
                }
            }
        }
        XCTAssertEqual(EmojiPanelRowGeometry.wantedPrefix(count: 500, perLine: 20, collapsible: true, revealed: false), 59)
        XCTAssertNil(EmojiPanelRowGeometry.wantedPrefix(count: 500, perLine: 20, collapsible: true, revealed: true))
        XCTAssertNil(EmojiPanelRowGeometry.wantedPrefix(count: 500, perLine: 20, collapsible: false, revealed: false))
    }

    func testChunksMatchTheThousandItemRows() {
        XCTAssertTrue(PanelWindowContent.chunks(total: 0, loaded: 0).isEmpty)
        let chunks = PanelWindowContent.chunks(total: 2500, loaded: 1200)
        XCTAssertEqual(chunks.map(\.range), [0 ..< 1000, 1000 ..< 2000, 2000 ..< 2500])
        XCTAssertEqual(chunks.map(\.loaded), [0 ..< 1000, 1000 ..< 1200, 1200 ..< 1200])
        let unloaded = PanelWindowContent.chunks(total: 40, loaded: 0)
        XCTAssertEqual(unloaded.map(\.range), [0 ..< 40])
        XCTAssertEqual(unloaded.map(\.loaded), [0 ..< 0])
        XCTAssertEqual(PanelWindowContent.chunks(total: 40, loaded: 90).map(\.loaded), [0 ..< 40])
    }

    private func assertChunksSliceSafely(total: Int, items: [Int], file: StaticString = #filePath, line: UInt = #line) {
        let chunks = PanelWindowContent.chunks(total: total, loaded: items.count)
        var expectedLower = 0
        var collected: [Int] = []
        for chunk in chunks {
            XCTAssertEqual(chunk.range.lowerBound, expectedLower, file: file, line: line)
            XCTAssertLessThanOrEqual(chunk.range.count, 1000, file: file, line: line)
            expectedLower = chunk.range.upperBound
            XCTAssertLessThanOrEqual(chunk.loaded.upperBound, items.count, "total \(total) items \(items.count) chunk \(chunk.range)", file: file, line: line)
            XCTAssertLessThanOrEqual(chunk.loaded.lowerBound, items.count, file: file, line: line)
            XCTAssertLessThanOrEqual(chunk.loaded.count, chunk.range.count, file: file, line: line)
            let sliced = PanelWindowContent.items(items, in: chunk.loaded)
            XCTAssertTrue(sliced.consistent, "total \(total) items \(items.count) chunk \(chunk.range)", file: file, line: line)
            collected.append(contentsOf: sliced.items)
        }
        XCTAssertEqual(expectedLower, max(0, total), file: file, line: line)
        XCTAssertEqual(collected, Array(items.prefix(max(0, total))), file: file, line: line)
    }

    func testPlaceholderPackOverAThousandItemsSlicesNothing() {
        assertChunksSliceSafely(total: 2500, items: [])
        assertChunksSliceSafely(total: 1001, items: [])
        assertChunksSliceSafely(total: 1000, items: [])
        let chunks = PanelWindowContent.chunks(total: 2500, loaded: 0)
        XCTAssertEqual(chunks.map(\.loaded), [0 ..< 0, 0 ..< 0, 0 ..< 0])
    }

    func testCollapsedPrefixOfALargePackSlicesSafely() {
        assertChunksSliceSafely(total: 1800, items: Array(0 ..< 47))
        assertChunksSliceSafely(total: 3001, items: Array(0 ..< 1000))
        assertChunksSliceSafely(total: 3001, items: Array(0 ..< 999))
        assertChunksSliceSafely(total: 3001, items: Array(0 ..< 2001))
    }

    func testLoadedBeyondTotalIsCutToTotal() {
        assertChunksSliceSafely(total: 40, items: Array(0 ..< 90))
        assertChunksSliceSafely(total: 1200, items: Array(0 ..< 2600))
        assertChunksSliceSafely(total: 0, items: Array(0 ..< 10))
        assertChunksSliceSafely(total: -3, items: Array(0 ..< 10))
    }

    func testRandomPartialLoadsAcrossThousandChunks() {
        var random = Seeded(seed: 23)
        for _ in 0 ..< 3000 {
            let total = Int.random(in: 0 ... 3600, using: &random)
            let loaded = Int.random(in: 0 ... 4200, using: &random)
            assertChunksSliceSafely(total: total, items: Array(0 ..< loaded))
        }
    }

    func testCountChangeBetweenSkeletonAndItems() {
        var random = Seeded(seed: 31)
        for _ in 0 ..< 3000 {
            let packCount = Int.random(in: 0 ... 2600, using: &random)
            let packToken = Int.random(in: 0 ... 3, using: &random)
            let hasSlice = Bool.random(using: &random)
            let sliceToken = Int.random(in: 0 ... 3, using: &random)
            let sliceCount = Int.random(in: 0 ... 2600, using: &random)
            let sliceLoaded = Bool.random(using: &random) ? sliceCount : Int.random(in: 0 ... 2600, using: &random)
            let slice: (token: Int, count: Int, loaded: Int)? = hasSlice ? (sliceToken, sliceCount, sliceLoaded) : nil
            let resolved = PanelWindowContent.sectionContent(packCount: packCount, packToken: packToken, slice: slice)
            XCTAssertLessThanOrEqual(resolved.loaded, resolved.count)
            XCTAssertEqual(resolved.count, hasSlice && sliceToken == packToken ? sliceCount : packCount)
            let items = Array(Array(0 ..< (hasSlice ? sliceLoaded : 0)).prefix(resolved.loaded))
            assertChunksSliceSafely(total: resolved.count, items: items)
        }
    }

    func testShrunkPackKeepsTheLoadedPrefixInsideTheNewCount() {
        let shrunk = PanelWindowContent.sectionContent(packCount: 1500, packToken: 1, slice: (token: 2, count: 2400, loaded: 2400))
        XCTAssertEqual(shrunk.count, 1500)
        XCTAssertEqual(shrunk.loaded, 1500)
        let grown = PanelWindowContent.sectionContent(packCount: 2400, packToken: 2, slice: (token: 1, count: 900, loaded: 900))
        XCTAssertEqual(grown.count, 2400)
        XCTAssertEqual(grown.loaded, 900)
        assertChunksSliceSafely(total: grown.count, items: Array(0 ..< grown.loaded))
    }

    func testItemsHelperClampsAndReportsInconsistency() {
        let items = Array(0 ..< 10)
        XCTAssertEqual(PanelWindowContent.items(items, in: 2 ..< 5).items, [2, 3, 4])
        XCTAssertTrue(PanelWindowContent.items(items, in: 2 ..< 5).consistent)
        let past = PanelWindowContent.items(items, in: 1000 ..< 1000)
        XCTAssertEqual(past.items, [])
        XCTAssertFalse(past.consistent)
        let overlap = PanelWindowContent.items(items, in: 8 ..< 20)
        XCTAssertEqual(overlap.items, [8, 9])
        XCTAssertFalse(overlap.consistent)
        let before = PanelWindowInconsistencies.shared.value
        PanelWindowContent.reportInconsistency("test")
        XCTAssertEqual(PanelWindowInconsistencies.shared.value, before + 1)
    }

    func testControllerSlicesChunksThroughTheClampedHelper() throws {
        let controller = try String(contentsOfFile: entertainmentSourcesPath + "EmojiesController.swift")
        XCTAssertFalse(controller.contains("section.items[chunk.loaded]"))
        XCTAssertTrue(controller.contains("let sliced = PanelWindowContent.items(section.items, in: chunk.loaded)"))
        XCTAssertTrue(controller.contains("PanelWindowContent.sectionContent(packCount: pack.count, packToken: pack.token, slice:"))
    }

    func testRowIdentifiersMapToPackIds() {
        XCTAssertEqual(PanelWindowContent.packId(fromRowIdentifier: "_id_section_12345_a"), 12345)
        XCTAssertEqual(PanelWindowContent.packId(fromRowIdentifier: "_id_section_12345_aaa"), 12345)
        XCTAssertEqual(PanelWindowContent.packId(fromRowIdentifier: "_id_section_-77_a"), -77)
        XCTAssertEqual(PanelWindowContent.packId(fromRowIdentifier: "_id_aemoji_block_9"), 9)
        XCTAssertNil(PanelWindowContent.packId(fromRowIdentifier: "_id_emoji_block_1"))
        XCTAssertNil(PanelWindowContent.packId(fromRowIdentifier: "search"))
    }
}

final class PanelSkeletonLayoutTests: XCTestCase {
    func testGroupsMatchBruteForce() {
        var random = Seeded(seed: 5)
        for _ in 0 ..< 300 {
            let heights = (0 ..< Int.random(in: 0 ... 60, using: &random)).map { _ in CGFloat(Int.random(in: 20 ... 900, using: &random)) }
            let layout = makeLayout(heights, gap: CGFloat(Int.random(in: 0 ... 12, using: &random)))
            for _ in 0 ..< 20 {
                let a = CGFloat(Int.random(in: -500 ... 30000, using: &random))
                let b = a + CGFloat(Int.random(in: 1 ... 3000, using: &random))
                let range = layout.groups(minY: a, maxY: b)
                let brute = (0 ..< layout.count).filter { layout.maxY[$0] > a && layout.minY[$0] < b }
                XCTAssertEqual(Array(range), brute)
            }
        }
    }
}

final class PanelWindowPlannerTests: XCTestCase {
    private let heights: [CGFloat] = (0 ..< 150).map { CGFloat(80 + ($0 * 37) % 600) }
    private var weights: [Int] {
        return self.heights.map { Int($0 / 34) * 8 }
    }

    func testWantRangeLeadsInTheScrollDirection() {
        let planner = PanelWindowPlanner()
        let down = planner.wantRange(viewport: (1000, 1500), direction: .down, speed: 0)
        XCTAssertEqual(down.minY, 1000 - 750)
        XCTAssertEqual(down.maxY, 1500 + 1500)
        let up = planner.wantRange(viewport: (1000, 1500), direction: .up, speed: 0)
        XCTAssertEqual(up.minY, 1000 - 1500)
        XCTAssertEqual(up.maxY, 1500 + 750)
        let fast = planner.wantRange(viewport: (1000, 1500), direction: .down, speed: 12000)
        XCTAssertEqual(fast.maxY, 1500 + 3000)
    }

    func testFetchesVisibleFirstThenNearest() {
        let layout = makeLayout(self.heights)
        let planner = PanelWindowPlanner(itemBudget: 100000)
        let viewport = (minY: layout.minY[40] + 10, maxY: layout.minY[40] + 530)
        let plan = planner.plan(layout: layout, viewport: viewport, direction: .down, speed: 0, weights: self.weights, loaded: [], inFlight: [], allowEvict: false)
        let visible = Array(plan.visible)
        XCTAssertFalse(visible.isEmpty)
        XCTAssertEqual(Array(plan.fetch.prefix(visible.count)).sorted(), visible)
        var last: CGFloat = 0
        for index in plan.fetch.dropFirst(visible.count) {
            let distance = layout.distance(of: index, toMinY: viewport.minY, maxY: viewport.maxY)
            XCTAssertGreaterThanOrEqual(distance, last)
            last = distance
        }
        XCTAssertEqual(Set(plan.fetch), Set(plan.want))
        XCTAssertTrue(plan.evict.isEmpty)
    }

    func testSkipsLoadedAndInFlight() {
        let layout = makeLayout(self.heights)
        let planner = PanelWindowPlanner(itemBudget: 100000)
        let viewport = (minY: layout.minY[10], maxY: layout.minY[10] + 520)
        let first = planner.plan(layout: layout, viewport: viewport, direction: .down, speed: 0, weights: self.weights, loaded: [], inFlight: [], allowEvict: false)
        let loaded = Set(first.fetch.prefix(3))
        let inFlight = Set(first.fetch.dropFirst(3).prefix(2))
        let second = planner.plan(layout: layout, viewport: viewport, direction: .down, speed: 0, weights: self.weights, loaded: loaded, inFlight: inFlight, allowEvict: false)
        XCTAssertTrue(Set(second.fetch).isDisjoint(with: loaded.union(inFlight)))
        XCTAssertEqual(Set(second.fetch).union(loaded).union(inFlight), Set(first.fetch))
    }

    func testBudgetNeverDropsAVisibleGroup() {
        let layout = makeLayout(Array(repeating: 2000, count: 20))
        let planner = PanelWindowPlanner(itemBudget: 10)
        let viewport = (minY: CGFloat(4000), maxY: CGFloat(4520))
        let weights = Array(repeating: 500, count: 20)
        let plan = planner.plan(layout: layout, viewport: viewport, direction: .down, speed: 0, weights: weights, loaded: [], inFlight: [], allowEvict: true)
        XCTAssertTrue(plan.fetch.contains(2))
        let loaded = Set(0 ..< 20)
        let second = planner.plan(layout: layout, viewport: viewport, direction: .down, speed: 0, weights: weights, loaded: loaded, inFlight: [], allowEvict: true)
        XCTAssertEqual(Array(second.visible), [1, 2])
        XCTAssertTrue(Set(second.evict).isDisjoint(with: Set(second.visible)))
        XCTAssertEqual(second.evict.count, 20 - second.visible.count)
    }

    func testWhileScrollingOnlyFarGroupsAreEvicted() {
        let layout = makeLayout(self.heights)
        let planner = PanelWindowPlanner(itemBudget: 300)
        let loaded = Set(0 ..< layout.count)
        let viewport = (minY: layout.minY[70], maxY: layout.minY[70] + 520)
        let keepMin = viewport.minY - planner.keepScreens * 520
        let keepMax = viewport.maxY + planner.keepScreens * 520
        let scrolling = planner.plan(layout: layout, viewport: viewport, direction: .down, speed: 2800, weights: self.weights, loaded: loaded, inFlight: [], allowEvict: false)
        XCTAssertFalse(scrolling.evict.isEmpty)
        for index in scrolling.evict {
            XCTAssertTrue(layout.maxY[index] <= keepMin || layout.minY[index] >= keepMax)
        }
        let near = Set((0 ..< layout.count).filter { layout.maxY[$0] > keepMin && layout.minY[$0] < keepMax })
        let nearOnly = planner.plan(layout: layout, viewport: viewport, direction: .down, speed: 2800, weights: self.weights, loaded: near, inFlight: [], allowEvict: false)
        XCTAssertTrue(nearOnly.evict.isEmpty)
        let idle = planner.plan(layout: layout, viewport: viewport, direction: .down, speed: 0, weights: self.weights, loaded: loaded, inFlight: [], allowEvict: true)
        XCTAssertFalse(idle.evict.isEmpty)
        XCTAssertTrue(Set(idle.evict).isDisjoint(with: Set(idle.visible)))
    }

    func testHysteresisKeepsGroupsNearTheViewport() {
        let layout = makeLayout(self.heights)
        let planner = PanelWindowPlanner(itemBudget: 1_000_000)
        let viewport = (minY: layout.minY[70], maxY: layout.minY[70] + 520)
        let keepMin = viewport.minY - planner.keepScreens * 520
        let keepMax = viewport.maxY + planner.keepScreens * 520
        let loaded = Set(0 ..< layout.count)
        let plan = planner.plan(layout: layout, viewport: viewport, direction: .down, speed: 0, weights: self.weights, loaded: loaded, inFlight: [], allowEvict: true)
        for index in 0 ..< layout.count {
            let inside = layout.maxY[index] > keepMin && layout.minY[index] < keepMax
            XCTAssertEqual(plan.evict.contains(index), !inside, "group \(index)")
        }
    }

    func testOverBudgetEvictsFarthestFirst() {
        let layout = makeLayout(Array(repeating: 100, count: 40), gap: 0)
        let planner = PanelWindowPlanner(keepScreens: 100, itemBudget: 50)
        let weights = Array(repeating: 10, count: 40)
        let viewport = (minY: CGFloat(1000), maxY: CGFloat(1200))
        let loaded = Set(0 ..< 40)
        let plan = planner.plan(layout: layout, viewport: viewport, direction: .down, speed: 0, weights: weights, loaded: loaded, inFlight: [], allowEvict: true)
        let kept = loaded.subtracting(plan.evict)
        XCTAssertLessThanOrEqual(kept.count * 10, 50)
        XCTAssertTrue(kept.isSuperset(of: Set(plan.visible)))
        let keptDistance = kept.map { layout.distance(of: $0, toMinY: viewport.minY, maxY: viewport.maxY) }.max() ?? 0
        let evictedDistance = plan.evict.map { layout.distance(of: $0, toMinY: viewport.minY, maxY: viewport.maxY) }.min() ?? .infinity
        XCTAssertLessThanOrEqual(keptDistance, evictedDistance)
    }

    func testBatchesStartWithVisibleGroupsAndStayBounded() {
        let planner = PanelWindowPlanner()
        let weights = Array(repeating: 150, count: 40)
        let batch = planner.batch(Array(0 ..< 40), visible: 0 ..< 4, weights: weights)
        XCTAssertEqual(Array(batch.prefix(4)), [0, 1, 2, 3])
        XCTAssertEqual(batch.count, 4)
        let small = planner.batch(Array(10 ..< 40), visible: 0 ..< 0, weights: Array(repeating: 20, count: 40))
        XCTAssertEqual(small.count, planner.batchGroups)
        XCTAssertEqual(planner.batch([5], visible: 0 ..< 0, weights: Array(repeating: 5000, count: 10)), [5])
    }

    func testInitialGroupsCoverTheFirstScreensAroundTheAnchor() {
        let heights: [CGFloat] = Array(repeating: 200, count: 50)
        let weights = Array(repeating: 40, count: 50)
        let top = PanelWindowPlanner.initialGroups(heights: heights, weights: weights, start: 0, startOffset: 0, screen: 520)
        XCTAssertEqual(top.first, 0)
        XCTAssertGreaterThanOrEqual(CGFloat(top.count) * 200, 520 * 3)
        let middle = PanelWindowPlanner.initialGroups(heights: heights, weights: weights, start: 20, startOffset: 50, screen: 520)
        XCTAssertEqual(middle.first, 20)
        XCTAssertTrue(middle.contains(19))
        XCTAssertTrue(middle.contains(23))
        XCTAssertTrue(PanelWindowPlanner.initialGroups(heights: heights, weights: weights, start: 60, startOffset: 0, screen: 520).isEmpty)
        let budgeted = PanelWindowPlanner.initialGroups(heights: heights, weights: Array(repeating: 500, count: 50), start: 0, startOffset: 0, screen: 520)
        XCTAssertEqual(budgeted.count, 2)
    }

    func testScrollSimulationShowsNoPlaceholderFrames() {
        for (speed, latencyFrames) in [(900.0, 2), (1200.0, 3), (2800.0, 6), (-2000.0, 6), (2800.0, 12)] {
            let layout = makeLayout(self.heights)
            let weights = self.weights
            let planner = PanelWindowPlanner()
            let screen: CGFloat = 520
            var offset: CGFloat = speed > 0 ? layout.minY[5] : layout.minY[120]
            var loaded = Set(PanelWindowPlanner.initialGroups(heights: self.heights, weights: weights, start: speed > 0 ? 5 : 120, startOffset: 0, screen: screen))
            var gate = PanelWindowFetchGate()
            var inFlight: (batch: [Int], due: Int)?
            var placeholderFrames = 0
            var maxLoaded = 0
            let direction: PanelScrollDirection = speed > 0 ? .down : .up
            for frame in 0 ..< 600 {
                offset += CGFloat(speed / 120)
                let viewport = (minY: offset, maxY: offset + screen)
                if let current = inFlight, current.due <= frame {
                    loaded.formUnion(current.batch)
                    inFlight = nil
                    _ = gate.complete()
                }
                let plan = planner.plan(layout: layout, viewport: viewport, direction: direction, speed: CGFloat(abs(speed)), weights: weights, loaded: loaded, inFlight: Set(inFlight?.batch ?? []), allowEvict: false)
                loaded.subtract(plan.evict)
                maxLoaded = max(maxLoaded, loaded.reduce(0) { $0 + weights[$1] })
                if !plan.fetch.isEmpty, gate.begin() {
                    inFlight = (planner.batch(plan.fetch, visible: plan.visible, weights: weights), frame + latencyFrames)
                }
                if plan.visible.contains(where: { !loaded.contains($0) }) {
                    placeholderFrames += 1
                }
            }
            XCTAssertEqual(placeholderFrames, 0, "speed \(speed) latency \(latencyFrames)")
            XCTAssertLessThan(maxLoaded, 4000, "speed \(speed)")
        }
    }

    func testFarJumpFillsWithinOneFetch() {
        let layout = makeLayout(self.heights)
        let planner = PanelWindowPlanner()
        let viewport = (minY: layout.minY[130], maxY: layout.minY[130] + 520)
        let plan = planner.plan(layout: layout, viewport: viewport, direction: .none, speed: 0, weights: self.weights, loaded: Set(0 ..< 10), inFlight: [], allowEvict: false)
        let batch = planner.batch(plan.fetch, visible: plan.visible, weights: self.weights)
        XCTAssertTrue(Set(batch).isSuperset(of: Set(plan.visible)))
    }
}

final class PanelWindowFetchGateTests: XCTestCase {
    func testOneTransactionInFlightAndLatestWins() {
        var gate = PanelWindowFetchGate()
        XCTAssertTrue(gate.begin())
        XCTAssertFalse(gate.begin())
        XCTAssertFalse(gate.begin())
        XCTAssertTrue(gate.needsReplan)
        XCTAssertTrue(gate.complete())
        XCTAssertFalse(gate.isInFlight)
        XCTAssertTrue(gate.begin())
        XCTAssertFalse(gate.complete())
        gate.reset()
        XCTAssertTrue(gate.begin())
    }

    func testSliceStateInvalidation() {
        let full = PanelWindowSliceState(token: 1, limit: nil)
        XCTAssertTrue(full.satisfies(token: 1, want: nil))
        XCTAssertTrue(full.satisfies(token: 1, want: 48))
        XCTAssertFalse(full.satisfies(token: 2, want: nil))
        let prefix = PanelWindowSliceState(token: 1, limit: 48)
        XCTAssertTrue(prefix.satisfies(token: 1, want: 48))
        XCTAssertFalse(prefix.satisfies(token: 1, want: nil))
        XCTAssertFalse(prefix.satisfies(token: 1, want: 60))
    }
}

final class WindowedPanelSourceGuardTests: XCTestCase {
    private func source(_ name: String) throws -> String {
        return try String(contentsOfFile: entertainmentSourcesPath + name)
    }

    private func slice(_ text: String, from: String, to: String) -> String? {
        guard let start = text.range(of: from), let end = text.range(of: to, range: start.upperBound ..< text.endIndex) else {
            return nil
        }
        return String(text[start.lowerBound ..< end.lowerBound])
    }

    func testFlagIsOffByDefaultAndReadOncePerController() throws {
        let planner = try source("PanelWindowPlanner.swift")
        XCTAssertTrue(planner.contains("static let defaultsKey = \"EntertainmentWindowedPanels\""))
        XCTAssertTrue(planner.contains("guard defaults.object(forKey: defaultsKey) != nil else {\n            return false"))
        let controller = try source("EmojiesController.swift")
        XCTAssertTrue(controller.contains("let windowed = EntertainmentWindowedPanels.isEnabled && EmojiPanelWindowData.supports(mode)"))
        XCTAssertTrue(controller.contains("self.dataLifecycle = windowed ? EmojiesDataLifecycle(timeout: EntertainmentWindowedPanels.releaseGrace) : EmojiesDataLifecycle()"))
    }

    func testWindowedPathReadsNoFullSet() throws {
        let store = try source("EmojiPanelWindowStore.swift")
        XCTAssertFalse(store.contains("itemCollectionsView("))
        XCTAssertFalse(store.contains("diceCache"))
        XCTAssertTrue(store.contains(".itemCollectionInfos(namespaces: [namespace])"))
        XCTAssertTrue(store.contains("transaction.getItemCollectionItems(collectionId: ref.id)"))
        let controller = try source("EmojiesController.swift")
        let windowed = try XCTUnwrap(slice(controller, from: "        if windowed {\n            let orderedTags = self.orderedTags", to: "let releaseData: () -> Void"))
        XCTAssertFalse(windowed.contains("diceCache"))
        XCTAssertFalse(windowed.contains("itemCollectionsView"))
        XCTAssertTrue(windowed.contains("let featured = makeFeatured() |> map { EmojiPanelWindowData.featuredSummaries($0) }"))
        XCTAssertTrue(windowed.contains("recentResolver.resolve("))
        XCTAssertTrue(windowed.contains("EmojiPanelWindowData.searchInstalled("))
    }

    func testModesCoveredByTheWindow() throws {
        let store = try source("EmojiPanelWindowStore.swift")
        XCTAssertTrue(store.contains("case .emoji, .stories, .status, .reactions, .quickReaction, .defaultTags, .selectAvatar, .forumTopic, .channelReactions, .channelStatus:\n            return true\n        case .backgroundIcon, .messageEffects:\n            return false"))
    }

    func testRowHeightComesFromTheCountNotTheLoadedItems() throws {
        let row = try source("EmojiesSectionRowItem.swift")
        let windowed = try XCTUnwrap(slice(row, from: "if let totalCount = self.totalCount {", to: "var optimized = "))
        XCTAssertTrue(windowed.contains("EmojiPanelRowGeometry.shown(count: totalCount, perLine: perline"))
        XCTAssertTrue(windowed.contains("mapped.append(.placeholder("))
        XCTAssertFalse(windowed.contains("_items.count >"))
        XCTAssertTrue(row.contains("self.isPremium = (hasPremium ?? items.contains(where: { $0.file.isPremiumEmoji }))"))
    }

    func testFeaturedAddReadsTheWholePackFirst() throws {
        let controller = try source("EmojiesController.swift")
        let install = try XCTUnwrap(slice(controller, from: "}, installPack: { info, items in", to: "}, clearRecent: {"))
        let full = try XCTUnwrap(install.range(of: "EmojiPanelWindowData.fullItems(postbox: context.account.postbox, id: info.id, minimum: minimum)"))
        let add = try XCTUnwrap(install.range(of: "addStickerPackInteractively(info: info, items: full)"))
        XCTAssertTrue(full.lowerBound < add.lowerBound)
        XCTAssertTrue(install.contains("guard let full else {\n                        return .single(nil)"))
        let store = try source("EmojiPanelWindowStore.swift")
        let fullItems = try XCTUnwrap(slice(store, from: "static func fullItems(", to: "static func searchInstalled("))
        XCTAssertTrue(fullItems.contains("return nil"))
        XCTAssertFalse(fullItems.contains("fallback"))
    }

    func testSaveVisibleOnlyForGeometryChangesOutsideAnimatedScrolls() throws {
        let controller = try source("EmojiesController.swift")
        XCTAssertTrue(controller.contains("if values.keepsVisible, let tableView = self?.genericView.tableView, emojiPanelTransitionMovesRows(sections, in: tableView) {\n                if !tableView.clipView.isAnimateScrolling {\n                    sections = sections.withUpdatedState(.saveVisible(.upper, false))\n                } else {\n                    retarget = self?.activeJumpTarget"))
        XCTAssertTrue(controller.contains("let keepsVisible = windowed && !onMain && !restoring && !searching && !wasSearching"))
    }
}


final class PanelWindowReviewFixTests: XCTestCase {
    func testInitialSlicesApplyOnceAndNeverOverwriteNewerData() {
        struct Slice: Equatable {
            let token: Int
            let version: Int
            let items: Int
        }
        var slices: [Int: Slice] = [:]
        var applied = 0
        let packToken = 7
        func merge(_ incoming: [Int: Slice]) {
            for (id, slice) in incoming {
                let current = slices[id].map { (token: $0.token, version: $0.version) }
                if PanelWindowContent.accepts(incoming: (slice.token, slice.version), current: current, packToken: packToken) {
                    slices[id] = slice
                }
            }
        }
        let initialToken = 41
        let initial: [Int: Slice] = [1: Slice(token: packToken, version: 10, items: 47), 2: Slice(token: packToken, version: 11, items: 30)]
        for emission in 0 ..< 20 {
            if PanelWindowContent.appliesInitial(token: initialToken, applied: applied) {
                applied = initialToken
                merge(initial)
            }
            if emission == 2 {
                merge([1: Slice(token: packToken, version: 50, items: 400)])
            }
            if emission == 3 {
                slices.removeValue(forKey: 2)
            }
        }
        XCTAssertEqual(slices[1]?.items, 400)
        XCTAssertNil(slices[2])
        XCTAssertFalse(PanelWindowContent.appliesInitial(token: 0, applied: 0))
    }

    func testOlderOrStaleSlicesAreRejected() {
        XCTAssertFalse(PanelWindowContent.accepts(incoming: (1, 5), current: (1, 9), packToken: 1))
        XCTAssertTrue(PanelWindowContent.accepts(incoming: (1, 12), current: (1, 9), packToken: 1))
        XCTAssertFalse(PanelWindowContent.accepts(incoming: (1, 12), current: nil, packToken: 2))
        XCTAssertFalse(PanelWindowContent.accepts(incoming: (1, 12), current: nil, packToken: nil))
        XCTAssertTrue(PanelWindowContent.accepts(incoming: (2, 3), current: (1, 9), packToken: 2))
    }

    func testStaleSlicesCountTowardsTheBudgetAndAreEvicted() {
        let layout = makeLayout(Array(repeating: 300, count: 60), gap: 0)
        let planner = PanelWindowPlanner(itemBudget: 200)
        let weights = Array(repeating: 50, count: 60)
        let viewport = (minY: CGFloat(9000), maxY: CGFloat(9520))
        let present = Set(0 ..< 60)
        let plan = planner.plan(layout: layout, viewport: viewport, direction: .down, speed: 0, weights: weights, loaded: [], present: present, inFlight: [], allowEvict: true)
        XCTAssertFalse(plan.evict.isEmpty)
        XCTAssertTrue(Set(plan.evict).isDisjoint(with: Set(plan.visible)))
        let kept = present.subtracting(plan.evict)
        XCTAssertLessThanOrEqual(kept.subtracting(Set(plan.visible)).count * 50, 200)
        let fetch = planner.plan(layout: layout, viewport: viewport, direction: .down, speed: 0, weights: weights, loaded: [], present: present, inFlight: [], allowEvict: false).fetch
        XCTAssertTrue(Set(fetch).isSuperset(of: Set(plan.visible)))
        XCTAssertLessThanOrEqual(fetch.count, plan.visible.count + 1)
    }

    func testLockedUpdatePublishesTheLastValue() {
        let writer = PanelLockedUpdate()
        let storage = NSLock()
        var value = 0
        var published = 0
        let group = DispatchGroup()
        for _ in 0 ..< 8 {
            group.enter()
            DispatchQueue.global().async {
                for _ in 0 ..< 2000 {
                    writer.perform {
                        storage.lock()
                        value += 1
                        let next = value
                        storage.unlock()
                        published = next
                    }
                }
                group.leave()
            }
        }
        group.wait()
        XCTAssertEqual(published, value)
        XCTAssertEqual(value, 16000)
    }

    func testSearchTokensCoverEveryKeyTheLegacyMatcherAccepts() {
        let keys = ["😀", "❤️", "❤", "👍", "👍🏻", "👍🏿", "❤️‍🔥", "🏳️‍🌈", "☺️", "☺", "✌🏽", "✌️", "👨‍👩‍👧", "🫶🏼", "⭐️", "⭐", "🧑🏽‍💻", "🧑‍💻", "🤷‍♂️", "🤷🏽‍♂️", "👩‍❤️‍👨", "🙂‍↔️", "🇺🇦", "1️⃣", "🏃🏻‍♀️", "🏃‍♀️", "😶‍🌫️", "👁️‍🗨️", "🕵🏾‍♂️", "smile"]
        var queries = keys
        for key in keys {
            queries.append(PanelEmojiSearchIndex.normalized(key))
        }
        for query in queries {
            let index = PanelEmojiSearchIndex([query])
            let tokens = Set(PanelEmojiSearchIndex.searchTokens([query]))
            for key in keys where index.contains(key) {
                XCTAssertTrue(tokens.contains(key), "query \(query.unicodeScalars.map { String($0.value, radix: 16) }) misses key \(key.unicodeScalars.map { String($0.value, radix: 16) })")
            }
        }
    }

    func testSearchTokensStayBounded() {
        let values = ["👨‍👩‍👧‍👦", "😀", "❤️", "🧑🏽‍💻", "🏳️‍🌈", "🤷🏽‍♂️"]
        let tokens = PanelEmojiSearchIndex.searchTokens(values)
        XCTAssertLessThan(tokens.count, 600)
        XCTAssertEqual(Set(tokens).count, tokens.count)
    }

    func testStoreQueuesJumpsAndSkipsIdlePlans() throws {
        let store = try String(contentsOfFile: entertainmentSourcesPath + "EmojiPanelWindowStore.swift")
        XCTAssertTrue(store.contains("if self.gate.isInFlight {\n            self.pendingTarget = rect"))
        XCTAssertTrue(store.contains("if let target = self.pendingTarget {\n            self.pendingTarget = nil\n            self.replan(target: target)"))
        XCTAssertTrue(store.contains("waiter.timer.set((Signal<Void, NoError>.complete() |> delay(self.jumpWait, queue: Queue.mainQueue()))"))
        XCTAssertTrue(store.contains("var jumpWait: Double = 0.05"))
        XCTAssertTrue(store.contains("abs(last.minY - viewport.minY) < viewport.height * 0.1"))
        XCTAssertTrue(store.contains("func initialFetch(_ refs: [EmojiPanelWindowRef], timeout: Double) -> Signal<[EmojiPanelFetchedSlice], NoError> {\n        return Signal { [weak self] subscriber in\n            guard let self, !refs.isEmpty, self.gate.begin() else {"))
        XCTAssertTrue(store.contains("transaction.searchItemCollection(namespace: namespace, query: .any(tokens))"))
        XCTAssertFalse(store.contains("getCollectionsItems"))
        let search = try XCTUnwrap(store.range(of: "static func searchInstalled("))
        let searchBody = String(store[search.lowerBound...].prefix(2500))
        XCTAssertFalse(searchBody.contains("transaction.getItemCollectionItems("))
        let controller = try String(contentsOfFile: entertainmentSourcesPath + "EmojiesController.swift")
        XCTAssertTrue(controller.contains("initial = store.initialFetch(refs, timeout: 0.3)"))
        XCTAssertTrue(controller.contains("if PanelWindowContent.appliesInitial(token: initial.token, applied: content.appliedInitial) {"))
        XCTAssertTrue(controller.contains("content.dropStaleSlices()"))
        XCTAssertTrue(controller.contains("cached.values == values, cached.version == lookup.version"))
        XCTAssertTrue(controller.contains("let slice = content.slices[pack.id].flatMap { $0.token == pack.token ? $0 : nil }"))
        XCTAssertTrue(controller.contains("genericView.tableWidthChanged = { [weak self] in"))
    }

    func testRecentResolutionIsCachedAndScansLazily() throws {
        let store = try String(contentsOfFile: entertainmentSourcesPath + "EmojiPanelWindowStore.swift")
        let resolver = try XCTUnwrap(store.range(of: "final class EmojiPanelRecentResolver {"))
        let body = String(store[resolver.lowerBound...].prefix(6000))
        XCTAssertTrue(body.contains("if pending.isEmpty {\n            return .single(cached)"))
        XCTAssertTrue(body.contains("return .single(merged) |> then(.complete() |> delay(lazyDelay, queue: Queue.concurrentDefaultQueue())) |> then(full)"))
        let fast = try XCTUnwrap(body.range(of: "let fast = postbox.transaction"))
        let full = try XCTUnwrap(body.range(of: "let full = postbox.transaction"))
        XCTAssertFalse(String(body[fast.lowerBound ..< full.lowerBound]).contains("getItemCollectionItems"))
    }

    func testRowWantsTheCellsItShowsAtItsWidth() throws {
        let row = try String(contentsOfFile: entertainmentSourcesPath + "EmojiesSectionRowItem.swift")
        XCTAssertTrue(row.contains("self.windowRef = self.windowBase.map { $0.withWant($0.prefixable && collapsed ? shown.cells : nil) }"))
        XCTAssertTrue(row.contains("private static var images: [String: CGImage] = [:]"))
        XCTAssertTrue(row.contains("let color = theme.colors.grayIcon"))
        XCTAssertFalse(row.contains("NSColor(0x748391)"))
        XCTAssertTrue(row.contains("label: \"\\(title), \\(placeholders.count) \\(strings().voiceOverCommonEmoji)\""))
    }
}
