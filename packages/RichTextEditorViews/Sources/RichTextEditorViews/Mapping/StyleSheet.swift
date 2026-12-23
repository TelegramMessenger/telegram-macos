import Foundation
import RichTextEditorCore

@available(macOS 12, *)
public struct StyleSheet {
    public init() {}
    public static let `default` = StyleSheet()

    public var bodyParagraphSpacingAfter: CGFloat = 0

    public static let listIndentStep: CGFloat = 24
    public static let listMarkerSpacing: CGFloat = listIndentStep / 2
    public static let orderedListTextInset: CGFloat = 4
    public static let checkboxSize: CGFloat = 15
    public static let checkboxTextGap: CGFloat = 6

    enum HeadingWeight { case medium, bold }

    func fontTraits(for style: ParagraphStyleName, attributes: CharacterAttributes) -> (size: CGFloat, italic: Bool, headingWeight: HeadingWeight?) {
        let heading = style.editorHeadingSize
        let size = attributes.fontSize.map { CGFloat($0) } ?? heading ?? (style == .caption ? 12 : 14)
        return (size, attributes.italic || style == .pullQuote, heading.map { _ in attributes.bold ? .bold : .medium })
    }

    func resolvedParagraph(for style: ParagraphStyleName, attributes: ParagraphAttributes,
                           list: ListMembership? = nil) -> ParagraphAttributes {
        var result = attributes
        if style == .body { result.paragraphSpacingAfter += Double(bodyParagraphSpacingAfter) }
        if style == .pullQuote { result.alignment = .center }
        if result.lineHeightMultiple == 1 { result.lineHeightMultiple = style.editorHeadingSize == nil ? 1.10 : 1.05 }
        if let list {
            var indent = StyleSheet.listIndentStep * CGFloat(list.level)
            switch list.marker {
            case .bullet:    indent += StyleSheet.listMarkerSpacing
            case .ordered:   indent += StyleSheet.listMarkerSpacing + StyleSheet.orderedListTextInset
            case .checklist: indent += StyleSheet.checkboxSize + StyleSheet.checkboxTextGap
            }
            result.firstLineIndent += Double(indent)
            result.headIndent += Double(indent)
        }
        return result
    }

    static var quoteButtonInk: CGColor { NSColor.systemBlue.cgColor }
    static var quoteButtonFill: CGColor { NSColor.systemBlue.withAlphaComponent(0.15).cgColor }

    var bodyLineHeight: CGFloat {
        let font = self.font(for: .body, attributes: .plain)
        return font.ascender - font.descender + font.leading
    }

    func quotePreviewAttributes(foreground: NSColor) -> [NSAttributedString.Key: Any] {
        let paragraph = paragraphStyle(for: .body, attributes: .default).mutableCopy() as! NSMutableParagraphStyle
        paragraph.lineBreakMode = .byTruncatingTail
        return [.font: font(for: .body, attributes: .plain), .foregroundColor: foreground, .paragraphStyle: paragraph]
    }
}
@available(macOS 12, *)
extension ParagraphStyleName {
    var editorHeadingSize: CGFloat? {
        switch self {
        case .heading1: return 24
        case .heading2: return 22
        case .heading3: return 20
        case .heading4: return 19
        case .heading5: return 18
        case .heading6: return 17
        case .body, .caption, .pullQuote: return nil
        }
    }
}
