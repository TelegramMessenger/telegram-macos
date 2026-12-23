import Foundation
import LoomCore
import LoomUI
import PlatformServices
import RichTextEditorCore

@available(macOS 12, *)
final class DocumentBlockBackgroundInk {
    private static let document = RichEditorLoom.requiredDocument("rich.editor.block-backgrounds")

    private struct Input: Equatable {
        let boxes: [CGRect]
        let size: CGSize
        let accent: CGColor
        let body: CGColor
        let dark: Bool
    }

    private typealias Prepared = (input: Input, ink: LoomContextInk)
    private var quotes: Prepared?
    private var code: Prepared?

    func prepare(quotes: [CGRect], code: [CGRect], size: CGSize, accent: LoomColor, dark: Bool) {
        let quoteAccent = Platform.current.application.systemColor(.blue, appearance: nil).cgColor
        self.quotes = prepare(self.quotes, input: Input(boxes: quotes, size: size, accent: quoteAccent,
                                                       body: quoteAccent, dark: false), quote: true)
        self.code = prepare(self.code, input: Input(boxes: code, size: size, accent: accent,
                                                   body: accent.copy(alpha: 1) ?? accent, dark: dark), quote: false)
    }

    var quotePaint: LoomContextPaint? { quotes.map { .prepared($0.ink) } }

    var codePaint: LoomContextPaint? { code.map { .prepared($0.ink) } }

    private func prepare(_ previous: Prepared?, input: Input, quote: Bool) -> Prepared? {
        guard !input.boxes.isEmpty else { return nil }
        if previous?.input == input { return previous }
        let ink = previous?.ink ?? LoomContextInk(document: Self.document)
        let blocks = input.boxes.enumerated().map { index, rect in
            Value.record([
                "id": .int(index), "x": .double(rect.minX), "y": .double(rect.minY),
                "width": .double(rect.width), "height": .double(rect.height),
            ])
        }
        var theme = input.dark ? LoomTheme.dark : LoomTheme.light
        theme.colors["editorBlockAccent"] = input.accent
        theme.colors["editorBlockBody"] = input.body
        ink.prepare(state: ["blocks": .list(blocks), "quote": .bool(quote), "dark": .bool(input.dark)],
                    size: input.size, theme: theme)
        return (input, ink)
    }
}

@available(macOS 12, *)
final class DocumentPullQuoteInk {
    private static let document = RichEditorLoom.requiredDocument("rich.editor.pull-quotes")

    struct Quote: Equatable {
        let frame: CGRect
        let quoteHeight: CGFloat
        let contentWidth: CGFloat
    }

    private struct Input: Equatable {
        let quotes: [Quote]
        let size: CGSize
        let dark: Bool
    }

    private var input: Input?
    private lazy var ink = LoomContextInk(document: Self.document)

    func paint(_ quotes: [Quote], size: CGSize, dark: Bool) -> LoomContextPaint? {
        guard !quotes.isEmpty else { return nil }
        let next = Input(quotes: quotes, size: size, dark: dark)
        if next != input {
            input = next
            let records = quotes.enumerated().map { index, quote in
                Value.record([
                    "id": .int(index), "x": .double(quote.frame.minX), "y": .double(quote.frame.minY),
                    "width": .double(quote.frame.width), "height": .double(quote.frame.height),
                    "quoteHeight": .double(quote.quoteHeight), "content": .double(quote.contentWidth),
                    "padding": .double(PullQuoteBox.horizontalPadding),
                ])
            }
            ink.prepare(state: ["quotes": .list(records)], size: size, theme: dark ? LoomTheme.dark : LoomTheme.light)
        }
        return .prepared(ink)
    }
}

@available(macOS 12, *)
final class DocumentTableFrameInk {
    private static let document = RichEditorLoom.requiredDocument("rich.editor.table-frame")

    struct Cell: Equatable {
        let rect: CGRect
        let color: RGBAColor
    }

    struct Geometry: Equatable {
        let width: CGFloat
        let height: CGFloat
        let border: CGFloat
        let headerHeight: CGFloat
        let cells: [Cell]
        let verticals: [CGFloat]
        let horizontals: [CGFloat]
        let dark: Bool
    }

    private var geometry: Geometry?
    private lazy var under = LoomContextInk(document: Self.document)
    private lazy var over = LoomContextInk(document: Self.document)

    func paint(_ next: Geometry) -> (under: LoomContextPaint, over: LoomContextPaint) {
        if next != geometry {
            geometry = next
            func hex(_ color: RGBAColor) -> String {
                let channels = [color.red, color.green, color.blue, color.alpha].map { Int((min(1, max(0, $0)) * 255).rounded()) }
                return "#" + channels.map { String(format: "%02X", $0) }.joined()
            }
            let table: Value = .record([
                "width": .double(next.width), "height": .double(next.height), "border": .double(next.border),
                "headerHeight": .double(next.headerHeight),
                "cells": .list(next.cells.enumerated().map { index, cell in
                    .record(["id": .int(index), "x": .double(cell.rect.minX), "y": .double(cell.rect.minY),
                             "w": .double(cell.rect.width), "h": .double(cell.rect.height), "color": .string(hex(cell.color))])
                }),
                "verticals": .list(next.verticals.enumerated().map { .record(["id": .int($0), "x": .double($1)]) }),
                "horizontals": .list(next.horizontals.enumerated().map { .record(["id": .int($0), "y": .double($1)]) }),
            ])
            let size = CGSize(width: ceil(next.width) + 1, height: ceil(next.height) + 1)
            let theme = next.dark ? LoomTheme.dark : LoomTheme.light
            under.prepare(state: ["over": .bool(false), "table": table], size: size, theme: theme)
            over.prepare(state: ["over": .bool(true), "table": table], size: size, theme: theme)
        }
        return (.prepared(under), .prepared(over))
    }
}
