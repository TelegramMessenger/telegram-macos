import Foundation
import CoreGraphics

enum EntertainmentVirtualRowLayers {
    static let defaultsKey = "EntertainmentVirtualRowLayers"
    private static let stored: Bool = UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? true
    static var labOverride: Bool?
    static var labPolicy: PanelLayerWindowPolicy?

    static var isEnabled: Bool {
        return labOverride ?? stored
    }

    static var policy: PanelLayerWindowPolicy {
        return labPolicy ?? PanelLayerWindowPolicy()
    }
}

struct PanelCellGrid: Equatable {
    var originY: CGFloat
    var lineHeight: CGFloat
    var perLine: Int
    var count: Int
    var leadingSlots: Int
    var overhang: CGFloat

    init(originY: CGFloat, lineHeight: CGFloat, perLine: Int, count: Int, leadingSlots: Int = 0, overhang: CGFloat = 0) {
        self.originY = originY
        self.lineHeight = max(1, lineHeight)
        self.perLine = max(1, perLine)
        self.count = max(0, count)
        self.leadingSlots = max(0, leadingSlots)
        self.overhang = max(0, overhang)
    }

    static func emojiPerLine(width: CGFloat, cellWidth: CGFloat) -> Int {
        return Int(floor(max(300, width - 20) / cellWidth))
    }

    static func emojiRow(width: CGFloat, cellSize: CGSize, count: Int) -> PanelCellGrid {
        return PanelCellGrid(originY: 0, lineHeight: cellSize.height, perLine: emojiPerLine(width: width, cellWidth: cellSize.width), count: count, overhang: 8)
    }

    static func slotRow(slots: [CGPoint], lineHeight: CGFloat, cellHeight: CGFloat, leadingSlots: Int, count: Int) -> PanelCellGrid {
        guard let first = slots.first else {
            return PanelCellGrid(originY: 0, lineHeight: lineHeight, perLine: 1, count: 0)
        }
        var perLine = 0
        for slot in slots {
            if slot.y != first.y {
                break
            }
            perLine += 1
        }
        return PanelCellGrid(originY: first.y, lineHeight: lineHeight, perLine: perLine, count: count, leadingSlots: leadingSlots, overhang: max(0, cellHeight - lineHeight) + cellHeight / 2)
    }

    var lineCount: Int {
        let slots = self.count + self.leadingSlots
        return (slots + self.perLine - 1) / self.perLine
    }

    func line(ofCell index: Int) -> Int {
        return (index + self.leadingSlots) / self.perLine
    }

    func lines(minY: CGFloat, maxY: CGFloat) -> Range<Int> {
        let total = self.lineCount
        guard total > 0, maxY > minY, minY.isFinite, maxY.isFinite else {
            return 0 ..< 0
        }
        let lowerValue = (minY - self.originY - self.overhang) / self.lineHeight - 1
        let upperValue = (maxY - self.originY + self.overhang) / self.lineHeight
        let lower = Int(max(-1, min(Double(total), floor(Double(lowerValue))))) + 1
        let upper = Int(max(0, min(Double(total), ceil(Double(upperValue)))))
        guard lower < upper else {
            return 0 ..< 0
        }
        return lower ..< upper
    }

    func cells(inLines lines: Range<Int>) -> Range<Int> {
        guard !lines.isEmpty else {
            return 0 ..< 0
        }
        let lower = min(self.count, max(0, lines.lowerBound * self.perLine - self.leadingSlots))
        let upper = min(self.count, max(0, lines.upperBound * self.perLine - self.leadingSlots))
        guard lower < upper else {
            return 0 ..< 0
        }
        return lower ..< upper
    }

    func cells(minY: CGFloat, maxY: CGFloat) -> Range<Int> {
        return self.cells(inLines: self.lines(minY: minY, maxY: maxY))
    }
}

struct EmojiBlockGeometry: Equatable {
    static let cellSize = CGSize(width: 41, height: 34)
    static let leading: CGFloat = 10

    let perLine: Int
    let count: Int

    init(perLine: Int, count: Int) {
        self.perLine = max(1, perLine)
        self.count = max(0, count)
    }

    var grid: PanelCellGrid {
        return PanelCellGrid(originY: 0, lineHeight: EmojiBlockGeometry.cellSize.height, perLine: self.perLine, count: self.count)
    }

    func frame(_ index: Int) -> CGRect {
        let size = EmojiBlockGeometry.cellSize
        return CGRect(x: EmojiBlockGeometry.leading + CGFloat(index % self.perLine) * size.width, y: CGFloat(index / self.perLine) * size.height, width: size.width, height: size.height)
    }

    func index(at point: CGPoint) -> Int? {
        let size = EmojiBlockGeometry.cellSize
        guard point.x >= EmojiBlockGeometry.leading, point.y >= 0, point.x.isFinite, point.y.isFinite else {
            return nil
        }
        let column = Int(floor((point.x - EmojiBlockGeometry.leading) / size.width))
        let line = Int(floor(point.y / size.height))
        guard column < self.perLine, line <= (self.count - 1) / self.perLine else {
            return nil
        }
        let index = line * self.perLine + column
        return index < self.count ? index : nil
    }
}

struct PanelLayerViewport: Equatable {
    var minY: CGFloat
    var maxY: CGFloat
    var screen: CGFloat

    init(minY: CGFloat, maxY: CGFloat, screen: CGFloat? = nil) {
        self.minY = minY
        self.maxY = maxY
        self.screen = max(0, screen ?? (maxY - minY))
    }

    init(clip: CGRect, presented: CGRect?) {
        var rect = clip
        if let presented, !presented.isEmpty {
            rect = rect.union(presented)
        }
        self.init(minY: rect.minY, maxY: rect.maxY, screen: clip.height)
    }

    var height: CGFloat {
        return max(0, self.maxY - self.minY)
    }
}

enum PanelScrollDirection: Equatable {
    case none
    case down
    case up
}

struct PanelLayerWindowPlan: Equatable {
    var visible: Range<Int>
    var create: Range<Int>
    var keep: Range<Int>

    init(visible: Range<Int>, create: Range<Int>, keep: Range<Int>) {
        self.visible = visible
        self.create = create
        self.keep = keep
    }

    static func full(count: Int) -> PanelLayerWindowPlan {
        let all = 0 ..< max(0, count)
        return PanelLayerWindowPlan(visible: all, create: all, keep: all)
    }

    static let empty = PanelLayerWindowPlan(visible: 0 ..< 0, create: 0 ..< 0, keep: 0 ..< 0)
}

struct PanelLayerWindowPolicy: Equatable {
    var leadScreens: CGFloat
    var trailScreens: CGFloat
    var idleScreens: CGFloat
    var slackScreens: CGFloat

    init(leadScreens: CGFloat = 0.75, trailScreens: CGFloat = 0.25, idleScreens: CGFloat = 0.5, slackScreens: CGFloat = 0.5) {
        self.leadScreens = max(0, leadScreens)
        self.trailScreens = max(0, trailScreens)
        self.idleScreens = max(0, idleScreens)
        self.slackScreens = max(0, slackScreens)
    }

    func plan(grid: PanelCellGrid, viewport: PanelLayerViewport, direction: PanelScrollDirection) -> PanelLayerWindowPlan {
        let screen = viewport.screen
        let above: CGFloat
        let below: CGFloat
        switch direction {
        case .none:
            above = self.idleScreens
            below = self.idleScreens
        case .down:
            above = self.trailScreens
            below = self.leadScreens
        case .up:
            above = self.leadScreens
            below = self.trailScreens
        }
        let createMin = viewport.minY - above * screen
        let createMax = viewport.maxY + below * screen
        let keepMin = createMin - self.slackScreens * screen
        let keepMax = createMax + self.slackScreens * screen
        return PanelLayerWindowPlan(
            visible: grid.cells(minY: viewport.minY, maxY: viewport.maxY),
            create: grid.cells(minY: createMin, maxY: createMax),
            keep: grid.cells(minY: keepMin, maxY: keepMax)
        )
    }
}

enum PanelLayerWindowAction: Equatable {
    case none
    case applyNow
    case schedule
}

struct PanelLayerWindowState {
    private(set) var applied: PanelLayerWindowPlan?
    private(set) var flushScheduled: Bool = false
    private(set) var direction: PanelScrollDirection = .none
    private var anchorOffset: CGFloat?

    init() {
    }

    mutating func observe(offset: CGFloat, threshold: CGFloat) -> PanelScrollDirection {
        guard let anchor = self.anchorOffset else {
            self.anchorOffset = offset
            return self.direction
        }
        switch self.direction {
        case .down:
            if offset > anchor {
                self.anchorOffset = offset
            } else if anchor - offset > threshold {
                self.direction = .up
                self.anchorOffset = offset
            }
        case .up:
            if offset < anchor {
                self.anchorOffset = offset
            } else if offset - anchor > threshold {
                self.direction = .down
                self.anchorOffset = offset
            }
        case .none:
            if offset - anchor > threshold {
                self.direction = .down
                self.anchorOffset = offset
            } else if anchor - offset > threshold {
                self.direction = .up
                self.anchorOffset = offset
            }
        }
        return self.direction
    }

    mutating func decide(_ plan: PanelLayerWindowPlan) -> PanelLayerWindowAction {
        guard let applied = self.applied else {
            return .applyNow
        }
        if applied == plan {
            return .none
        }
        if applied.create.coversCells(plan.visible) {
            if self.flushScheduled {
                return .none
            }
            self.flushScheduled = true
            return .schedule
        }
        return .applyNow
    }

    func needsApply(_ plan: PanelLayerWindowPlan) -> Bool {
        return self.applied != plan
    }

    mutating func didApply(_ plan: PanelLayerWindowPlan) {
        self.applied = plan
    }

    mutating func didFlush() {
        self.flushScheduled = false
    }

    mutating func reset() {
        self.applied = nil
    }
}

struct PanelCellPlayback: Equatable {
    var isVisible: Bool
    var isPlayable: Bool
    var skipsStartDelay: Bool?

    static func resolve(frame: CGRect, visibleRect: CGRect, isKeyWindow: Bool, wasPlayable: Bool, isScrolling: Bool) -> PanelCellPlayback {
        let isVisible = frame.intersects(visibleRect)
        let isPlayable = isVisible && isKeyWindow
        let skipsStartDelay: Bool? = isPlayable && !wasPlayable ? !isScrolling : nil
        return PanelCellPlayback(isVisible: isVisible, isPlayable: isPlayable, skipsStartDelay: skipsStartDelay)
    }
}

extension Range where Bound == Int {
    func coversCells(_ other: Range<Int>) -> Bool {
        return other.isEmpty || (self.lowerBound <= other.lowerBound && self.upperBound >= other.upperBound)
    }
}
