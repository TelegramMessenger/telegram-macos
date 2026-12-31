import Colors; import Foundation; import LoomCore; import PlatformServices
import RichTextEditorCore

@available(macOS 12, *)
public struct StyleSheet {
    public init() {}
    public static let `default` = StyleSheet()

    public var bodyParagraphSpacingAfter: CGFloat = 0

    static var codeFont: LoomFont { .monospacedSystemFont(ofSize: 14, weight: .regular) }
    static var codeLanguageFont: LoomFont { .boldSystemFont(ofSize: 12) }
    public static let listIndentStep: CGFloat = 24
    public static let listMarkerSpacing: CGFloat = listIndentStep / 2
    public static let orderedListTextInset: CGFloat = 4
    public static let checkboxSize: CGFloat = 15
    public static let checkboxTextGap: CGFloat = 6

    public func font(for style: ParagraphStyleName, attributes: CharacterAttributes) -> LoomFont {
        let headingSize = style.editorHeadingSize
        let size = attributes.fontSize.map { CGFloat($0) } ?? headingSize ?? (style == .caption ? 12 : 14)
        let bold = attributes.bold
        let italic = attributes.italic || style == .pullQuote
        let serif = headingSize != nil
        let weight: LoomFontWeight = serif ? (bold ? .bold : .medium) : .regular
        return FontResolver.font(family: attributes.fontFamily, size: size, bold: bold, italic: italic, serif: serif, weight: weight)
    }

    public func paragraphStyle(for style: ParagraphStyleName, attributes: ParagraphAttributes,
                               list: ListMembership? = nil) -> PlatformParagraph {
        paragraphStyle(for: style, attributes: attributes, list: list, truncates: false)
    }

    func paragraphStyle(for style: ParagraphStyleName, attributes: ParagraphAttributes,
                        list: ListMembership? = nil, truncates: Bool) -> PlatformParagraph {
        var ps = PlatformParagraph()
        ps.truncatesTail = truncates
        switch attributes.alignment {
        case .left: ps.alignment = .left
        case .center: ps.alignment = .center
        case .right: ps.alignment = .right
        case .justified: ps.alignment = .justified
        case .natural: ps.alignment = .natural
        }
        ps.firstIndent = CGFloat(attributes.firstLineIndent)
        ps.indent = CGFloat(attributes.headIndent)
        ps.spacingBefore = CGFloat(attributes.paragraphSpacingBefore)
        ps.spacingAfter = CGFloat(attributes.paragraphSpacingAfter) + (style == .body ? bodyParagraphSpacingAfter : 0)
        ps.lineHeightMultiple = attributes.lineHeightMultiple == 1
            ? (style.editorHeadingSize == nil ? 1.10 : 1.05)
            : CGFloat(attributes.lineHeightMultiple)
        if let list = list {
            var indent = StyleSheet.listIndentStep * CGFloat(list.level)
            switch list.marker {
            case .bullet:    indent += StyleSheet.listMarkerSpacing
            case .ordered:   indent += StyleSheet.listMarkerSpacing + StyleSheet.orderedListTextInset
            case .checklist: indent += StyleSheet.checkboxSize + StyleSheet.checkboxTextGap
            }
            ps.firstIndent += indent
            ps.indent += indent
        }
        if style == .pullQuote { ps.alignment = .center }
        return ps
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
