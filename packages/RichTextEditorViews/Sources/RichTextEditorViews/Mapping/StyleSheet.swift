import AppKit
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

    public func font(for style: ParagraphStyleName, attributes: CharacterAttributes) -> NSFont {
        let headingSize = style.editorHeadingSize
        let size = attributes.fontSize.map { CGFloat($0) } ?? headingSize ?? (style == .caption ? 12 : 14)
        let bold = attributes.bold
        let italic = attributes.italic || style == .pullQuote
        let serif = headingSize != nil
        let weight: NSFont.Weight = serif ? (bold ? .bold : .medium) : .regular
        return FontResolver.font(family: attributes.fontFamily, size: size, bold: bold, italic: italic, serif: serif, weight: weight)
    }

    public func paragraphStyle(for style: ParagraphStyleName, attributes: ParagraphAttributes,
                               list: ListMembership? = nil) -> NSParagraphStyle {
        let ps = NSMutableParagraphStyle()
        switch attributes.alignment {
        case .left: ps.alignment = .left
        case .center: ps.alignment = .center
        case .right: ps.alignment = .right
        case .justified: ps.alignment = .justified
        case .natural: ps.alignment = .natural
        }
        ps.firstLineHeadIndent = CGFloat(attributes.firstLineIndent)
        ps.headIndent = CGFloat(attributes.headIndent)
        ps.paragraphSpacingBefore = CGFloat(attributes.paragraphSpacingBefore)
        ps.paragraphSpacing = CGFloat(attributes.paragraphSpacingAfter) + (style == .body ? bodyParagraphSpacingAfter : 0)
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
            ps.firstLineHeadIndent += indent
            ps.headIndent += indent
        }
        if style == .pullQuote { ps.alignment = .center }
        return ps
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
