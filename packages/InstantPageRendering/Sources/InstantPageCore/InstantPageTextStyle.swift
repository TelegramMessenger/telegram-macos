import Foundation

public enum InstantPageFontStyle {
    case sans
    case serif
}

public struct InstantPageFont {
    public enum Weight: String {
        case regular
        case medium
        case semibold
    }

    public let style: InstantPageFontStyle
    public let size: CGFloat
    public let lineSpacingFactor: CGFloat
    public let weight: Weight

    public init(style: InstantPageFontStyle, size: CGFloat, lineSpacingFactor: CGFloat, weight: Weight = .regular) {
        self.style = style
        self.size = size
        self.lineSpacingFactor = lineSpacingFactor
        self.weight = weight
    }
}

public enum InstantPageTextStyle<Color> {
    case fontSize(CGFloat)
    case lineSpacingFactor(CGFloat)
    case fontSerif(Bool)
    case fontFixed(Bool)
    case bold
    case semibold
    case medium
    case italic
    case underline
    case strikethrough
    case textColor(Color)
    case `subscript`
    case superscript
    case markerColor(Color)
    case marker
    case anchor(String, Bool)
    case linkColor(Color)
    case linkMarkerColor(Color)
    case link(Bool)
}

@usableFromInline package struct InstantPageFontTraits: Equatable {
    @usableFromInline package enum Family { case sans, serif, weightedSerif, fixed }
    @usableFromInline package enum Weight { case regular, medium, semibold, bold }

    @usableFromInline package var family = Family.sans
    @usableFromInline package var size: CGFloat = 16.0
    @usableFromInline package var weight = Weight.regular
    @usableFromInline package var italic = false
}

public struct InstantPageTextAnchorItem {
    public let name: String
    public let empty: Bool

    @inlinable init(name: String, empty: Bool) {
        self.name = name
        self.empty = empty
    }
}

@usableFromInline package struct InstantPageResolvedTextStyle<Color> {
    @usableFromInline package var font = InstantPageFontTraits()
    @usableFromInline package var baseline: CGFloat?
    @usableFromInline package var lineSpacingFactor: CGFloat?
    @usableFromInline package var underline = false
    @usableFromInline package var strikethrough = false
    @usableFromInline package var color: Color?
    @usableFromInline package var marker: Color?
    @usableFromInline package var anchor: InstantPageTextAnchorItem?

    @inlinable init() {}
}

@usableFromInline package struct InstantPageTextStyles<Color> {
    @usableFromInline var items: [InstantPageTextStyle<Color>] = []

    package init() {}

    @inlinable package mutating func push(_ item: InstantPageTextStyle<Color>) {
        items.append(item)
    }

    @inlinable package mutating func pop() {
        _ = items.popLast()
    }

    @inlinable package func resolve() -> InstantPageResolvedTextStyle<Color> {
        var style = InstantPageResolvedTextStyle<Color>()
        var fontSize: CGFloat?, baselineOffset: CGFloat?
        var fontSerif: Bool?, fontFixed: Bool?, underline: Bool?, link: Bool?
        var bold = false, semibold = false, medium = false, marker = false
        var markerColor: Color?, linkColor: Color?, linkMarkerColor: Color?

        for item in items.reversed() {
            switch item {
            case let .fontSize(value): fontSize = fontSize ?? value
            case let .fontSerif(value): fontSerif = fontSerif ?? value
            case let .fontFixed(value): fontFixed = fontFixed ?? value
            case .bold: bold = true
            case .semibold: semibold = true
            case .medium: medium = true
            case .italic: style.font.italic = true
            case .strikethrough: style.strikethrough = true
            case .underline: underline = underline ?? true
            case let .textColor(value): style.color = style.color ?? value
            case let .lineSpacingFactor(value): style.lineSpacingFactor = style.lineSpacingFactor ?? value
            case .subscript where baselineOffset == nil:
                baselineOffset = 0.35
                underline = false
            case .superscript where baselineOffset == nil: baselineOffset = -0.35
            case .subscript, .superscript: break
            case let .markerColor(value): markerColor = markerColor ?? value
            case .marker: marker = true
            case let .anchor(name, empty): style.anchor = style.anchor ?? .init(name: name, empty: empty)
            case let .linkColor(value): linkColor = linkColor ?? value
            case let .linkMarkerColor(value): linkMarkerColor = linkMarkerColor ?? value
            case let .link(instant): link = link ?? instant
            }
        }

        let size = fontSize ?? style.font.size
        style.baseline = baselineOffset.map { round(size * $0) }
        style.font.size = baselineOffset == nil ? size : round(size * 0.85)
        if fontSerif == true {
            style.font.family = semibold || medium ? .weightedSerif : .serif
        } else if fontFixed == true {
            style.font.family = .fixed
        }
        if bold {
            style.font.weight = .bold
        } else if style.font.family != .fixed, semibold || medium {
            style.font.weight = semibold ? .semibold : .medium
        }
        style.underline = underline == true
        if link != nil { style.color = linkColor ?? style.color }
        if link == true && linkColor != nil { style.marker = linkMarkerColor }
        if marker, let markerColor { style.marker = markerColor }
        return style
    }
}
