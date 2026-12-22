import Cocoa
import XCTest
import Postbox
import TelegramCore
import InAppSettings
@testable import InstantPageRendering

final class InstantPageMixedStyleLayoutTests: XCTestCase {
    private let article: [InstantPageBlock] = [
        .header(.concat([.plain("Mill "), .bold(.plain("Notes"))])),
        .paragraph(.concat([
            .plain("The wheel turned while "),
            .bold(.concat([.plain("oak"), .italic(.plain("en gears"))])),
            .plain(" hummed beside "),
            .fixed(.plain("rpm=48")),
            .plain(". Steam left H"),
            .subscript(.plain("2")),
            .plain("O and the lift followed x"),
            .superscript(.plain("2")),
            .plain(" along a sentence long enough to wrap across the column more than once at both reader sizes."),
        ])),
        .heading(text: .concat([.plain("After the "), .italic(.plain("flood"))]), level: 3),
    ]

    private func theme(size: CGFloat) -> InstantPageTheme {
        let base = instantPageThemeForType(.light, settings: InstantViewAppearance.defaultSettings)
        let scale = size / 17.0
        return base.withUpdatedFontStyles(sizeMultiplier: scale, forceSerif: false)
    }

    private func stack(theme: InstantPageTheme, attributes: InstantPageTextAttributes) -> InstantPageTextStyleStack {
        let stack = InstantPageTextStyleStack()
        stack.push(.textColor(attributes.color))
        stack.push(.markerColor(theme.markerColor))
        stack.push(.linkColor(theme.linkColor))
        stack.push(.linkMarkerColor(theme.linkHighlightColor))
        stack.push(.fontSerif(attributes.font.style == .serif))
        switch attributes.font.weight {
        case .regular: break
        case .medium: stack.push(.medium)
        case .semibold: stack.push(.semibold)
        }
        stack.push(.fontSize(attributes.font.size))
        stack.push(.lineSpacingFactor(attributes.font.lineSpacingFactor))
        if attributes.underline { stack.push(.underline) }
        return stack
    }

    private func attributes(theme: InstantPageTheme, block: InstantPageBlock) -> (RichText, InstantPageTextAttributes)? {
        switch block {
        case let .header(text): return (text, theme.textCategories.attributes(type: .header, link: false))
        case let .paragraph(text): return (text, theme.textCategories.attributes(type: .paragraph, link: false))
        case let .heading(text, level): return (text, theme.headingTextAttributes(level: level, link: false))
        default: return nil
        }
    }

    private func lines(_ item: InstantPageTextItem) -> (starts: [Int], baselines: [CGFloat]) {
        return (item.lines.map(\.range.location), item.lines.map(\.frame.maxY))
    }

    private func layout(_ text: InstantPageText, stack: InstantPageTextStyleStack, width: CGFloat) throws -> InstantPageTextItem {
        let item = layoutTextItemWithString(text, boundingWidth: width, offset: .zero, trueLineBox: true, lineMetrics: InstantPageTextLineMetrics(styleStack: stack)).0
        return try XCTUnwrap(item)
    }

    private func previousFont(items: [InstantPageTextStyle<NSColor>]) -> (NSFont?, CGFloat?, Bool, Bool, NSColor?, CGFloat?) {
        var fontSize: CGFloat?
        var fontSerif: Bool?
        var fontFixed: Bool?
        var bold = false, semibold = false, medium = false, italic = false
        var strikethrough = false
        var underline: Bool?
        var color: NSColor?
        var lineSpacingFactor: CGFloat?
        var baselineOffset: CGFloat?
        var linkColor: NSColor?
        var linkMarkerColor: NSColor?
        var link: Bool?
        for item in items.reversed() {
            switch item {
            case let .fontSize(value): fontSize = fontSize ?? value
            case let .fontSerif(value): fontSerif = fontSerif ?? value
            case let .fontFixed(value): fontFixed = fontFixed ?? value
            case .bold: bold = true
            case .semibold: semibold = true
            case .medium: medium = true
            case .italic: italic = true
            case .strikethrough: strikethrough = true
            case .underline: underline = underline ?? true
            case let .textColor(value): color = color ?? value
            case let .lineSpacingFactor(value): lineSpacingFactor = lineSpacingFactor ?? value
            case .subscript:
                if baselineOffset == nil {
                    baselineOffset = 0.35
                    underline = false
                }
            case .superscript:
                if baselineOffset == nil { baselineOffset = -0.35 }
            case let .linkColor(value): linkColor = linkColor ?? value
            case let .linkMarkerColor(value): linkMarkerColor = linkMarkerColor ?? value
            case let .link(instant): link = link ?? instant
            default: break
            }
        }
        var parsedFontSize = fontSize ?? 16.0
        var baseline: CGFloat?
        if let baselineOffset {
            baseline = round(parsedFontSize * baselineOffset)
            parsedFontSize = round(parsedFontSize * 0.85)
        }
        let font: NSFont?
        if fontSerif == true, semibold || medium {
            let weightedFace: NSFont.Weight = semibold ? .semibold : .medium
            font = NSFont.serif(parsedFontSize, weight: bold ? .bold : weightedFace, italic: italic)
        } else if fontSerif == true || fontFixed == true {
            let fontName: String
            switch (fontSerif == true, bold, italic) {
            case (true, true, true): fontName = "Georgia-BoldItalic"
            case (true, true, false): fontName = "Georgia-Bold"
            case (true, false, true): fontName = "Georgia-Italic"
            case (true, false, false): fontName = "Georgia"
            case (false, true, true): fontName = "Menlo-BoldItalic"
            case (false, true, false): fontName = "Menlo-Bold"
            case (false, false, true): fontName = "Menlo-Italic"
            case (false, false, false): fontName = "Menlo"
            }
            font = NSFont(name: fontName, size: parsedFontSize)
        } else {
            let baseFont: NSFont
            switch (bold, semibold, medium) {
            case (true, _, _): baseFont = NSFont.bold(parsedFontSize)
            case (_, true, _): baseFont = NSFont.semibold(parsedFontSize)
            case (_, _, true): baseFont = NSFont.medium(parsedFontSize)
            default: baseFont = NSFont.normal(parsedFontSize)
            }
            font = italic ? NSFontManager.shared.convert(baseFont, toHaveTrait: .italicFontMask) : baseFont
        }
        let ink = link != nil ? linkColor ?? color : color
        return (font, baseline, underline == true, strikethrough, ink, lineSpacingFactor)
    }

    private func previousText(_ rich: RichText, items: [InstantPageTextStyle<NSColor>]) -> InstantPageText {
        var items = items
        func walk(_ rich: RichText) -> InstantPageText {
            switch rich {
            case .empty:
                return InstantPageText()
            case let .plain(string):
                let resolved = previousFont(items: items)
                var span = InstantPageSpan(face: .init(string, font: resolved.0, color: resolved.4 ?? .black, underline: resolved.2))
                span.face.baseline = resolved.1.map { Double($0) }
                span.strike = resolved.3
                span.spacing = resolved.5
                return InstantPageText(span)
            case let .bold(text):
                items.append(.bold); defer { items.removeLast() }
                return walk(text)
            case let .italic(text):
                items.append(.italic); defer { items.removeLast() }
                return walk(text)
            case let .underline(text):
                items.append(.underline); defer { items.removeLast() }
                return walk(text)
            case let .strikethrough(text):
                items.append(.strikethrough); defer { items.removeLast() }
                return walk(text)
            case let .fixed(text):
                items.append(.fontFixed(true)); defer { items.removeLast() }
                return walk(text)
            case let .concat(texts):
                var string = InstantPageText()
                for text in texts { string.append(walk(text)) }
                return string
            case let .subscript(text):
                items.append(.subscript); defer { items.removeLast() }
                return walk(text)
            case let .superscript(text):
                items.append(.superscript); defer { items.removeLast() }
                return walk(text)
            case let .marked(text):
                items.append(.marker); defer { items.removeLast() }
                return walk(text)
            default:
                return InstantPageText()
            }
        }
        return walk(rich)
    }

    private func seedItems(theme: InstantPageTheme, attributes: InstantPageTextAttributes) -> [InstantPageTextStyle<NSColor>] {
        var items: [InstantPageTextStyle<NSColor>] = [
            .textColor(attributes.color),
            .markerColor(theme.markerColor),
            .linkColor(theme.linkColor),
            .linkMarkerColor(theme.linkHighlightColor),
            .fontSerif(attributes.font.style == .serif),
        ]
        switch attributes.font.weight {
        case .regular: break
        case .medium: items.append(.medium)
        case .semibold: items.append(.semibold)
        }
        items.append(.fontSize(attributes.font.size))
        items.append(.lineSpacingFactor(attributes.font.lineSpacingFactor))
        if attributes.underline { items.append(.underline) }
        return items
    }

    func testMixedStyleArticleKeepsLineBreaksAndBaselinesAtTwoTextSizes() throws {
        var counts: [CGFloat: Int] = [:]
        for size: CGFloat in [17, 24] {
            let theme = theme(size: size)
            let page = instantPageTestLayout(article, width: 280, theme: theme)
            let pageItems = page.items.compactMap { item -> InstantPageTextItem? in
                if case let .text(text) = item { return text.textItem }
                return nil
            }
            XCTAssertEqual(pageItems.count, 3, "size \(size)")
            var wrapped = 0
            for (block, pageItem) in zip(article, pageItems) {
                let pair = try XCTUnwrap(attributes(theme: theme, block: block))
                let currentStack = stack(theme: theme, attributes: pair.1)
                let current = try layout(instantPageText(pair.0, styleStack: currentStack), stack: currentStack, width: 280)
                let previous = try layout(previousText(pair.0, items: seedItems(theme: theme, attributes: pair.1)), stack: currentStack, width: 280)
                let currentLines = lines(current)
                let previousLines = lines(previous)
                let pageLines = lines(pageItem)
                XCTAssertEqual(currentLines.starts, previousLines.starts, "size \(size)")
                XCTAssertEqual(currentLines.baselines, previousLines.baselines, "size \(size)")
                XCTAssertEqual(pageLines.starts, currentLines.starts, "size \(size)")
                XCTAssertEqual(pageLines.baselines, currentLines.baselines, "size \(size)")
                XCTAssertEqual(current.text.string, previous.text.string, "size \(size)")
                XCTAssertGreaterThan(current.lines.count, 0, "size \(size)")
                wrapped += current.lines.count
                if case .paragraph = block {
                    XCTAssertGreaterThan(current.lines.count, 1, "size \(size)")
                    let fonts = current.text.spans.compactMap(\.font)
                    XCTAssertTrue(fonts.contains(where: { $0.fontName.contains("Menlo") }), "size \(size)")
                    XCTAssertTrue(current.text.spans.contains(where: { $0.face.baseline != nil }), "size \(size)")
                }
            }
            counts[size] = wrapped
        }
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(counts[24]), try XCTUnwrap(counts[17]))
    }
}
