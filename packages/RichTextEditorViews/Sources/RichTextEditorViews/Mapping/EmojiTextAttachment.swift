import Foundation
import LoomCore
import PlatformServices
import RichTextEditorCore

@available(macOS 12, *)
final class EmojiTextAttachment: PlatformTextAttachment {
    let ref: EmojiRef
    let scale: CGFloat
    let renderBoost: CGFloat
    let attachmentImage: AnyObject? = nil

    init(ref: EmojiRef, scale: CGFloat, renderBoost: CGFloat = 0) {
        self.ref = ref; self.scale = scale; self.renderBoost = renderBoost
    }

    func attachmentBounds(for attributes: [NSAttributedString.Key: Any]) -> CGRect {
        let font = LoomFont.attribute(attributes[.font]) ?? .systemFont(ofSize: LoomFont.systemFontSize)
        let side = (font.ascender - font.descender) * scale
        return CGRect(x: 0, y: font.descender, width: side, height: side)
    }
}
