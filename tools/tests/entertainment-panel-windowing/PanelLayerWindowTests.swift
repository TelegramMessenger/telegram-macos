import XCTest
import CoreGraphics
@testable import PanelWindowing

private struct SeededGenerator: RandomNumberGenerator {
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

private func bruteLines(_ grid: PanelCellGrid, minY: CGFloat, maxY: CGFloat) -> [Int] {
    guard maxY > minY else {
        return []
    }
    var result: [Int] = []
    for line in 0 ..< grid.lineCount {
        let top = grid.originY + CGFloat(line) * grid.lineHeight
        if top + grid.lineHeight + grid.overhang > minY && top - grid.overhang < maxY {
            result.append(line)
        }
    }
    return result
}

private func bruteCells(_ grid: PanelCellGrid, minY: CGFloat, maxY: CGFloat) -> [Int] {
    let lines = Set(bruteLines(grid, minY: minY, maxY: maxY))
    return (0 ..< grid.count).filter { lines.contains(grid.line(ofCell: $0)) }
}

private func emojiRects(width: CGFloat, cellSize: CGSize, count: Int, selected: Set<Int>) -> [CGRect] {
    let perline = PanelCellGrid.emojiPerLine(width: width, cellWidth: cellSize.width)
    var point = CGPoint(x: 10, y: 0)
    var rects: [CGRect] = []
    for index in 0 ..< count {
        let inset = selected.contains(index) ? CGPoint(x: 8, y: 5) : CGPoint(x: 2, y: 2)
        rects.append(CGRect(origin: point, size: cellSize).insetBy(dx: inset.x, dy: inset.y))
        point.x += cellSize.width
        if rects.count % perline == 0 {
            point.y += cellSize.height
            point.x = 10
        }
    }
    return rects
}

private func stickerSlots(width: CGFloat, hasName: Bool, featured: Bool, slotCount: Int) -> [CGPoint] {
    let width = max(width, 350)
    let size = CGSize(width: 60, height: 60)
    var point = CGPoint(x: 5, y: !hasName ? 5 : !featured ? 35 : 55)
    var slots: [CGPoint] = []
    for _ in 0 ..< slotCount {
        slots.append(point)
        point.x += size.width + 10
        if point.x + size.width >= width {
            point.y += size.height + 5
            point.x = 5
        }
    }
    return slots
}

private func rangeSet(_ range: Range<Int>) -> Set<Int> {
    return Set(range)
}

final class PanelLayerWindowTests: XCTestCase {
    func testLinesMatchBruteForce() {
        var rng = SeededGenerator(seed: 1)
        for _ in 0 ..< 4000 {
            let grid = PanelCellGrid(
                originY: CGFloat(Int.random(in: 0 ... 60, using: &rng)),
                lineHeight: CGFloat(Int.random(in: 20 ... 70, using: &rng)),
                perLine: Int.random(in: 1 ... 12, using: &rng),
                count: Int.random(in: 0 ... 400, using: &rng),
                leadingSlots: Int.random(in: 0 ... 1, using: &rng),
                overhang: CGFloat(Int.random(in: 0 ... 30, using: &rng))
            )
            let total = grid.originY + CGFloat(grid.lineCount) * grid.lineHeight
            let minY = CGFloat.random(in: -600 ... total + 600, using: &rng)
            let maxY = minY + CGFloat.random(in: -10 ... 700, using: &rng)
            let lines = grid.lines(minY: minY, maxY: maxY)
            XCTAssertEqual(Array(lines), bruteLines(grid, minY: minY, maxY: maxY), "\(grid) \(minY) \(maxY)")
            XCTAssertEqual(Array(grid.cells(minY: minY, maxY: maxY)), bruteCells(grid, minY: minY, maxY: maxY), "\(grid) \(minY) \(maxY)")
        }
    }

    func testDegenerateGrids() {
        let empty = PanelCellGrid(originY: 0, lineHeight: 34, perLine: 8, count: 0)
        XCTAssertEqual(empty.lineCount, 0)
        XCTAssertTrue(empty.cells(minY: -1000, maxY: 1000).isEmpty)
        let zeroPerLine = PanelCellGrid(originY: 0, lineHeight: 0, perLine: 0, count: 5)
        XCTAssertEqual(zeroPerLine.perLine, 1)
        XCTAssertEqual(zeroPerLine.cells(minY: -1, maxY: 1_000_000), 0 ..< 5)
        let grid = PanelCellGrid(originY: 0, lineHeight: 34, perLine: 8, count: 20)
        XCTAssertTrue(grid.cells(minY: 100, maxY: 100).isEmpty)
        XCTAssertTrue(grid.cells(minY: .infinity, maxY: .infinity).isEmpty)
        XCTAssertTrue(grid.cells(minY: -.infinity, maxY: 10).isEmpty)
        XCTAssertEqual(grid.cells(minY: -10_000, maxY: 10_000), 0 ..< 20)
        let leading = PanelCellGrid(originY: 0, lineHeight: 65, perLine: 5, count: 9, leadingSlots: 1)
        XCTAssertEqual(leading.lineCount, 2)
        XCTAssertEqual(leading.line(ofCell: 3), 0)
        XCTAssertEqual(leading.line(ofCell: 4), 1)
        XCTAssertEqual(leading.cells(minY: 0, maxY: 10), 0 ..< 4)
    }

    func testEmojiRowCellsNeverMissAVisibleRect() {
        var rng = SeededGenerator(seed: 2)
        for _ in 0 ..< 600 {
            let isBig = Bool.random(using: &rng)
            let cellSize = isBig ? CGSize(width: 66, height: 60) : CGSize(width: 40, height: 34)
            let width = CGFloat(Int.random(in: 200 ... 900, using: &rng))
            let count = Int.random(in: 0 ... 1000, using: &rng)
            var selected = Set<Int>()
            for _ in 0 ..< Int.random(in: 0 ... 10, using: &rng) where count > 0 {
                selected.insert(Int.random(in: 0 ..< count, using: &rng))
            }
            let rects = emojiRects(width: width, cellSize: cellSize, count: count, selected: selected)
            let grid = PanelCellGrid.emojiRow(width: width, cellSize: cellSize, count: count)
            let height = (rects.last?.maxY ?? 0) + 40
            for _ in 0 ..< 20 {
                let minY = CGFloat.random(in: -400 ... height, using: &rng)
                let maxY = minY + CGFloat.random(in: 1 ... 600, using: &rng)
                let computed = rangeSet(grid.cells(minY: minY, maxY: maxY))
                for (index, rect) in rects.enumerated() {
                    let selection = CGRect(x: rect.minX - 4.5, y: rect.minY - 4.5, width: 34, height: 33)
                    let extent = selected.contains(index) ? rect.union(selection) : rect
                    if extent.maxY > minY && extent.minY < maxY {
                        XCTAssertTrue(computed.contains(index), "missed visible emoji \(index) width \(width) big \(isBig)")
                    }
                    if computed.contains(index) {
                        XCTAssertTrue(rect.maxY > minY - cellSize.height - grid.overhang && rect.minY < maxY + cellSize.height + grid.overhang, "over-included emoji \(index)")
                    }
                }
            }
        }
    }

    func testStickerSlotsNeverMissAVisibleRect() {
        var rng = SeededGenerator(seed: 3)
        for _ in 0 ..< 600 {
            let width = CGFloat(Int.random(in: 200 ... 900, using: &rng))
            let hasName = Bool.random(using: &rng)
            let featured = hasName && Bool.random(using: &rng)
            let files = Int.random(in: 0 ... 200, using: &rng)
            let addTile = Int.random(in: 0 ... 2, using: &rng)
            var slots = stickerSlots(width: width, hasName: hasName, featured: featured, slotCount: files + (addTile == 0 ? 0 : 1))
            let allSlots = slots
            if addTile == 1, !slots.isEmpty {
                slots.removeFirst()
            } else if addTile == 2, !slots.isEmpty {
                slots.removeLast()
            }
            var rects: [CGRect] = []
            for slot in slots.prefix(files) {
                let fitted = CGSize(width: CGFloat(Int.random(in: 20 ... 60, using: &rng)), height: CGFloat(Int.random(in: 1 ... 60, using: &rng)))
                let origin = CGPoint(x: slot.x + (60 - fitted.width) / 2, y: slot.y + (60 - fitted.height) / 2)
                rects.append(CGRect(origin: origin, size: CGSize(width: 60, height: 60)))
            }
            let grid = PanelCellGrid.slotRow(slots: allSlots, lineHeight: 65, cellHeight: 60, leadingSlots: addTile == 1 ? 1 : 0, count: rects.count)
            let height = (rects.map { $0.maxY }.max() ?? 0) + 40
            for _ in 0 ..< 20 {
                let minY = CGFloat.random(in: -400 ... height, using: &rng)
                let maxY = minY + CGFloat.random(in: 1 ... 600, using: &rng)
                let computed = rangeSet(grid.cells(minY: minY, maxY: maxY))
                for (index, rect) in rects.enumerated() where rect.maxY > minY && rect.minY < maxY {
                    XCTAssertTrue(computed.contains(index), "missed visible sticker \(index) width \(width) tile \(addTile)")
                }
            }
        }
    }

    func testPlanNesting() {
        var rng = SeededGenerator(seed: 4)
        let policy = PanelLayerWindowPolicy()
        for _ in 0 ..< 3000 {
            let grid = PanelCellGrid(originY: 0, lineHeight: 34, perLine: Int.random(in: 1 ... 12, using: &rng), count: Int.random(in: 0 ... 1500, using: &rng), overhang: 8)
            let minY = CGFloat.random(in: -2000 ... 8000, using: &rng)
            let viewport = PanelLayerViewport(minY: minY, maxY: minY + CGFloat.random(in: 0 ... 900, using: &rng))
            for direction in [PanelScrollDirection.none, .down, .up] {
                let plan = policy.plan(grid: grid, viewport: viewport, direction: direction)
                XCTAssertTrue(plan.create.coversCells(plan.visible))
                XCTAssertTrue(plan.keep.coversCells(plan.create))
            }
        }
    }

    func testPlanLeadsInScrollDirection() {
        let grid = PanelCellGrid(originY: 0, lineHeight: 34, perLine: 8, count: 4000, overhang: 8)
        let policy = PanelLayerWindowPolicy(leadScreens: 1, trailScreens: 0.25, idleScreens: 0.5, slackScreens: 0.5)
        let viewport = PanelLayerViewport(minY: 10_000, maxY: 10_520)
        let down = policy.plan(grid: grid, viewport: viewport, direction: .down)
        let up = policy.plan(grid: grid, viewport: viewport, direction: .up)
        let idle = policy.plan(grid: grid, viewport: viewport, direction: .none)
        XCTAssertTrue(down.create.coversCells(grid.cells(minY: 10_520, maxY: 11_040)))
        XCTAssertFalse(down.create.coversCells(grid.cells(minY: 9_700, maxY: 10_000)))
        XCTAssertTrue(up.create.coversCells(grid.cells(minY: 9_480, maxY: 10_000)))
        XCTAssertFalse(up.create.coversCells(grid.cells(minY: 10_520, maxY: 10_840)))
        XCTAssertLessThanOrEqual(abs(down.create.count - up.create.count), 8)
        XCTAssertEqual(idle.create.count, grid.cells(minY: 9_740, maxY: 10_780).count)
        XCTAssertEqual(idle.visible, grid.cells(minY: 10_000, maxY: 10_520))
        let lines = (down.create.count + 7) / 8
        XCTAssertLessThanOrEqual(lines, Int(ceil((520.0 * 2.25 + 16) / 34.0)) + 2)
    }

    func testDirectionNeedsTravelBeyondThreshold() {
        var state = PanelLayerWindowState()
        XCTAssertEqual(state.observe(offset: 100, threshold: 50), .none)
        XCTAssertEqual(state.observe(offset: 120, threshold: 50), .none)
        XCTAssertEqual(state.observe(offset: 160, threshold: 50), .down)
        XCTAssertEqual(state.observe(offset: 140, threshold: 50), .down)
        XCTAssertEqual(state.observe(offset: 165, threshold: 50), .down)
        XCTAssertEqual(state.observe(offset: 120, threshold: 50), .down)
        XCTAssertEqual(state.observe(offset: 110, threshold: 50), .up)
        XCTAssertEqual(state.observe(offset: 150, threshold: 50), .up)
        XCTAssertEqual(state.observe(offset: 170, threshold: 50), .down)
    }

    func testDecisions() {
        var state = PanelLayerWindowState()
        let first = PanelLayerWindowPlan(visible: 10 ..< 20, create: 5 ..< 30, keep: 0 ..< 40)
        XCTAssertEqual(state.decide(first), .applyNow)
        state.didApply(first)
        XCTAssertEqual(state.decide(first), .none)
        let covered = PanelLayerWindowPlan(visible: 12 ..< 22, create: 7 ..< 32, keep: 2 ..< 42)
        XCTAssertEqual(state.decide(covered), .schedule)
        XCTAssertEqual(state.decide(covered), .none)
        XCTAssertTrue(state.flushScheduled)
        state.didFlush()
        XCTAssertTrue(state.needsApply(covered))
        state.didApply(covered)
        XCTAssertFalse(state.needsApply(covered))
        let uncovered = PanelLayerWindowPlan(visible: 30 ..< 40, create: 25 ..< 50, keep: 20 ..< 60)
        XCTAssertEqual(state.decide(uncovered), .applyNow)
        state.didApply(uncovered)
        let empty = PanelLayerWindowPlan(visible: 0 ..< 0, create: 0 ..< 0, keep: 0 ..< 0)
        XCTAssertEqual(state.decide(empty), .schedule)
        state.didFlush()
        state.reset()
        XCTAssertEqual(state.decide(uncovered), .applyNow)
    }

    private struct Simulation {
        var grid: PanelCellGrid
        var policy: PanelLayerWindowPolicy
        var screen: CGFloat
        var state = PanelLayerWindowState()
        var live = Set<Int>()
        var created = 0
        var released = 0
        var maxLive = 0
        var uncoveredFrames = 0
        var flushPending = false

        init(grid: PanelCellGrid, policy: PanelLayerWindowPolicy, screen: CGFloat) {
            self.grid = grid
            self.policy = policy
            self.screen = screen
        }

        mutating func apply(_ plan: PanelLayerWindowPlan) {
            for index in self.live where !plan.keep.contains(index) {
                self.live.remove(index)
                self.released += 1
            }
            for index in plan.create where !self.live.contains(index) {
                self.live.insert(index)
                self.created += 1
            }
            self.state.didApply(plan)
            self.maxLive = max(self.maxLive, self.live.count)
        }

        func plan(offset: CGFloat) -> PanelLayerWindowPlan {
            return self.policy.plan(grid: self.grid, viewport: PanelLayerViewport(minY: offset, maxY: offset + self.screen), direction: self.state.direction)
        }

        mutating func frame(offset: CGFloat) {
            _ = self.state.observe(offset: offset, threshold: self.screen * 0.1)
            let plan = self.plan(offset: offset)
            switch self.state.decide(plan) {
            case .applyNow:
                self.apply(plan)
            case .schedule:
                self.flushPending = true
            case .none:
                break
            }
            if !rangeSet(plan.visible).isSubset(of: self.live) {
                self.uncoveredFrames += 1
            }
            if self.flushPending {
                self.flushPending = false
                self.state.didFlush()
                if self.state.needsApply(plan) {
                    self.apply(plan)
                }
            }
        }
    }

    func testScrollSimulationNeverShowsACellWithoutALayer() {
        let grid = PanelCellGrid(originY: 0, lineHeight: 34, perLine: 8, count: 3000, overhang: 8)
        let policy = PanelLayerWindowPolicy()
        let screen: CGFloat = 520
        let perScreen = Int(ceil(screen / 34)) * 8
        for speed: CGFloat in [3, 17, 47, 120, 400, 1500] {
            var simulation = Simulation(grid: grid, policy: policy, screen: screen)
            var offset: CGFloat = 0
            simulation.frame(offset: offset)
            let initial = simulation.live.count
            XCTAssertLessThanOrEqual(initial, Int(2.0 * Double(perScreen)) + 4 * 8)
            let maxOffset = 34.0 * CGFloat(grid.lineCount) - screen
            while offset < maxOffset * 0.8 {
                offset = min(maxOffset, offset + speed)
                simulation.frame(offset: offset)
            }
            while offset > maxOffset * 0.2 {
                offset = max(0, offset - speed)
                simulation.frame(offset: offset)
            }
            XCTAssertEqual(simulation.uncoveredFrames, 0, "speed \(speed)")
            let bound = Double(policy.leadScreens + policy.trailScreens + policy.slackScreens + 1 + policy.leadScreens) * Double(perScreen) + 6 * 8
            XCTAssertLessThanOrEqual(Double(simulation.maxLive), bound, "speed \(speed)")
            XCTAssertLessThan(simulation.maxLive, grid.count / 4)
        }
    }

    func testSteadyScrollKeepsAboutTwoAndAHalfScreens() {
        let grid = PanelCellGrid(originY: 0, lineHeight: 34, perLine: 8, count: 3000, overhang: 8)
        let policy = PanelLayerWindowPolicy()
        var simulation = Simulation(grid: grid, policy: policy, screen: 520)
        var offset: CGFloat = 0
        simulation.frame(offset: 0)
        for _ in 0 ..< 400 {
            offset += 20
            simulation.frame(offset: offset)
        }
        let screens = Double(simulation.live.count) / (520.0 / 34.0 * 8.0)
        XCTAssertLessThanOrEqual(screens, Double(1 + policy.leadScreens + policy.trailScreens + policy.slackScreens) + 0.3)
        XCTAssertGreaterThanOrEqual(screens, Double(1 + policy.leadScreens + policy.trailScreens) - 0.1)
    }

    func testJitterDoesNotChurn() {
        let grid = PanelCellGrid(originY: 0, lineHeight: 34, perLine: 8, count: 3000, overhang: 8)
        var simulation = Simulation(grid: grid, policy: PanelLayerWindowPolicy(), screen: 520)
        simulation.frame(offset: 5000)
        for step in 0 ..< 50 {
            simulation.frame(offset: 5000 + CGFloat(step) * 10)
        }
        simulation.frame(offset: 5520)
        simulation.frame(offset: 5490)
        let created = simulation.created
        let released = simulation.released
        for step in 0 ..< 400 {
            simulation.frame(offset: 5490 + (step % 2 == 0 ? 0 : 30))
        }
        XCTAssertEqual(simulation.created - created, 0)
        XCTAssertEqual(simulation.released - released, 0)
        XCTAssertEqual(simulation.uncoveredFrames, 0)
    }

    func testFarJumpReplacesTheWindowAtOnce() {
        let grid = PanelCellGrid(originY: 0, lineHeight: 34, perLine: 8, count: 3000, overhang: 8)
        var simulation = Simulation(grid: grid, policy: PanelLayerWindowPolicy(), screen: 520)
        simulation.frame(offset: 0)
        simulation.frame(offset: 9000)
        XCTAssertEqual(simulation.uncoveredFrames, 0)
        XCTAssertTrue(simulation.live.allSatisfy { grid.line(ofCell: $0) * 34 > 8000 })
    }

    func testRowFarOutsideTheViewportHasNoLayers() {
        let grid = PanelCellGrid(originY: 0, lineHeight: 34, perLine: 8, count: 200, overhang: 8)
        let policy = PanelLayerWindowPolicy()
        let below = policy.plan(grid: grid, viewport: PanelLayerViewport(minY: -2000, maxY: -1480), direction: .down)
        XCTAssertTrue(below.create.isEmpty)
        XCTAssertTrue(below.keep.isEmpty)
        let entering = policy.plan(grid: grid, viewport: PanelLayerViewport(minY: -700, maxY: -180), direction: .down)
        XCTAssertTrue(entering.visible.isEmpty)
        XCTAssertFalse(entering.create.isEmpty)
        XCTAssertLessThanOrEqual(entering.create.count, 8 * 7)
    }

    private func source(_ name: String) throws -> String {
        return try String(contentsOfFile: entertainmentSourcesPath + name, encoding: .utf8)
    }

    func testEmojiRowUsesSharedGeometryAndGeometricHitTesting() throws {
        let text = try source("EmojiesSectionRowItem.swift")
        XCTAssertTrue(text.contains("PanelCellGrid.emojiPerLine(width: width, cellWidth: itemSize.width)"))
        XCTAssertTrue(text.contains("var point = NSMakePoint(10, 0)"))
        XCTAssertTrue(text.contains("point.y += itemSize.height"))
        XCTAssertFalse(text.contains("self.inlineStickerItemViews.first(where:"))
        XCTAssertTrue(text.contains("EntertainmentVirtualRowLayers.isEnabled"))
    }

    func testStickerRowUsesSlotGeometryAndGeometricHitTesting() throws {
        let text = try source("StickerPackPanelRowItem.swift")
        XCTAssertTrue(text.contains("PanelCellGrid.slotRow("))
        XCTAssertTrue(text.contains("point.y += size.height + 5"))
        XCTAssertTrue(text.contains("point.x += size.width + 10"))
        XCTAssertFalse(text.contains("self.inlineStickerItemViews.first(where:"))
        XCTAssertTrue(text.contains("EntertainmentVirtualRowLayers.isEnabled"))
    }

    func testFlagDefaultsOnWithUserDefaultKillSwitch() throws {
        let text = try source("PanelLayerWindow.swift")
        XCTAssertTrue(text.contains("UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? true"))
        XCTAssertTrue(text.contains("\"EntertainmentVirtualRowLayers\""))
    }

    func testRowsFollowClipFramePresentationAndConfiguration() throws {
        for name in ["EmojiesSectionRowItem.swift", "StickerPackPanelRowItem.swift"] {
            let text = try source(name)
            XCTAssertTrue(text.contains("private let clipFrameObserver = PanelClipFrameObserver()"), name)
            XCTAssertTrue(text.contains("self.clipFrameObserver.update(self.enclosingScrollView?.contentView"), name)
            XCTAssertTrue(text.contains("override func viewDidMoveToWindow()"), name)
            XCTAssertTrue(text.contains("let presented = scrollView.documentView.map { self.contentView.convert($0.visibleRect, from: $0) }"), name)
            XCTAssertTrue(text.contains("PanelLayerViewport(clip: clipRect, presented: presented)"), name)
            XCTAssertTrue(text.contains("guard !self.isConfiguring"), name)
            XCTAssertTrue(text.contains(".intersects(self.contentView.visibleRect) else {") || text.contains("let visibleRect = self.contentView.visibleRect\n        guard self.virtualLayers, entry.rect.intersects(visibleRect) else {"), name)
            let set = text.range(of: "override func set(item: TableRowItem, animated: Bool = false) {")!
            let afterSet = String(text[set.upperBound...])
            let configuring = afterSet.range(of: "self.isConfiguring = true")!
            let superSet = afterSet.range(of: "super.set(item: item, animated: animated)")!
            XCTAssertTrue(configuring.lowerBound < superSet.lowerBound, name)
            let assign = afterSet.range(of: "self.virtualLayers = EntertainmentVirtualRowLayers.isEnabled\n        self.isConfiguring = false")!
            let update = afterSet.range(of: "self.updateInlineStickers(")!
            XCTAssertTrue(assign.lowerBound < update.lowerBound, name)
        }
        let observer = try source("PanelClipFrameObserver.swift")
        XCTAssertTrue(observer.contains("NSView.frameDidChangeNotification"))
    }

    func testTallerViewportWithoutScrollAppliesNow() {
        let grid = PanelCellGrid(originY: 0, lineHeight: 34, perLine: 8, count: 2000, overhang: 8)
        let policy = PanelLayerWindowPolicy()
        for direction in [PanelScrollDirection.none, .down, .up] {
            var state = PanelLayerWindowState()
            let short = policy.plan(grid: grid, viewport: PanelLayerViewport(minY: 3000, maxY: 3300), direction: direction)
            XCTAssertEqual(state.decide(short), .applyNow)
            state.didApply(short)
            let tall = policy.plan(grid: grid, viewport: PanelLayerViewport(minY: 3000, maxY: 3900), direction: direction)
            XCTAssertFalse(short.create.coversCells(tall.visible))
            XCTAssertEqual(state.decide(tall), .applyNow, "\(direction)")
            state.didApply(tall)
            XCTAssertTrue(tall.create.coversCells(grid.cells(minY: 3000, maxY: 3900)))
        }
        var state = PanelLayerWindowState()
        let zero = policy.plan(grid: grid, viewport: PanelLayerViewport(minY: 0, maxY: 0), direction: .none)
        XCTAssertTrue(zero.create.isEmpty)
        state.didApply(zero)
        let laidOut = policy.plan(grid: grid, viewport: PanelLayerViewport(minY: 0, maxY: 520), direction: .none)
        XCTAssertEqual(state.decide(laidOut), .applyNow)
    }

    func testAnimatedScrollKeepsTheStartBandWithScreenSizedMargins() {
        let grid = PanelCellGrid(originY: 0, lineHeight: 34, perLine: 8, count: 3000, overhang: 8)
        let policy = PanelLayerWindowPolicy()
        let start = CGRect(x: 0, y: 5000, width: 340, height: 520)
        let end = start.offsetBy(dx: 0, dy: 480)
        var state = PanelLayerWindowState()
        _ = state.observe(offset: start.minY, threshold: 52)
        let before = policy.plan(grid: grid, viewport: PanelLayerViewport(clip: start, presented: start), direction: state.direction)
        state.didApply(before)
        let direction = state.observe(offset: end.minY, threshold: 52)
        let during = policy.plan(grid: grid, viewport: PanelLayerViewport(clip: end, presented: start.union(end)), direction: direction)
        XCTAssertTrue(during.visible.coversCells(grid.cells(minY: start.minY, maxY: start.maxY)))
        XCTAssertTrue(during.visible.coversCells(grid.cells(minY: end.minY, maxY: end.maxY)))
        XCTAssertTrue(during.keep.coversCells(before.visible))
        let expected = grid.cells(minY: start.minY - policy.trailScreens * 520, maxY: end.maxY + policy.leadScreens * 520)
        XCTAssertEqual(during.create, expected)
        let clipOnly = policy.plan(grid: grid, viewport: PanelLayerViewport(clip: end, presented: nil), direction: direction)
        XCTAssertFalse(clipOnly.keep.coversCells(grid.cells(minY: start.minY, maxY: start.minY + 40)))
        var simulation = state
        XCTAssertEqual(simulation.decide(during), .applyNow)
        simulation.didApply(during)
        let settled = policy.plan(grid: grid, viewport: PanelLayerViewport(clip: end, presented: end), direction: direction)
        XCTAssertEqual(simulation.decide(settled), .schedule)
    }

    func testViewportScreenDefaultsToHeight() {
        XCTAssertEqual(PanelLayerViewport(minY: 10, maxY: 530).screen, 520)
        XCTAssertEqual(PanelLayerViewport(minY: 10, maxY: 530, screen: 300).screen, 300)
        let union = PanelLayerViewport(clip: CGRect(x: 0, y: 100, width: 10, height: 300), presented: CGRect(x: 0, y: 0, width: 10, height: 50))
        XCTAssertEqual(union.minY, 0)
        XCTAssertEqual(union.maxY, 400)
        XCTAssertEqual(union.screen, 300)
        let empty = PanelLayerViewport(clip: CGRect(x: 0, y: 100, width: 10, height: 300), presented: .zero)
        XCTAssertEqual(empty.minY, 100)
    }

    func testCellPlaybackStartsVisibleCellsWithoutDelayUnlessScrolling() {
        let visibleRect = CGRect(x: 0, y: 0, width: 340, height: 520)
        let visible = CGRect(x: 10, y: 34, width: 30, height: 30)
        let below = CGRect(x: 10, y: 600, width: 30, height: 30)

        let opened = PanelCellPlayback.resolve(frame: visible, visibleRect: visibleRect, isKeyWindow: true, wasPlayable: false, isScrolling: false)
        XCTAssertEqual(opened, PanelCellPlayback(isVisible: true, isPlayable: true, skipsStartDelay: true))

        let scrolledIn = PanelCellPlayback.resolve(frame: visible, visibleRect: visibleRect, isKeyWindow: true, wasPlayable: false, isScrolling: true)
        XCTAssertEqual(scrolledIn, PanelCellPlayback(isVisible: true, isPlayable: true, skipsStartDelay: false))

        let alreadyPlaying = PanelCellPlayback.resolve(frame: visible, visibleRect: visibleRect, isKeyWindow: true, wasPlayable: true, isScrolling: true)
        XCTAssertEqual(alreadyPlaying, PanelCellPlayback(isVisible: true, isPlayable: true, skipsStartDelay: nil))

        let margin = PanelCellPlayback.resolve(frame: below, visibleRect: visibleRect, isKeyWindow: true, wasPlayable: false, isScrolling: false)
        XCTAssertEqual(margin, PanelCellPlayback(isVisible: false, isPlayable: false, skipsStartDelay: nil))

        let inactive = PanelCellPlayback.resolve(frame: visible, visibleRect: visibleRect, isKeyWindow: false, wasPlayable: false, isScrolling: false)
        XCTAssertEqual(inactive, PanelCellPlayback(isVisible: true, isPlayable: false, skipsStartDelay: nil))

        let detached = PanelCellPlayback.resolve(frame: visible, visibleRect: .zero, isKeyWindow: false, wasPlayable: true, isScrolling: false)
        XCTAssertEqual(detached, PanelCellPlayback(isVisible: false, isPlayable: false, skipsStartDelay: nil))
    }

    private func body(of signature: String, in text: String, file: StaticString = #filePath, line: UInt = #line) -> String {
        guard let start = text.range(of: signature), let open = text[start.upperBound...].firstIndex(of: "{") else {
            XCTFail("missing \(signature)", file: file, line: line)
            return ""
        }
        var depth = 0
        var index = open
        while index < text.endIndex {
            let char = text[index]
            if char == "{" {
                depth += 1
            } else if char == "}" {
                depth -= 1
                if depth == 0 {
                    return String(text[open ... index])
                }
            }
            index = text.index(after: index)
        }
        XCTFail("unbalanced \(signature)", file: file, line: line)
        return ""
    }

    private func assertOrder(_ text: String, _ first: String, _ second: String, _ context: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let a = text.range(of: first), let b = text.range(of: second, range: a.upperBound ..< text.endIndex) else {
            XCTFail("\(context): expected \(first) then \(second)", file: file, line: line)
            return
        }
        XCTAssertTrue(a.upperBound <= b.lowerBound, context, file: file, line: line)
    }

    func testEveryEmojiLayerPassAppliesPlaybackInTheSamePass() throws {
        let text = try source("EmojiesSectionRowItem.swift")

        let animatable = body(of: "override func updateAnimatableContent() -> Void", in: text)
        assertOrder(animatable, "self.updateLayerWindow()", "self.updatePlayback()", "window pass on attach, scroll, clip and frame changes")

        let flush = body(of: "private func flushLayerWindow()", in: text)
        assertOrder(flush, "self.applyLayerWindow(plan, item: item)", "self.updatePlayback()", "scheduled window pass")

        let inline = body(of: "func updateInlineStickers(", in: text)
        assertOrder(inline, "self.updateCell(", "self.updateAnimatableContent()", "set(item:) pass and in-place fills")

        let hit = body(of: "private func cellLayer(at index: Int", in: text)
        assertOrder(hit, "self.updateCell(", "self.applyPlayback(layer", "on-demand cell for hover, menus and previews")

        let playback = body(of: "private func updatePlayback()", in: text)
        XCTAssertTrue(playback.contains("self.applyPlayback(value"))
        XCTAssertFalse(playback.contains("value.isPlayable ="))

        let apply = body(of: "private func applyPlayback(_ layer: InlineStickerItemLayer", in: text)
        XCTAssertTrue(apply.contains("PanelCellPlayback.resolve("))
        assertOrder(apply, "layer.noDelayBeforeplay = skipsStartDelay", "layer.isPlayable = playback.isPlayable", "delay must be chosen before playback starts")
        assertOrder(apply, "layer.isVisibleForFetching = playback.isVisible", "layer.isPlayable = playback.isPlayable", "fetch before play")

        let creating = body(of: "private func applyLayerWindow(", in: text)
        XCTAssertTrue(creating.contains("self.updateCell("))
        for caller in ["private func updateLayerWindow()", "private func flushLayerWindow()"] {
            XCTAssertTrue(body(of: caller, in: text).contains("self.applyLayerWindow("), caller)
        }
        XCTAssertEqual(text.components(separatedBy: "self.applyLayerWindow(").count - 1, 2)
        XCTAssertEqual(text.components(separatedBy: "self.updateCell(").count - 1, 3)
    }
}
