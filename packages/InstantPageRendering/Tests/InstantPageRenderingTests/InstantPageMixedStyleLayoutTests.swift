import Foundation
import LoomCore
import LoomUI
import XCTest
import TelegramCore
import InAppSettings
@testable import InstantPageRendering

private struct MixedStyleArticleSize {
    let paragraph, header, heading, script, offset: CGFloat

    static let samples = [
        MixedStyleArticleSize(paragraph: 17, header: 24, heading: 17, script: 14, offset: 6),
        MixedStyleArticleSize(paragraph: 24, header: 33, heading: 23, script: 20, offset: 8),
    ]
}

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
        return stack
    }

    private func attributes(theme: InstantPageTheme, block: InstantPageBlock) -> (RichText, InstantPageTextAttributes)? {
        switch block {
        case let .header(text): return (text, theme.textCategories.header)
        case let .paragraph(text): return (text, theme.textCategories.paragraph)
        case let .heading(text, level): return (text, theme.headingTextAttributes(level: level))
        default: return nil
        }
    }

    private func layout(_ text: InstantPageText, width: CGFloat, lineMetrics: InstantPageTextLineMetrics? = nil) throws -> InstantPageTextItem {
        let item = layoutTextItemWithString(text, boundingWidth: width, offset: .zero, trueLineBox: true, lineMetrics: lineMetrics).0
        return try XCTUnwrap(item)
    }

    private func referenceText(_ block: InstantPageBlock, at size: MixedStyleArticleSize) throws -> InstantPageText {
        var text = InstantPageText()
        func append(_ string: String, _ font: LoomFont, spacing: CGFloat = 1, baseline: CGFloat? = nil) {
            var span = InstantPageSpan(face: .init(string, font: font, color: LoomTheme.rgb(0)))
            span.spacing = spacing
            span.face.baseline = baseline.map { Double($0) }
            text.append(span)
        }
        switch block {
        case .header:
            append("Mill ", .normal(size.header), spacing: 0.685)
            append("Notes", .bold(size.header), spacing: 0.685)
        case .paragraph:
            let body = LoomFont.normal(size.paragraph)
            let bold = LoomFont.bold(size.paragraph)
            let script = LoomFont.normal(size.script)
            append("The wheel turned while ", body)
            append("oak", bold)
            append("en gears", bold.italicized())
            append(" hummed beside ", body)
            #if canImport(CoreText)
            append("rpm=48", try XCTUnwrap(LoomFont.named("Menlo", size: size.paragraph)))
            #else
            append("rpm=48", .normalMonospaced(size.paragraph))
            #endif
            append(". Steam left H", body)
            append("2", script, baseline: size.offset)
            append("O and the lift followed x", body)
            append("2", script, baseline: -size.offset)
            append(" along a sentence long enough to wrap across the column more than once at both reader sizes.", body)
        case .heading:
            append("After the ", .serif(size.heading, weight: .medium), spacing: 0.685)
            append("flood", .serif(size.heading, weight: .medium, italic: true), spacing: 0.685)
        default:
            XCTFail("Unexpected article block")
        }
        return text
    }

    func testFinishedBlocksAreMeasuredOnceAcrossTwoHundredRevisions() throws {
        let theme = instantPageThemeForType(.light, settings: .defaultSettings)
        let cell = InstantPageTableCell(text: .plain("שלום"), header: false, alignment: .center, verticalAlignment: .middle, colspan: 1, rowspan: 1)
        var blocks: [InstantPageBlock] = [
            .preformatted(text: .plain("let x = 1"), language: "swift"),
            .table(title: .plain("Table"), rows: [InstantPageTableRow(cells: [cell])], bordered: true, striped: true, compact: false),
            .list(items: [.text(.plain("أول"), nil, nil)], ordered: true),
            .blockQuote(blocks: [.paragraph(.plain("quote"))], caption: .empty, collapsed: true), .paragraph(.empty)]
        var measured = Array(repeating: 0, count: blocks.count)
        for revision in 1 ... 200 {
            blocks[4] = .paragraph(.plain(String(repeating: "a", count: revision)))
            let layout = instantPageTestLayout(blocks, theme: theme, revealRects: true)
            for i in layout.reusedBlocks ..< blocks.count { measured[i] += 1 }
            let costs = try XCTUnwrap(layout.streamCosts)
            XCTAssertGreaterThan(costs.total, 0)
            XCTAssertEqual(costs.total, layout.measuredCosts()?.total)
            XCTAssertNotNil(costs.revealPlan(layout: layout, main: [(0, 1)], segments: [:], pieces: []))
        }
        XCTAssertEqual(measured, [1, 1, 1, 1, 200])
        blocks[2] = .paragraph(.plain("changed"))
        XCTAssertEqual(instantPageTestLayout(blocks, theme: theme, revealRects: true).reusedBlocks, 2)
        XCTAssertEqual(instantPageTestLayout(blocks, width: 200, theme: theme, revealRects: true).reusedBlocks, 0)
    }

    func testMixedStyleArticleKeepsLineBreaksAndBaselinesAtTwoTextSizes() throws {
        var counts: [CGFloat: Int] = [:]
        for sample in MixedStyleArticleSize.samples {
            let size = sample.paragraph
            let theme = theme(size: size)
            let page = instantPageTestLayout(article, width: 280, theme: theme)
            let pageItems = page.items.compactMap { $0.text?.textItem }
            XCTAssertEqual(pageItems.count, 3, "size \(size)")
            var wrapped = 0
            for (block, pageItem) in zip(article, pageItems) {
                let pair = try XCTUnwrap(attributes(theme: theme, block: block))
                let currentStack = stack(theme: theme, attributes: pair.1)
                let metrics = try XCTUnwrap(InstantPageTextLineMetrics(styleStack: currentStack))
                let current = try layout(instantPageText(pair.0, styleStack: currentStack), width: 280, lineMetrics: metrics)
                let reference = try layout(referenceText(block, at: sample), width: 280)
                for item in [current, pageItem] {
                    XCTAssertEqual(item.lines.map(\.range.location), reference.lines.map(\.range.location), "size \(size)")
                    XCTAssertEqual(item.lines.map(\.frame.maxY), reference.lines.map(\.frame.maxY), "size \(size)")
                    XCTAssertEqual(item.text.string, reference.text.string, "size \(size)")
                    XCTAssertEqual(item.text.spans.map(\.range), reference.text.spans.map(\.range), "size \(size)")
                    XCTAssertEqual(item.text.spans.map { $0.font?.fontName }, reference.text.spans.map { $0.font?.fontName }, "size \(size)")
                    XCTAssertEqual(item.text.spans.map { $0.font?.pointSize }, reference.text.spans.map { $0.font?.pointSize }, "size \(size)")
                    XCTAssertEqual(item.text.spans.map(\.face.baseline), reference.text.spans.map(\.face.baseline), "size \(size)")
                }
                XCTAssertGreaterThan(current.lines.count, 0, "size \(size)")
                wrapped += current.lines.count
                if case .paragraph = block {
                    XCTAssertGreaterThan(current.lines.count, 1, "size \(size)")
                    XCTAssertTrue(current.text.spans.contains(where: { $0.font?.isMonospaced == true }), "size \(size)")
                    XCTAssertTrue(current.text.spans.contains(where: { $0.face.baseline != nil }), "size \(size)")
                }
            }
            counts[size] = wrapped
        }
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(counts[24]), try XCTUnwrap(counts[17]))
    }
}
