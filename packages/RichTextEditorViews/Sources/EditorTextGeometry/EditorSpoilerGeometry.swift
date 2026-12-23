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

    public static func canvasLines(_ rects: [CGRect], origin: CGPoint, inset: CGFloat = rectInset) -> [CGRect] {
        rects.map { rect in
            let width = max(0, (rect.right - rect.left) - inset * 2)
            let height = max(0, (rect.bottom - rect.top) - inset * 2)
            return CGRect(x: rect.left + origin.x + inset, y: rect.top + origin.y + inset, width: width, height: height)
        }
    }

    public init?(canvasLineRects: [CGRect]) {
        guard let first = canvasLineRects.first else { return nil }
        var minX = first.left
        var minY = first.top
        var maxX = first.right
        var maxY = first.bottom
        for rect in canvasLineRects.dropFirst() {
            minX = min(minX, rect.left)
            minY = min(minY, rect.top)
            maxX = max(maxX, rect.right)
            maxY = max(maxY, rect.bottom)
        }
        let bounding = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        canvasFrame = bounding
        localLines = canvasLineRects.map { rect in
            CGRect(x: rect.left - minX, y: rect.top - minY, width: rect.right - rect.left, height: rect.bottom - rect.top)
        }
    }
}
