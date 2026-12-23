import Colors; import Foundation; import LoomCore; import LoomTelegram; import LoomUI; import PlatformServices
import RichTextEditorCore

@available(macOS 12, *)
struct DocumentDecorations: DocumentFacts {
    static let document = RichEditorLoom.requiredDocument("rich.editor.block-decorations")

    struct Block: Encodable, Equatable {
        let id: String
        let kind: String
        let frame: DocumentFrame
        var clip: DocumentFrame?
        var quote: Quote?
        var pullQuote: PullQuote?
        var marker: Marker?
    }

    struct Quote: Encodable, Equatable {
        let collapsed: Bool
        let content: CGFloat
        let line: CGFloat
    }

    struct PullQuote: Encodable, Equatable {
        let height: CGFloat
        let content: CGFloat
    }

    struct Marker: Encodable, Equatable {
        let kind: String
        let level: Int
        let ordinal: Int
        let checked: Bool
        let font: String
        let inset: CGFloat
        let baseline: CGFloat?
        let multiple: CGFloat
        let ascent: CGFloat
        let descent: CGFloat
        let cap: CGFloat
        let step: CGFloat
        let box: CGFloat
    }

    struct Hint: Encodable, Equatable {
        let text: String
        let font: String
        let x: CGFloat
        let y: CGFloat
        var length = 0
        var ownerLength: Int?
        var clip: DocumentFrame?
    }

    let layer: String
    var dark = false
    var blocks: [Block] = []
    var hints: [Hint] = []
}

@available(macOS 12, *)
extension DocumentCanvasSession {
    func refreshDocumentTheme() {
        let host = view.effectiveAppearance
        if let source = documentThemeSource, source.host === host, source.editor == editorAppearance { return }
        documentThemeSource = (editorAppearance, host)
        let codeAccent = editorAppearance.codeAccent ?? editorAppearance.linkColor
        let colors: [String: PlatformColor] = [
            "editorBlockAccent": codeAccent, "editorBlockBody": codeAccent.withAlphaComponent(1),
            "accent": editorAppearance.linkColor, "text": .system(.label), "separator": .system(.secondaryLabel).withAlphaComponent(1),
            "systemBlue": .system(.blue), "editorTableSelection": .system(.blue), "placeholder": .system(.placeholder),
            "editorTableHandleDot": .system(.secondaryLabel), "editorTableHandleDotActive": .system(.textBackground),
            "editorCaret": editorAppearance.caretColor, "editorMarkedText": editorAppearance.defaultForeground,
            "editorCodePlaceholder": editorAppearance.codeLanguagePlaceholder ?? .system(.placeholder)
        ]
        documentTheme = editorAppearance.isDark ? .dark : .light
        documentTheme.colors.merge(colors.mapValues(\.cgColor)) { $1 }
    }

    func prepareDecorations(in viewport: CGRect) {
        var quotes = DocumentDecorations(layer: "quotes"), code = DocumentDecorations(layer: "code", dark: mapper.appearance.isDark)
        var marks = DocumentDecorations(layer: "marks"), hints = DocumentDecorations(layer: "hints"), fonts: [String: LoomFont] = [:]
        decoratedBoxes = []
        func block(_ box: CanvasBlock, _ kind: String) -> DocumentDecorations.Block {
            .init(id: Self.id(box), kind: kind, frame: DocumentFrame(box.frame))
        }
        func addPullQuote(_ box: PullQuoteBox, clip: CGRect? = nil) {
            fonts["author"] = box.authorFont
            let rect = box.authorHintRect
            hints.hints.append(.init(text: quoteAuthorPlaceholderText, font: "author", x: rect.minX + max(0, rect.width - box.authorHintWidth) / 2,
                                     y: rect.minY, length: box.authorLength, ownerLength: box.textLength,
                                     clip: DocumentFrame(clip?.intersection(rect) ?? rect)))
        }
        func collect(_ box: CanvasBlock, clip: CGRect?) {
            let clipFrame = clip.map(DocumentFrame.init)
            if let quote = box as? BlockQuoteBox {
                var next = block(quote, "quote")
                next.clip = clipFrame
                next.quote = .init(collapsed: quote.collapsed, content: quote.children.contentHeight, line: quote.lineHeight)
                quotes.blocks.append(next)
                marks.blocks.append(next)
                decoratedBoxes.append(quote)
                if !quote.collapsed { quote.children.boxes.forEach { collect($0, clip: clip) } }
            } else if let box = box as? CodeBlockBox {
                code.blocks.append(block(box, "code"))
                fonts["captionBlockHeader"] = CodeBlockBox.languageFont
                let origin = box.languageOrigin
                hints.hints.append(.init(text: editorLocalized("RichTextEditor.Placeholder.CodeLanguage", "Language"), font: "captionBlockHeader",
                                         x: origin.x, y: origin.y, length: box.languageLength, clip: clipFrame))
            } else if let table = box as? TableBlockBox {
                let clip = clip ?? table.visibleRect
                table.cells.joined().flatMap(\.boxes).forEach { collect($0, clip: clip) }
            } else if let quote = box as? PullQuoteBox {
                addPullQuote(quote, clip: clip)
            }
        }
        let visible = root.visibleRange(in: viewport)
        let ordinals = listOrdinals(before: visible.upperBound)
        for index in visible {
            if let quote = boxes[index] as? PullQuoteBox {
                var next = block(quote, "pullQuote")
                next.pullQuote = .init(height: quote.quoteOnlyHeight, content: quote.pillContentWidth)
                quotes.blocks.append(next)
                addPullQuote(quote)
            } else if let paragraph = boxes[index] as? BlockBox {
                guard let list = paragraph.listMembership else { continue }
                let font = mapper.styleSheet.font(for: paragraph.style, attributes: .plain), name = "marker-\(paragraph.style.rawValue)"
                fonts[name] = font
                var next = block(paragraph, "marker")
                next.marker = .init(kind: list.marker.rawValue, level: list.level, ordinal: ordinals[index], checked: list.checked == true,
                                    font: name, inset: paragraph.topInset, baseline: paragraph.layout.firstLineBaselineFromTop,
                                    multiple: paragraph.lineHeightMultiple, ascent: font.ascender, descent: font.descender,
                                    cap: font.capHeight, step: StyleSheet.listIndentStep, box: StyleSheet.checkboxSize)
                marks.blocks.append(next)
                decoratedBoxes.append(paragraph)
            } else {
                collect(boxes[index], clip: nil)
            }
        }
        for draw in placeholderDraws(in: viewport) {
            let name = "hint-\(draw.style.rawValue)"
            fonts[name] = mapper.styleSheet.font(for: draw.style, attributes: .plain)
            hints.hints.append(.init(text: draw.text, font: name, x: draw.origin.x, y: draw.origin.y))
        }
        var quoteTheme = documentTheme, markTheme = documentTheme
        for key in ["editorBlockAccent", "editorBlockBody"] { quoteTheme.colors[key] = documentTheme.colors["systemBlue"] }
        markTheme.nativeFonts = fonts
        var hintTheme = markTheme
        hintTheme.colors["text"] = documentTheme.colors["placeholder"]
        decorations.quotes.prepare(quotes, size: bounds.size, theme: quoteTheme)
        decorations.code.prepare(code, size: bounds.size, theme: documentTheme)
        decorations.marks.prepare(marks, size: bounds.size, theme: markTheme)
        decorations.hints.prepare(hints, size: bounds.size, theme: hintTheme)
    }

    private static func id(_ box: CanvasBlock) -> String { String(UInt(bitPattern: ObjectIdentifier(box))) }

    func decorationFrame(_ part: String, of box: CanvasBlock) -> CGRect? {
        decorations.marks.frame(of: "\(part)-\(Self.id(box))")
    }

    private func decorationHits(at point: CGPoint) -> [CanvasBlock] {
        decoratedBoxes.filter {
            $0.frame.minY - 8 <= point.y && point.y <= $0.frame.maxY + 8
                && decorationFrame("hit", of: $0)?.contains(point) == true
        }
    }

    func checklistBox(atCanvasPoint point: CGPoint) -> BlockBox? {
        decorationHits(at: point).lazy.compactMap { $0 as? BlockBox }.first
    }

    func quoteToggle(at point: CGPoint) -> BlockQuoteBox? {
        decorationHits(at: point).lazy.compactMap { $0 as? BlockQuoteBox }.last
    }
}

@available(macOS 12, *)
extension DocumentCanvasSession {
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
            text = editorLocalized(key, fallback)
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
