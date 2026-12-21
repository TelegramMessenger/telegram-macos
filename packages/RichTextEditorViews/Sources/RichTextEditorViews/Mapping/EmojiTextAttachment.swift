import AppKit
import RichTextEditorCore

@available(macOS 12, *)
final class EmojiTextAttachment: NSTextAttachment {
    let ref: EmojiRef
    let scale: CGFloat
    let renderBoost: CGFloat
    private static let spacerImage = NSImage(size: CGSize(width: 1, height: 1), flipped: false) { _ in true }

    init(ref: EmojiRef, scale: CGFloat, renderBoost: CGFloat = 0) {
        self.ref = ref; self.scale = scale; self.renderBoost = renderBoost
        super.init(data: nil, ofType: nil)
        self.image = Self.spacerImage
    }
    required convenience init?(coder: NSCoder) { fatalError("init(coder:) not used") }
    override func attachmentBounds(for attributes: [NSAttributedString.Key: Any], location: NSTextLocation,
                                   textContainer: NSTextContainer?, proposedLineFragment: CGRect, position: CGPoint) -> CGRect {
        let font = (attributes[.font] as? NSFont) ?? NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let side = (font.ascender - font.descender) * scale
        return CGRect(x: 0, y: font.descender, width: side, height: side)
    }
}
