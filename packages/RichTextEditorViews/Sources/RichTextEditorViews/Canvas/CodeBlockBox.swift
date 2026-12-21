import AppKit
import LoomUI
import RichTextEditorCore

@available(macOS 12, *)
final class CodeBlockBox {
    let id: BlockID
    let layout: BlockLayout
    let languageLayout: BlockLayout
    let mapper: AttributedStringMapper

    var frame: CGRect = .zero
    var nodeStart: Int = 0
    private static var codeFont: NSFont { NSFont.monospacedSystemFont(ofSize: 14, weight: .regular) }
    private static var languageFont: NSFont { NSFont.boldSystemFont(ofSize: 12) }
    static let languageSpacing: CGFloat = 4
    private static let leftInset: CGFloat = 16
    private static let rightInset: CGFloat = 8

    static func codeAttributes(appearance: EditorAppearance) -> [NSAttributedString.Key: Any] {
        let ps = NSMutableParagraphStyle()
        ps.lineBreakMode = .byWordWrapping
        return [.font: Self.codeFont,
                .paragraphStyle: ps,
                .foregroundColor: appearance.defaultForeground]
    }

    static func languageAttributes(appearance: EditorAppearance) -> [NSAttributedString.Key: Any] {
        [.font: languageFont,
         .foregroundColor: appearance.codeLanguageText ?? appearance.codeAccent ?? appearance.linkColor]
    }

    init(code: CodeBlock, mapper: AttributedStringMapper, width: CGFloat) {
        self.id = code.id
        self.mapper = mapper
        let inner = max(width - Self.leftInset - Self.rightInset, 1)
        self.languageLayout = BlockLayout(text: code.language ?? "", attributes: Self.languageAttributes(appearance: mapper.appearance), width: inner)
        self.layout = BlockLayout(text: code.text, attributes: Self.codeAttributes(appearance: mapper.appearance), width: inner)
    }

    var textOrigin: CGPoint {
        let origin = languageOrigin
        return CGPoint(x: origin.x, y: origin.y + languageLineExtent)
    }

    var languageLength: Int { languageLayout.length }

    private var languageEmptyLineHeight: CGFloat {
        guard languageLayout.length == 0 else { return 0 }
        let font = Self.languageFont
        return ceil(font.ascender - font.descender + font.leading)
    }

    var languageLineExtent: CGFloat {
        max(languageLayout.boundingHeight, languageEmptyLineHeight) + CodeBlockBox.languageSpacing
    }

    var languageOrigin: CGPoint { CGPoint(x: frame.minX + Self.leftInset, y: frame.minY + BlockBox.defaultVerticalInset) }

    private var emptyLineHeight: CGFloat {
        guard layout.length == 0 else { return 0 }
        let font = Self.codeFont
        return font.ascender - font.descender + font.leading
    }

    private(set) var syntaxHighlight: [RichTextSyntaxToken] = []

    @discardableResult
    func applySyntaxHighlight(_ tokens: [RichTextSyntaxToken]) -> Bool {
        let text = layout.attributedString.string as NSString
        var accepted = tokens
        for token in tokens {
            if token.range.location < 0 || token.range.length <= 0 || token.range.location + token.range.length > text.length {
                accepted = []
                break
            }
        }
        if accepted == syntaxHighlight { return false }

        syntaxHighlight = accepted
        return layout.setText(text as String, attributes: Self.codeAttributes(appearance: mapper.appearance),
                              foreground: accepted.map { ($0.range, $0.color) })
    }

    func currentCode() -> CodeBlock {
        let typed = languageLayout.attributedString.string.trimmingCharacters(in: .whitespacesAndNewlines)
        return CodeBlock(id: id, language: typed.isEmpty ? nil : typed,
                         runs: [TextRun(text: layout.attributedString.string)])
    }
}

@available(macOS 12, *)
extension CodeBlockBox: CanvasBlock {
    var nodeSize: Int { textLength + languageLength + 6 }
    var textLayout: BlockLayout { layout }
    var textStart: Int { nodeStart + languageLength + 3 }
    var textLength: Int { layout.length }
    var height: CGFloat {
        languageLineExtent + max(layout.boundingHeight, emptyLineHeight) + BlockBox.defaultVerticalInset * 2
    }
    func setWidth(_ width: CGFloat) {
        let inner = max(width - Self.leftInset - Self.rightInset, 1)
        layout.setWidth(inner)
        languageLayout.setWidth(inner)
    }
    func currentBlock() -> Block { .code(currentCode()) }
    func closestPosition(toCanvasPoint point: CGPoint) -> Int {
        if point.y < textOrigin.y {
            return (nodeStart + 1) + languageLayout.closestOffset(
                toPoint: CGPoint(x: point.x - languageOrigin.x, y: point.y - languageOrigin.y))
        }
        return textStart + layout.closestOffset(toPoint: CGPoint(x: point.x - textOrigin.x, y: point.y - textOrigin.y))
    }
    func leafRegions() -> [LeafTextRegion] {
        [LeafTextRegion(layout: languageLayout, globalStart: nodeStart + 1, length: languageLength,
                        ref: .codeLanguage(id), canvasOrigin: languageOrigin),
         LeafTextRegion(layout: layout, globalStart: textStart, length: textLength,
                        ref: .code(id), canvasOrigin: textOrigin)]
    }
    func contextualPaint() -> [LoomContextPaint] {
        let language = languageLayout.textPaint(at: languageOrigin)
        let body = layout.textPaint(at: textOrigin)
        guard languageLength == 0 else { return [language, body] }
        let hint = LoomCoreTextBackend.Label(editorLocalized("RichTextEditor.Placeholder.CodeLanguage", "Language"),
                                             font: Self.languageFont, color: mapper.appearance.codeLanguagePlaceholder ?? .placeholderTextColor)
        return [language, .text(LoomContextText(hint, at: languageOrigin)), body]
    }
}
