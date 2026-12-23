import AppKit
import LoomCore
import LoomUI
import RichTextEditorCore

@available(macOS 12, *)
extension DocumentCanvasSession {

    func prepareContextualBlockBackgrounds() {
        var quotes: [CGRect] = []
        var code: [CGRect] = []
        func collect(_ box: CanvasBlock) {
            if let quote = box as? BlockQuoteBox {
                quotes.append(quote.frame)
                for child in quote.children.boxes { collect(child) }
            } else if let codeBox = box as? CodeBlockBox {
                code.append(codeBox.frame)
            } else if let table = box as? TableBlockBox {
                for row in table.cells {
                    for cell in row {
                        for child in cell.boxes { collect(child) }
                    }
                }
            }
        }
        for box in boxes { collect(box) }
        guard !quotes.isEmpty || !code.isEmpty else {
            contextualBackgrounds = nil
            return
        }
        let background = contextualBackgrounds ?? DocumentBlockBackgroundInk()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            background.prepare(quotes: quotes, code: code, size: bounds.size,
                               accent: mapper.appearance.codeAccent ?? mapper.appearance.linkColor,
                               dark: mapper.appearance.isDark)
        }
        contextualBackgrounds = background
    }

    func blockquotePaint(in viewport: CGRect) -> [LoomContextPaint] {
        var paint: [LoomContextPaint] = []
        if let quote = contextualBackgrounds?.quotePaint { paint.append(quote) }
        paint.append(contentsOf: pullQuotePaint(in: viewport))
        if let code = contextualBackgrounds?.codePaint { paint.append(code) }
        return paint
    }

    func pullQuotePaint(in viewport: CGRect) -> [LoomContextPaint] {
        let quotes: [DocumentPullQuoteInk.Quote] = root.visibleRange(in: viewport).compactMap { index in
            guard let quote = boxes[index] as? PullQuoteBox, quote.frame.intersects(viewport) else { return nil }
            return .init(frame: quote.frame, quoteHeight: quote.quoteOnlyHeight, contentWidth: quote.pillContentWidth)
        }
        return pullQuoteInk.paint(quotes, size: bounds.size, dark: mapper.appearance.isDark).map { [$0] } ?? []
    }
}

@available(macOS 12, *)
private enum DocumentPlaceholderPresentation {
    private static let document = RichEditorLoom.document("rich.editor.placeholder")

    private static var runtime: LoomRuntime? {
        let storage = Thread.current.threadDictionary
        let key = "RichTextEditor.placeholder"
        if let runtime = storage[key] as? LoomRuntime { return runtime }
        guard let document else { return nil }
        let runtime = LoomRuntime(document: document, trust: .app)
        storage[key] = runtime
        return runtime
    }

    static func plan(for boxes: ArraySlice<CanvasBlock>, anchor: Int, head: Int, styleSheet: StyleSheet,
                     forAccessibility: Bool) -> [DocumentCanvasSession.PlaceholderDraw] {
        guard let runtime else { return [] }
        let facts = boxes.compactMap(Self.facts)
        guard runtime.handle("plan", [.list(facts), .int(anchor), .int(head), .bool(forAccessibility)]),
              let output = runtime.value(of: "draws")?.asList else { return [] }
        return output.compactMap { draw in
            guard case let .record(fields) = draw,
                  let font = fields["font"]?.asString.flatMap(ParagraphStyleName.init(rawValue:)),
                  let key = fields["key"]?.asString, let fallback = fields["fallback"]?.asString,
                  let x = fields["x"]?.asFiniteDouble, let y = fields["y"]?.asFiniteDouble else { return nil }
            return DocumentCanvasSession.PlaceholderDraw(text: editorLocalized(key, fallback), origin: CGPoint(x: x, y: y),
                                                       font: styleSheet.font(for: font, attributes: .plain))
        }
    }

    private static func facts(_ box: CanvasBlock) -> Value? {
        let frame = box.frame
        if let paragraph = box as? BlockBox {
            return .record([
                "kind": .string("paragraph"), "style": .string(paragraph.style.rawValue), "length": .int(paragraph.layout.length),
                "list": paragraph.listMembership.map { .string($0.marker.rawValue) } ?? .null,
                "alignment": .string(paragraph.paragraphAttributes.alignment.rawValue),
                "firstLineIndent": .double(paragraph.paragraphAttributes.firstLineIndent), "start": .int(paragraph.textStart),
                "x": .double(frame.minX), "y": .double(frame.minY), "insetY": .double(paragraph.topInset)
            ])
        }
        if let media = box as? CaptionedMediaBlock {
            return .record([
                "kind": .string("caption"), "length": .int(media.caption.length), "x": .double(frame.minX), "y": .double(frame.minY),
                "insetY": .double(type(of: media).verticalInset), "mediaHeight": .double(media.mediaAreaHeight), "gap": .double(type(of: media).captionGap)
            ])
        }
        return nil
    }
}

@available(macOS 12, *)
extension DocumentCanvasSession {
    struct PlaceholderDraw { let text: String; let origin: CGPoint; let font: NSFont }

    func placeholderDraws(in dirtyRect: NSRect? = nil) -> [PlaceholderDraw] {
        let range = dirtyRect.map { root.visibleRange(in: $0) } ?? boxes.indices
        return placeholderDraws(visible: range)
    }

    func placeholderDraws(visible range: Range<Int>, forAccessibility: Bool = false) -> [PlaceholderDraw] {
        DocumentPlaceholderPresentation.plan(for: boxes[range], anchor: anchor, head: head, styleSheet: mapper.styleSheet,
                                             forAccessibility: forAccessibility)
    }

    func placeholderPaint(in viewport: CGRect) -> [LoomContextPaint] {
        placeholderDraws(in: viewport).map { item in
            let text = placeholderLabel(item.text, font: item.font)
            return .text(LoomContextText(text, at: item.origin))
        }
    }
}
