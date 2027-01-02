import Foundation; import LoomApp; import LoomTelegram
import RichTextEditorCore

@available(macOS 12, *)
extension DocumentEditor {
    private struct PlaceholderFacts: LoomEncodableRecord {
        let kind: String
        var style: String?
        let length: Int
        var list: String?
        var alignment: String?
        var firstLineIndent: Double?
        var start: Int?
        let x: CGFloat
        let y: CGFloat
        let insetY: CGFloat
        var mediaHeight: CGFloat?
        var gap: CGFloat?
    }

    struct PlaceholderDraw: LoomArgument {
        let text: String
        let origin: CGPoint
        let style: ParagraphStyleName

        init?(loomArgument value: Value) {
            guard case let .record(fields) = value, let style = fields["font"]?.asString.flatMap(ParagraphStyleName.init(rawValue:)),
                  let key = fields["key"]?.asString, let fallback = fields["fallback"]?.asString,
                  let x = fields["x"]?.asFiniteDouble, let y = fields["y"]?.asFiniteDouble else { return nil }
            self.style = style
            text = RichTextEditorView.localize(key, fallback)
            origin = CGPoint(x: x, y: y)
        }
    }

    func placeholderDraws(in dirtyRect: NSRect? = nil, forAccessibility: Bool = false) -> [PlaceholderDraw] {
        let visible = dirtyRect.map { root.visibleRange(in: $0) } ?? boxes.indices
        let facts = boxes[visible].compactMap { box -> PlaceholderFacts? in
            if let paragraph = box as? BlockBox {
                return .init(kind: "paragraph", style: paragraph.style.rawValue, length: paragraph.layout.length,
                             list: paragraph.listMembership?.marker.rawValue, alignment: paragraph.paragraphAttributes.alignment.rawValue,
                             firstLineIndent: paragraph.paragraphAttributes.firstLineIndent, start: paragraph.textStart, x: box.frame.minX, y: box.frame.minY, insetY: paragraph.topInset)
            }
            guard let media = box as? CaptionedMediaBlock else { return nil }
            return .init(kind: "caption", length: media.caption.length, x: box.frame.minX, y: box.frame.minY,
                         insetY: type(of: media).verticalInset, mediaHeight: media.mediaAreaHeight, gap: type(of: media).captionGap)
        }
        return RichEditorLoom.evaluate("rich.editor.placeholder", "plan", [facts, anchor, head, forAccessibility], output: "draws") ?? []
    }
}
