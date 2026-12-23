import Foundation

public struct EditorSpoilerInterval: Equatable {
    public let caret: Int
    public let collapsed: Bool
    public private(set) var lower: Int
    public private(set) var upper: Int

    public init(caret: Int, collapsed: Bool, documentSize: Int) {
        self.caret = caret
        self.collapsed = collapsed
        lower = 0
        upper = documentSize
    }

    public mutating func shouldHide(start: Int, end: Int) -> Bool {
        guard collapsed else { return true }
        if caret < start {
            upper = min(upper, start - 1)
            return true
        }
        if caret > end {
            lower = max(lower, end + 1)
            return true
        }
        lower = max(lower, start)
        upper = min(upper, end)
        return false
    }

    public var stableCaretRange: ClosedRange<Int>? {
        guard collapsed else { return nil }
        return min(lower, upper) ... max(lower, upper)
    }
}

public struct EditorSpoilerCoverLayout: Equatable {
    public static let rectInset: CGFloat = 1

    public let canvasFrame: CGRect
    public let localLines: [CGRect]

    private static func bounds(of rect: CGRect) -> (minX: CGFloat, minY: CGFloat, maxX: CGFloat, maxY: CGFloat) {
        (
            min(rect.origin.x, rect.origin.x + rect.size.width),
            min(rect.origin.y, rect.origin.y + rect.size.height),
            max(rect.origin.x, rect.origin.x + rect.size.width),
            max(rect.origin.y, rect.origin.y + rect.size.height)
        )
    }

    private static func rectsEqual(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        lhs.origin.x == rhs.origin.x
            && lhs.origin.y == rhs.origin.y
            && lhs.size.width == rhs.size.width
            && lhs.size.height == rhs.size.height
    }

    public static func == (lhs: EditorSpoilerCoverLayout, rhs: EditorSpoilerCoverLayout) -> Bool {
        rectsEqual(lhs.canvasFrame, rhs.canvasFrame)
            && lhs.localLines.count == rhs.localLines.count
            && zip(lhs.localLines, rhs.localLines).allSatisfy(rectsEqual)
    }

    public static func canvasLines(_ rects: [CGRect], origin: CGPoint, inset: CGFloat = rectInset) -> [CGRect] {
        rects.map { rect in
            let box = bounds(of: rect)
            let width = max(0, (box.maxX - box.minX) - inset * 2)
            let height = max(0, (box.maxY - box.minY) - inset * 2)
            return CGRect(
                origin: CGPoint(x: box.minX + origin.x + inset, y: box.minY + origin.y + inset),
                size: CGSize(width: width, height: height)
            )
        }
    }

    public init?(canvasLineRects: [CGRect]) {
        guard let first = canvasLineRects.first else { return nil }
        let initial = Self.bounds(of: first)
        var minX = initial.minX
        var minY = initial.minY
        var maxX = initial.maxX
        var maxY = initial.maxY
        for rect in canvasLineRects.dropFirst() {
            let box = Self.bounds(of: rect)
            minX = min(minX, box.minX)
            minY = min(minY, box.minY)
            maxX = max(maxX, box.maxX)
            maxY = max(maxY, box.maxY)
        }
        canvasFrame = CGRect(
            origin: CGPoint(x: minX, y: minY),
            size: CGSize(width: maxX - minX, height: maxY - minY)
        )
        localLines = canvasLineRects.map { rect in
            let box = Self.bounds(of: rect)
            return CGRect(
                origin: CGPoint(x: box.minX - minX, y: box.minY - minY),
                size: CGSize(width: box.maxX - box.minX, height: box.maxY - box.minY)
            )
        }
    }
}
