#if canImport(AppKit)
import AppKit
import RichTextEditorCore

public struct RichTextFormulaRenderResult {
    public let image: NSImage
    public let size: CGSize
    public let descent: CGFloat

    public init(image: NSImage, size: CGSize, descent: CGFloat) {
        self.image = image
        self.size = size
        self.descent = descent
    }
}

public enum RichTextFormulaRenderer {
    public static var render: ((String, CGFloat, NSColor) -> RichTextFormulaRenderResult?)?
}

@available(macOS 12, *)
final class FormulaTextAttachment: NSTextAttachment {
    let latex: String
    private let imageSize: CGSize
    private let descent: CGFloat

    init?(latex: String, fontSize: CGFloat, color: NSColor) {
        guard !latex.isEmpty,
              let r = RichTextFormulaRenderer.render?(latex, fontSize, color)
        else { return nil }
        self.latex = latex
        self.imageSize = r.size
        self.descent = r.descent
        super.init(data: nil, ofType: nil)
        self.image = r.image
    }
    required convenience init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    override func attachmentBounds(for attributes: [NSAttributedString.Key: Any], location: NSTextLocation,
                                   textContainer: NSTextContainer?, proposedLineFragment: CGRect, position: CGPoint) -> CGRect {
        // Image height = ascent + descent; lowering the bottom by `descent` lands the math baseline on the text baseline.
        return CGRect(x: 0, y: -descent, width: imageSize.width, height: imageSize.height)
    }
}
#endif
