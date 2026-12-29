import Foundation; import LoomCore
import RichTextEditorCore

@available(macOS 12, *)
extension DocumentEditor {
    static func regionIsCode(_ ref: TextNodeRef) -> Bool {
        switch ref {
        case .code, .codeLanguage: return true
        default: return false
        }
    }

    func caretIsInCodeRegion() -> Bool {
        guard let (region, _) = leafRegion(containingGlobal: head) else { return false }
        return Self.regionIsCode(region.ref)
    }

    public func insertEmoji(id: String, altText: String?) {
        insertInlineAtom { typing in
            let ref = EmojiRef(id: id, instanceID: BlockID.generate().rawValue, altText: altText)
            var attrs = typing
            let font = LoomFont.attribute(attrs[.font]) ?? LoomFont.systemFont(ofSize: LoomFont.systemFontSize)
            attrs[.attachment] = EmojiTextAttachment(ref: ref, scale: mapper.emojiScale,
                                                     renderBoost: mapper.emojiRenderBoost(forFont: font)).attribute
            return attrs
        }
    }
}
