import Foundation

public struct EditorQuoteGeometry: Equatable {
    public static let previewLines = 3
    public static let buttonSize: CGFloat = 16
    public static let buttonGap: CGFloat = 6
    public static let buttonInset: CGFloat = 4
    public static let leadingInset: CGFloat = 16
    public static let trailingInset: CGFloat = 8

    public let verticalInset: CGFloat

    public init(verticalInset: CGFloat) {
        self.verticalInset = verticalInset
    }

    public static func contentWidth(_ width: CGFloat) -> CGFloat {
        max(width - leadingInset - trailingInset, 1)
    }

    public static func previewWidth(_ width: CGFloat) -> CGFloat {
        max(width - leadingInset - (trailingInset + buttonSize + buttonGap), 1)
    }

    public static func previewHeight(text: CGFloat, line: CGFloat) -> CGFloat {
        min(text, line * CGFloat(previewLines))
    }

    public static func isCollapsible(contentHeight: CGFloat, line: CGFloat) -> Bool {
        contentHeight > CGFloat(previewLines) * line
    }

    public static func previewText(_ blocks: [String]) -> String {
        blocks.joined(separator: "\n").replacingOccurrences(of: "\n", with: " ")
    }

    public static func button(in frame: CGRect) -> CGRect {
        CGRect(origin: CGPoint(x: frame.right - buttonInset - buttonSize, y: frame.top + buttonInset), size: CGSize(width: buttonSize, height: buttonSize))
    }

    public static func chevron(in button: CGRect, pointingDown: Bool) -> [CGPoint] {
        let width = abs(button.size.width)
        let dy = abs(button.size.height) * (pointingDown ? 0.12 : -0.12)
        return [
            CGPoint(x: button.middleX - width * 0.2, y: button.middleY - dy / 2),
            CGPoint(x: button.middleX, y: button.middleY + dy / 2 + dy),
            CGPoint(x: button.middleX + width * 0.2, y: button.middleY - dy / 2)
        ]
    }

    public func contentOrigin(in frame: CGRect) -> CGPoint {
        CGPoint(x: frame.left + Self.leadingInset, y: frame.top + verticalInset)
    }

    public func height(content: CGFloat) -> CGFloat {
        verticalInset + content + verticalInset
    }
}
