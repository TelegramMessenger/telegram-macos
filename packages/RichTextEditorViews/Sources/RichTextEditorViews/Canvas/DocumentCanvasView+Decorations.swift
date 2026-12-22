import AppKit
import LoomCore
import LoomUI
import RichTextEditorCore

@available(macOS 12, *)
extension DocumentCanvasSession {
    static let decorationDocument = RichEditorLoom.requiredDocument("rich.editor.block-decorations")

    struct Decorations {
        var below: [Value] = []
        var above: [Value] = []
        var size = CGSize.zero
        var colors: [String: CGColor] = [:]
        var fonts: [String: NSFont] = [:]
        var dark = false
    }

    func prepareDecorations(in viewport: CGRect) {
        let codeAccent = mapper.appearance.codeAccent ?? mapper.appearance.linkColor
        var next = Decorations(size: bounds.size, colors: [
            "editorBlockAccent": codeAccent.cgColor, "editorBlockBody": codeAccent.withAlphaComponent(1).cgColor,
            "accent": editorAppearance.linkColor.cgColor, "text": NSColor.labelColor.cgColor,
            "separator": NSColor.secondaryLabelColor.withAlphaComponent(1).cgColor, "systemBlue": NSColor.systemBlue.cgColor
        ], dark: mapper.appearance.isDark)
        decoratedBoxes = []
        func add(_ box: CanvasBlock, _ kind: String, _ facts: [String: Value] = [:]) {
            let block = Value.record(facts.merging(Self.record(box.frame)) { $1 }
                .merging(["id": .string(Self.id(box)), "kind": .string(kind)]) { $1 })
            if kind != "marker" { next.below.append(block) }
            guard kind == "marker" || kind == "quote" else { return }
            next.above.append(block)
            decoratedBoxes.append(box)
        }
        func collect(_ box: CanvasBlock, clip: CGRect?) {
            if let quote = box as? BlockQuoteBox {
                add(quote, "quote", ["collapsed": .bool(quote.collapsed), "content": .double(quote.children.contentHeight),
                                     "line": .double(quote.lineHeight), "clip": clip.map { .record(Self.record($0)) } ?? .null])
                if !quote.collapsed { quote.children.boxes.forEach { collect($0, clip: clip) } }
            } else if box is CodeBlockBox {
                add(box, "code")
            } else if let table = box as? TableBlockBox {
                let clip = clip ?? table.visibleRect
                table.cells.joined().flatMap(\.boxes).forEach { collect($0, clip: clip) }
            }
        }
        let visible = root.visibleRange(in: viewport)
        let ordinals = listOrdinals(before: visible.upperBound)
        for index in visible {
            if let quote = boxes[index] as? PullQuoteBox {
                add(quote, "pullQuote", ["quoteHeight": .double(quote.quoteOnlyHeight), "content": .double(quote.pillContentWidth),
                                         "padding": .double(PullQuoteBox.horizontalPadding)])
            } else if let paragraph = boxes[index] as? BlockBox {
                guard let list = paragraph.listMembership else { continue }
                let font = mapper.styleSheet.font(for: paragraph.style, attributes: .plain), name = "marker-\(paragraph.style.rawValue)"
                next.fonts[name] = font
                add(paragraph, "marker", [
                    "marker": .string(list.marker.rawValue), "level": .int(list.level), "ordinal": .int(ordinals[index]),
                    "checked": .bool(list.checked == true), "font": .string(name), "inset": .double(paragraph.topInset),
                    "baseline": paragraph.layout.firstLineBaselineFromTop.map { .double($0) } ?? .null,
                    "multiple": .double(paragraph.lineHeightMultiple), "ascent": .double(font.ascender),
                    "descent": .double(font.descender), "cap": .double(font.capHeight),
                    "step": .double(StyleSheet.listIndentStep), "box": .double(StyleSheet.checkboxSize)
                ])
            } else {
                collect(boxes[index], clip: nil)
            }
        }
        let previous = decorations
        decorations = next
        var theme = next.dark ? LoomTheme.dark : LoomTheme.light
        theme.colors.merge(next.colors) { $1 }
        func prepare(_ ink: LoomContextInk, _ part: KeyPath<Decorations, [Value]>, over: Bool) {
            guard next[keyPath: part] != previous[keyPath: part] || next.size != previous.size || next.colors != previous.colors
                    || next.dark != previous.dark || over && next.fonts != previous.fonts else { return }
            ink.prepare(state: ["blocks": .list(next[keyPath: part]), "over": .bool(over), "dark": .bool(next.dark)],
                        size: next.size, theme: theme, fonts: over ? next.fonts : [:])
        }
        prepare(decorationsBelow, \.below, over: false)
        prepare(decorationsAbove, \.above, over: true)
    }

    private static func id(_ box: CanvasBlock) -> String { String(UInt(bitPattern: ObjectIdentifier(box))) }

    private static func record(_ rect: CGRect) -> [String: Value] {
        ["x": .double(rect.minX), "y": .double(rect.minY), "width": .double(rect.width), "height": .double(rect.height)]
    }

    func decorationFrame(_ part: String, of box: CanvasBlock) -> CGRect? {
        decorationsAbove.geometry(of: "\(part)-\(Self.id(box))")?.frame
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

    static func plan(for boxes: ArraySlice<CanvasBlock>, anchor: Int, head: Int, styleSheet: StyleSheet) -> [DocumentCanvasSession.PlaceholderDraw] {
        guard let runtime else { return [] }
        let facts = boxes.compactMap(Self.facts)
        guard runtime.handle("plan", [.list(facts), .int(anchor), .int(head)]),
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

    private func placeholderDraws(visible range: Range<Int>) -> [PlaceholderDraw] {
        DocumentPlaceholderPresentation.plan(for: boxes[range], anchor: anchor, head: head, styleSheet: mapper.styleSheet)
    }

    func placeholderPaint(in viewport: CGRect) -> [LoomContextPaint] {
        placeholderDraws(in: viewport).map { item in
            let text = LoomCoreTextBackend.Label(item.text, font: item.font, color: .placeholderTextColor)
            return .text(LoomContextText(text, at: item.origin))
        }
    }
}
