import Colors; import Foundation
import InstantPageDocument; import InstantPageRendering
import LoomApp; import LoomTelegram
import PlatformServices; import TelegramCore

extension InstantPageSource {
    func document(theme: InstantPageTheme, ring: PlatformColor) -> [String: Value] {
        document(scale: Platform.current.screens.main?.backingScaleFactor ?? 2, ring: LoomColorHex.clampedSRGB(ring, omittingOpaqueAlpha: true), colors: theme.colors, fonts: theme.fonts)
    }

    func layout(_ widths: Value, theme: InstantPageTheme, inline: Bool = false, shape: ((InstantPageTextItem?) -> Value)? = nil) -> Value {
        let attributes = inline ? theme.textCategories.paragraph : theme.textCategories.table
        let style = InstantPageTextStyleStack(media: inline ? media : [:])
        setupInstantPageTextStyle(style, theme: theme, attributes: attributes)
        var result: [String: Value] = [:]
        for request in widths.asList ?? [] {
            guard case let .record(request) = request, let id = request["id"]?.asString, let width = request["width"]?.asFiniteDouble, width > 0 else { continue }
            if let shape, let i = request["paragraph"]?.asInt, paragraphs.indices.contains(i) {
                let part = request["face"]?.asString ?? "", c = theme.textCategories
                let stack = InstantPageTextStyleStack(buttonsEnabled: part != "summary", media: media), text: RichText, face: InstantPageTextAttributes
                switch paragraphs[i] {
                case let .paragraph(t), let .thinking(t): (text, face) = (t, c.paragraph)
                case let .footer(t): (text, face) = (t, c.caption)
                case let .header(t), let .title(t): (text, face) = (t, c.header)
                case let .subheader(t), let .subtitle(t): (text, face) = (t, c.subheader)
                case let .kicker(t): (text, face) = (t, c.kicker)
                case let .heading(t, level): (text, face) = (t, theme.headingTextAttributes(level: level))
                case let .blockQuote(blocks, caption, _):
                    let value = part == "summary" ? instantPageRichTextFromBlocks(blocks) : caption
                    (text, face) = (value.plainText.isEmpty ? .plain("…") : value, part == "summary" ? c.paragraph : c.caption)
                case let .authorDate(author, date):
                    let day = date == 0 ? "" : SystemLanguage.string(from: Date(timeIntervalSince1970: Double(date)), dateStyle: .long)
                    (text, face) = (day.isEmpty ? author : .concat([author, .plain(" • " + day)]), c.caption)
                default: continue
                }
                setupInstantPageTextStyle(stack, theme: theme, attributes: part == "credit" ? c.credit : face)
                if case .thinking = paragraphs[i] { stack.push(.textColor(theme.panelSecondaryColor)) }
                if part == "title" { stack.push(.semibold) }
                if part == "quoteCaption" || part == "byline" {
                    stack.push(.textColor(theme.quoteAccentColor)); stack.push(.linkColor(theme.quoteAccentColor)); stack.push(.bold)
                    if part == "byline" { stack.push(.fontSize(c.paragraph.font.size)) }
                }
                let measured: (item: InstantPageTextItem?, overflowHeight: CGFloat?)
                if part == "quote" || part == "quoteCaption" {
                    stack.push(.fontSize(15)); stack.push(.lineSpacingFactor(1)); stack.push(.italic)
                    var fit = CGFloat(width)
                    if let pad = request["padding"]?.asFiniteDouble { fit = min(fit, (instantPagePreviewText(text, stack: stack, width: fit).item?.frame.width ?? fit) + CGFloat(pad) - CGFloat(pad)) }
                    else if let body = request["body"]?.asString, case let .record(shape)? = result[body], let w = shape["w"]?.asFiniteDouble { fit = CGFloat(w) }
                    measured = instantPagePreviewText(text, stack: stack, width: max(1, fit), alignment: .center)
                } else { measured = instantPagePreviewText(text, stack: stack, width: CGFloat(width), alignment: part == "tableTitle" ? .center : .natural, lineLimit: part == "summary" ? 3 : 0) }
                result[id] = measured.overflowHeight.map { .record(["imageOverflow": true, "h": .double(Double($0))]) } ?? shape(measured.item)
                continue
            }
            guard let table = tables[id], table.runs.count == table.rows.reduce(0, { $0 + $1.cells.count }) else { continue }
            let layout = layoutInstantPageTable(rtl: page.rtl, rows: table.rows, styleStack: style, bordered: table.bordered, striped: table.striped,
                                                boundingWidth: CGFloat(width), media: media, inlineCompact: inline ? table.compact : nil)
            let border = layout.borderWidth, half = border / 2
            let inset = instantPageTableCellInsets.left / (inline && table.compact ? 2 : 1)
            func points(_ value: CGFloat) -> Value { .double(Double(value)) }
            result[id] = .record([
                "width": points(layout.totalWidth), "height": points(layout.height), "border": points(border),
                "anchors": .record(layout.anchors.mapValues(points)),
                "cells": .list(layout.cells.map { cell in
                    let runs = cell.imageOverflow || (!inline && cell.text == nil) ? Value.list([]) : table.runs[cell.index]
                    var hosted = Value.null
                    if case let .record(first)? = runs.asList?.first, first["needsShape"] == true { hosted = shape?(cell.item) ?? .null }
                    let align = switch cell.alignment { case .left: "leading"; case .center: "center"; case .right: "trailing" }
                    return .record([
                        "x": points(cell.frame.minX - half), "y": points(cell.frame.minY - half), "w": points(cell.frame.width + border), "h": points(cell.frame.height + border),
                        "tx": points(inset + half + (inline ? border : 0)), "ty": points(cell.textY + cell.baselineShift + half), "tw": points(cell.textWidth),
                        "lh": points(cell.lineHeight > 0 ? cell.lineHeight : attributes.font.size * 1.35),
                        "runs": runs, "shape": hosted,
                        "align": .string(align), "filled": .bool(cell.filled), "sides": .int(Int(cell.sides.rawValue)),
                    ])
                }),
            ])
        }
        return .record(result)
    }
}

extension InstantPageTheme {
    private static func hex(_ color: PlatformColor) -> Value {
        .string(LoomColorHex.clampedSRGB(color, omittingOpaqueAlpha: true))
    }

    var colors: Value {
        .record([
            "background": pageBackgroundColor, "text": textCategories.paragraph.color, "secondary": textCategories.caption.color,
            "link": linkColor, "linkBackground": linkHighlightColor, "marker": markerColor,
            "code": codeBlockBackgroundColor, "control": controlColor, "accent": quoteAccentColor,
            "separator": separatorColor, "border": tableBorderColor, "tableHeader": tableHeaderColor,
            "panel": panelBackgroundColor, "panelPrimary": panelPrimaryColor, "panelAccent": panelAccentColor,
            "checkboxForeground": checkboxForeground, "checkboxFill": checkboxFill, "checklistBorder": checklistBorderColor,
            "danger": buttonDangerColor, "success": buttonSuccessColor,
        ].mapValues(Self.hex))
    }

    var fonts: Value {
        func font(_ attributes: InstantPageTextAttributes, mono: Bool = false, size: CGFloat? = nil, color: PlatformColor? = nil) -> Value {
            let stack = InstantPageTextStyleStack()
            setupInstantPageTextStyle(stack, theme: self, attributes: attributes)
            if mono { stack.push(.fontFixed(true)) }
            if let size { stack.push(.fontSize(size)) }
            let face = instantPageText(.plain("x"), styleStack: stack).spans.first?.font
            let ascent = face?.ascender ?? 0, descent = face?.descender ?? 0, height = floor(ascent + descent)
            let factor = size == nil ? CGFloat(Float(attributes.font.lineSpacingFactor)) : 1
            let script = instantPageArabicScriptLineMetrics("ا", font: face, lineAdvance: height + floor(height * factor), ascent: ascent, descent: -descent)
            func points(_ value: CGFloat?) -> Value { value.map { .double(Double($0)) } ?? .null }
            return .record([
                "size": points(size ?? attributes.font.size), "factor": points(factor),
                "arabic": .list([points(script.extraAscent), points(script.extraDescent), points(script.extraLineSpacing)]),
                "weight": .string(attributes.font.weight.rawValue), "serif": .bool(!mono && attributes.font.style == .serif),
                "color": Self.hex(color ?? attributes.color), "ascender": points(face?.ascender), "descender": points(face?.descender),
                "capHeight": points(face?.capHeight), "xHeight": points(face?.xHeight),
            ])
        }
        let c = textCategories
        var result = [
            "kicker": font(c.kicker), "header": font(c.header), "subheader": font(c.subheader),
            "paragraph": font(c.paragraph), "thinking": font(c.paragraph, color: panelSecondaryColor),
            "caption": font(c.caption), "credit": font(c.credit), "table": font(c.table), "article": font(c.article),
            "pullQuote": font(c.paragraph, size: 15), "mono": font(c.paragraph, mono: true),
        ]
        for level in 3 ... 6 { result["h\(level)"] = font(headingTextAttributes(level: Int32(level))) }
        return .record(result)
    }
}
