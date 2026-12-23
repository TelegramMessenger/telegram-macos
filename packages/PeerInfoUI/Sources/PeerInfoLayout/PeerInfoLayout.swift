import Foundation

public enum PeerInfoRowPosition: String {
    case first, last, inner, single
}

public struct PeerInfoCardLayout: Equatable {
    public let maxWidth: CGFloat
    public let horizontalInset: CGFloat
    public let cornerRadius: CGFloat

    public init(maxWidth: CGFloat, horizontalInset: CGFloat, cornerRadius: CGFloat) {
        self.maxWidth = maxWidth
        self.horizontalInset = horizontalInset
        self.cornerRadius = cornerRadius
    }

    public func width(for width: CGFloat) -> CGFloat {
        return max(0, min(maxWidth, width - horizontalInset * 2))
    }
}

public enum PeerInfoRowMetrics {
    public static let defaultModernMaxWidth: CGFloat = 600
    public static let legacyActionHeight: CGFloat = 40

    public static func blockWidth(totalWidth: CGFloat, outerHorizontalInset: CGFloat, isLegacy: Bool, cardLayout: PeerInfoCardLayout?) -> CGFloat {
        if isLegacy {
            return max(0, totalWidth - outerHorizontalInset)
        }
        if let card = cardLayout {
            return card.width(for: totalWidth)
        }
        return max(0, min(defaultModernMaxWidth, totalWidth - outerHorizontalInset))
    }

    public static func actionRowHeight(baseHeight: CGFloat, isLegacy: Bool, verticalInsets: CGFloat, titleHeight: CGFloat) -> CGFloat {
        return baseHeight + (isLegacy ? legacyActionHeight : verticalInsets + titleHeight)
    }

    public static func boldSelectionRanges(boldRuns: [NSRange], in selection: NSRange) -> [Range<Int>] {
        return boldRuns.compactMap { run in
            guard let part = run.intersection(selection), part.length > 0 else { return nil }
            return (part.location - selection.location) ..< (NSMaxRange(part) - selection.location)
        }
    }

    public static func isSingleWholeLink(text: String, links: [NSRange]) -> Bool {
        guard links.count == 1, let range = links.first else { return false }
        let nsText = text as NSString
        guard range.location >= 0, range.length >= 0, range.location <= nsText.length, range.length <= nsText.length - range.location else { return false }
        let whole = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let part = nsText.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
        return !whole.isEmpty && whole == part
    }
}
