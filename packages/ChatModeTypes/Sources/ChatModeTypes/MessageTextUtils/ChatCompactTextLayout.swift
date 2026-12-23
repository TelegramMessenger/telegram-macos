import Foundation
import LoomCore
import LoomUI
import PlatformServices

public enum ChatCompactTextLayout {
    public struct Decorations {
        public var strokeLinks: Bool
        public var isDomainLink: (Any, String?) -> Bool
        public var highlight: (range: NSRange, color: LoomColor)?

        public init(strokeLinks: Bool, isDomainLink: @escaping (Any, String?) -> Bool, vouchedKeys _: Set<String>, highlight: (range: NSRange, color: LoomColor)? = nil) {
            self.strokeLinks = strokeLinks
            self.isDomainLink = isDomainLink
            self.highlight = highlight
        }
    }
}

extension ChatCompactTextLayout {
    public static func highlights<Line: PlatformTextLine>(_ range: NSRange, color: LoomColor, lines: [Line], origins: [CGPoint], lineHeight: CGFloat) -> [(rect: CGRect, color: LoomColor)] {
        var result: [(rect: CGRect, color: LoomColor)] = []
        for (line, origin) in zip(lines, origins) {
            let found = line.spans(of: range)
            guard !found.isEmpty else { continue }
            let metrics = line.metrics
            for span in found {
                let rect = CGRect(x: origin.x + span.minX, y: origin.y - lineHeight + lineHeight * 0.12, width: span.maxX - span.minX, height: lineHeight + ceil(metrics.descent - metrics.leading))
                result.append((rect, color))
            }
        }
        return result
    }
}
