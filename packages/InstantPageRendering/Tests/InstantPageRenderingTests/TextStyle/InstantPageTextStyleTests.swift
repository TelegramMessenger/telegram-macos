import Foundation
import XCTest
@testable import InstantPageRendering

struct MixedStyleArticleSize {
    let paragraph, header, heading, script, offset: CGFloat

    static let samples = [
        MixedStyleArticleSize(paragraph: 17, header: 24, heading: 17, script: 14, offset: 6),
        MixedStyleArticleSize(paragraph: 24, header: 33, heading: 23, script: 20, offset: 8),
    ]
}

final class InstantPageTextStyleTests: XCTestCase {
    private typealias Style = InstantPageTextStyle<String>

    private func resolve(_ items: [Style], pops: Int = 0) -> InstantPageResolvedTextStyle<String> {
        var styles = InstantPageTextStyles<String>()
        for item in items { styles.push(item) }
        for _ in 0..<pops { styles.pop() }
        return styles.resolve()
    }

    func testFontTraitPrecedence() {
        let cases: [([Style], InstantPageFontTraits.Family, InstantPageFontTraits.Weight, Bool)] = [
            ([], .sans, .regular, false),
            ([.bold, .italic, .bold], .sans, .bold, true),
            ([.medium, .semibold], .sans, .semibold, false),
            ([.bold, .semibold, .medium], .sans, .bold, false),
            ([.fontFixed(true), .bold, .italic], .fixed, .bold, true),
            ([.fontFixed(true), .semibold], .fixed, .regular, false),
            ([.fontFixed(true), .fontFixed(false), .medium], .sans, .medium, false),
            ([.fontSerif(true), .fontFixed(true), .italic], .serif, .regular, true),
            ([.fontSerif(true), .bold], .serif, .bold, false),
            ([.fontSerif(true), .medium, .italic], .weightedSerif, .medium, true),
            ([.fontSerif(true), .bold, .medium], .weightedSerif, .bold, false),
            ([.fontSerif(true), .fontSerif(false), .fontFixed(true)], .fixed, .regular, false),
        ]
        for (items, family, weight, italic) in cases {
            XCTAssertEqual(resolve(items).font, .init(family: family, size: 16, weight: weight, italic: italic), "\(items)")
        }
    }

    func testScriptsScaleTheInnermostSizeAndOnlySubscriptDropsUnderline() {
        let cases: [([Style], CGFloat, CGFloat?, Bool)] = [
            ([.fontSize(50), .fontSize(20), .underline], 20, nil, true),
            ([.fontSize(20), .underline, .superscript], 17, -7, true),
            ([.fontSize(20), .subscript, .underline], 17, 7, false),
            ([.fontSize(20), .underline, .subscript, .superscript], 17, -7, true),
            ([.fontSize(20), .underline, .superscript, .subscript], 17, 7, false),
        ]
        for (items, size, baseline, underline) in cases {
            let style = resolve(items)
            XCTAssertEqual(style.font.size, size, "\(items)")
            XCTAssertEqual(style.baseline, baseline, "\(items)")
            XCTAssertEqual(style.underline, underline, "\(items)")
        }
    }

    func testMixedStyleArticleRestoresTheBodyBetweenRuns() {
        for size in MixedStyleArticleSize.samples {
            let body: [Style] = [.fontSize(size.paragraph), .lineSpacingFactor(1), .textColor("ink")]
            let script = InstantPageFontTraits(size: size.script)
            let heading: [Style] = [.fontSize(size.heading), .lineSpacingFactor(0.685), .fontSerif(true), .medium]
            let runs: [([Style], InstantPageFontTraits, CGFloat?, CGFloat)] = [
                ([.fontSize(size.header), .lineSpacingFactor(0.685), .bold], .init(size: size.header, weight: .bold), nil, 0.685),
                ([.bold], .init(size: size.paragraph, weight: .bold), nil, 1),
                ([.bold, .italic], .init(size: size.paragraph, weight: .bold, italic: true), nil, 1),
                ([.fontFixed(true)], .init(family: .fixed, size: size.paragraph), nil, 1),
                ([.subscript], script, size.offset, 1),
                ([.superscript], script, -size.offset, 1),
                (heading, .init(family: .weightedSerif, size: size.heading, weight: .medium), nil, 0.685),
                (heading + [.italic], .init(family: .weightedSerif, size: size.heading, weight: .medium, italic: true), nil, 0.685),
            ]
            for (items, font, baseline, spacing) in runs {
                let run = resolve(body + items)
                XCTAssertEqual(run.font, font, "\(items)")
                XCTAssertEqual(run.baseline, baseline, "\(items)")
                XCTAssertEqual(run.lineSpacingFactor, spacing, "\(items)")
                XCTAssertEqual(run.color, "ink", "\(items)")
                let restored = resolve(body + items, pops: items.count)
                XCTAssertEqual(restored.font, .init(size: size.paragraph), "after \(items)")
                XCTAssertNil(restored.baseline, "after \(items)")
                XCTAssertEqual(restored.lineSpacingFactor, 1, "after \(items)")
            }
        }
    }

    func testPoppingRestoresThePriorSizeAndWeight() {
        let items: [Style] = [.fontSize(17), .medium, .fontSize(24), .bold, .fontFixed(true), .superscript]
        let cases: [(InstantPageFontTraits.Family, CGFloat, InstantPageFontTraits.Weight, CGFloat?)] = [
            (.fixed, 20, .bold, -8), (.fixed, 24, .bold, nil), (.sans, 24, .bold, nil), (.sans, 24, .medium, nil),
            (.sans, 17, .medium, nil), (.sans, 17, .regular, nil), (.sans, 16, .regular, nil), (.sans, 16, .regular, nil),
        ]
        for (pops, expected) in cases.enumerated() {
            let style = resolve(items, pops: pops)
            XCTAssertEqual(style.font, .init(family: expected.0, size: expected.1, weight: expected.2, italic: false), "\(pops)")
            XCTAssertEqual(style.baseline, expected.3, "\(pops)")
        }
    }
}
