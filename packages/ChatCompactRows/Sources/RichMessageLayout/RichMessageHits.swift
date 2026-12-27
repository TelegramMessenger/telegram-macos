import Foundation
import LoomUI
import PlatformServices

public enum ChatLoomDrawnRichText {
    public static let showMoreTopInset: CGFloat = 2
    private static let buttonAnchorPrefix = "richtext:button:"

    public static func buttonAnchorId(_ index: Int) -> String {
        buttonAnchorPrefix + String(index)
    }

    public static func buttonIndex(anchorId: String) -> Int? {
        guard anchorId.hasPrefix(buttonAnchorPrefix) else { return nil }
        return Int(anchorId.dropFirst(buttonAnchorPrefix.count))
    }

    public static func buttonAnchor(at point: CGPoint, in anchors: [(id: String, frame: CGRect)]) -> Int? {
        anchors.last(where: { $0.frame.contains(point) }).flatMap { buttonIndex(anchorId: $0.id) }
    }

    public static func link<Value, Line: PlatformTextLine>(at point: CGPoint, in links: [(range: NSRange, value: Value)], lines: [Line],
                                                           origins: [CGPoint]) -> (value: Value, range: NSRange, rect: CGRect)? {
        for (line, origin) in zip(lines, origins) {
            let metrics = line.metrics
            let lineFrame = CGRect(x: origin.x, y: origin.y - metrics.ascent, width: metrics.width, height: metrics.ascent + metrics.descent)
            guard lineFrame.contains(point) else { continue }
            let lineRange = line.stringRange
            for link in links {
                let range = NSIntersectionRange(link.range, lineRange)
                guard range.length > 0 else { continue }
                let rects = line.spans(of: range).map { CGRect(x: origin.x + $0.minX, y: lineFrame.minY, width: $0.maxX - $0.minX, height: lineFrame.height) }
                if let rect = rects.first(where: { $0.contains(point) }) { return (link.value, link.range, rect) }
            }
        }
        return nil
    }
}
