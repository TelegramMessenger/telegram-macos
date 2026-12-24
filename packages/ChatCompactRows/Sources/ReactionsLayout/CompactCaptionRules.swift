import Foundation
import LoomUI

public struct CompactCaptionRules {
    public enum Entity {
        case expandableQuote
        case rich
        case plain
    }

    public enum Body {
        case folded
        case spans
        case paragraph
    }

    public let hasExpandableQuote: Bool

    public init?(_ entities: [Entity], expandableQuotesOnly: Bool) {
        hasExpandableQuote = entities.contains(.expandableQuote)
        guard hasExpandableQuote || (!expandableQuotesOnly && entities.contains(.rich)) else { return nil }
    }

    public func body(hasBlocks: Bool) -> Body {
        hasExpandableQuote ? .folded : hasBlocks ? .paragraph : .spans
    }

    public func layout<Layout>(_ rich: Layout?, fallbackPlain: Bool, plain: () -> Layout?) -> Layout? {
        rich != nil || hasExpandableQuote || !fallbackPlain ? rich : plain()
    }

    public static func lastLine(width: CGFloat, endsInBlock: Bool, blockWidth: CGFloat, timeFollows: Bool) -> (width: CGFloat, single: Bool)? {
        timeFollows ? (width: endsInBlock ? blockWidth : width, single: false) : nil
    }
}
