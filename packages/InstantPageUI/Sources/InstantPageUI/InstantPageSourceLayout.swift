import Colors; import Foundation
import InstantPageDocument
import InstantPageRendering
import LoomCore; import LoomTelegram
import LoomUI
import TelegramCore

extension InstantPageSource {
    func document(theme: InstantPageTheme, ring: PlatformColor) -> [String: Value] {
        document(scale: System.backingScale, ring: LoomColorHex.clampedSRGB(ring, omittingOpaqueAlpha: true), colors: theme.colors, fonts: theme.fonts)
    }

    func layout(_ widths: Value, theme: InstantPageTheme) -> Value {
        let attributes = theme.textCategories.table
        let style = InstantPageTextStyleStack()
        style.push(.textColor(attributes.color))
        style.push(.markerColor(theme.markerColor))
        style.push(.linkColor(theme.linkColor))
        style.push(.linkMarkerColor(theme.linkHighlightColor))
        style.push(.fontSerif(attributes.font.style == .serif))
        style.push(.fontSize(attributes.font.size))
        style.push(.lineSpacingFactor(attributes.font.lineSpacingFactor))
        var result: [String: Value] = [:]
        for request in widths.asList ?? [] {
            guard case let .record(request) = request, let id = request["id"]?.asString, let width = request["width"]?.asDouble, let table = tables[id] else { continue }
            let layout = layoutInstantPageTable(rtl: page.rtl, rows: table.rows, styleStack: style, bordered: table.bordered, striped: table.striped,
                                                boundingWidth: CGFloat(width), media: media, webpage: webPage)
            let border = layout.borderWidth, half = border / 2
            func points(_ value: CGFloat) -> Value { .double(Double(value)) }
            result[id] = .record([
                "width": points(layout.totalWidth), "height": points(layout.height), "border": points(border),
                "anchors": .record(LoomRecord(layout.anchors.mapValues { points($0.0) })),
                "cells": .list(layout.cells.map { cell in
                    let align = switch cell.alignment { case .left: "leading"; case .center: "center"; case .right: "trailing" }
                    return .record([
                        "x": points(cell.frame.minX - half), "y": points(cell.frame.minY - half), "w": points(cell.frame.width + border), "h": points(cell.frame.height + border),
                        "tx": points(instantPageTableCellInsets.left + half), "ty": points(cell.textY + cell.baselineShift + half), "tw": points(cell.textWidth),
                        "lh": points(cell.lineHeight > 0 ? cell.lineHeight : attributes.font.size * 1.35),
                        "runs": cell.text.map { InstantPageRuns($0, media: media).value } ?? .list([]),
                        "align": .string(align), "filled": .bool(cell.filled), "sides": .int(Int(cell.sides.rawValue)),
                    ])
                }),
            ])
        }
        return .record(LoomRecord(result))
    }
}

extension InstantPageTheme {
    private static func hex(_ color: PlatformColor) -> Value {
        .string(LoomColorHex.clampedSRGB(color, omittingOpaqueAlpha: true))
    }

    var colors: Value {
        .record([
            "background": Self.hex(pageBackgroundColor),
            "text": Self.hex(textCategories.paragraph.color),
            "secondary": Self.hex(textCategories.caption.color),
            "link": Self.hex(linkColor),
            "linkBackground": Self.hex(linkHighlightColor),
            "marker": Self.hex(markerColor),
            "code": Self.hex(codeBlockBackgroundColor),
            "control": Self.hex(controlColor),
            "accent": Self.hex(quoteAccentColor),
            "separator": Self.hex(separatorColor),
            "border": Self.hex(tableBorderColor),
            "tableHeader": Self.hex(tableHeaderColor),
            "panel": Self.hex(panelBackgroundColor),
            "panelPrimary": Self.hex(panelPrimaryColor),
            "panelAccent": Self.hex(panelAccentColor),
            "checkboxForeground": Self.hex(checkboxForeground),
            "checklistBorder": Self.hex(checklistBorderColor),
        ])
    }

    private static func font(_ attributes: InstantPageTextAttributes, name: String? = nil, size: CGFloat? = nil, factor: CGFloat? = nil) -> Value {
        let size = size ?? attributes.font.size
        let serif = attributes.font.style == .serif
        let metrics = (name ?? (serif ? "Georgia" : nil)).flatMap { LoomFont.named($0, size: size) } ?? .systemFont(ofSize: size)
        let weight: String
        switch attributes.font.weight {
        case .regular: weight = "regular"
        case .medium: weight = "medium"
        case .semibold: weight = "semibold"
        }
        return .record([
            "size": .double(Double(size)),
            "factor": .double(Double(factor ?? attributes.font.lineSpacingFactor)),
            "weight": .string(weight),
            "serif": .bool(serif && name == nil),
            "ascender": .double(Double(metrics.ascender)),
            "descender": .double(Double(metrics.descender)),
            "capHeight": .double(Double(metrics.capHeight)),
            "xHeight": .double(Double(metrics.xHeight)),
            "color": hex(attributes.color),
        ])
    }

    var fonts: Value {
        let categories = textCategories
        var result: [String: Value] = [
            "kicker": Self.font(categories.kicker),
            "header": Self.font(categories.header),
            "subheader": Self.font(categories.subheader),
            "paragraph": Self.font(categories.paragraph),
            "caption": Self.font(categories.caption),
            "credit": Self.font(categories.credit),
            "table": Self.font(categories.table),
            "article": Self.font(categories.article),
            "pullQuote": Self.font(categories.paragraph, size: 15, factor: 1),
            "mono": Self.font(categories.paragraph, name: "Menlo"),
        ]
        for level in 3 ... 6 {
            result["h\(level)"] = Self.font(headingTextAttributes(level: Int32(level), link: false))
        }
        return .record(LoomRecord(result))
    }
}
