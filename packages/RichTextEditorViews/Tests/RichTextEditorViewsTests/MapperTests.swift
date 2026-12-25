import Colors
import XCTest
import Foundation
import LoomCore
import PlatformServices
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class MapperTests: XCTestCase {
    private let mapper = AttributedStringMapper()

    func test_fontsAttributesRunsAndInlineCodeRoundTrip() throws {
        for size: CGFloat in [12, 18, 32] {
            for font in [LoomFont.systemFont(ofSize: size), LoomFont.boldSystemFont(ofSize: size)] {
                let attrs = mapper.characterAttributes(from: [.font: font])
                XCTAssertNil(attrs.fontFamily)
                XCTAssertEqual(attrs.fontSize, Double(size))
                XCTAssertEqual(attrs.bold, font.isBold)
            }
            let custom = try XCTUnwrap(georgia(size: size))
            let attrs = mapper.characterAttributes(from: [.font: custom])
            XCTAssertTrue((attrs.fontFamily, attrs.fontSize) == ("Georgia", Double(size)))
        }

        let ca = CharacterAttributes(bold: true, italic: true, underline: true, strikethrough: true,
                                     fontSize: 18, foreground: .black,
                                     highlight: RGBAColor(red: 1, green: 1, blue: 0), baselineOffset: 4)
        let back = mapper.characterAttributes(from: mapper.attributes(for: ca, style: .body))
        XCTAssertTrue(back.bold && back.italic && back.underline && back.strikethrough && back.highlight != nil)
        XCTAssertNil(back.foreground)
        XCTAssertEqual(back.baselineOffset ?? 0, 4, accuracy: 0.01)

        XCTAssertNil(mapper.characterAttributes(from: mapper.attributes(for: CharacterAttributes(), style: .heading1)).fontFamily)

        let codeDict = mapper.attributes(for: CharacterAttributes(inlineCode: true), style: .body)
        XCTAssertEqual(LoomFont.attribute(codeDict[.font])?.pointSize, 14)
        XCTAssertEqual(LoomFont.attribute(codeDict[.font])?.isMonospaced, true)
        let codeBack = mapper.characterAttributes(from: codeDict)
        XCTAssertTrue(codeBack.inlineCode && !codeBack.bold && !codeBack.italic)
        XCTAssertNil(codeBack.fontFamily); XCTAssertNil(codeBack.highlight); XCTAssertNil(codeBack.fontSize)

        let runs = mapper.runs(from: mapper.attributedString(for: ParagraphBlock(id: BlockID("p1"), style: .body, runs: [
            TextRun(text: "Plain "), TextRun(text: "bold", attributes: CharacterAttributes(bold: true)),
        ])))
        XCTAssertEqual(runs.map(\.text), ["Plain ", "bold"])
        XCTAssertEqual(runs.map(\.attributes.bold), [false, true])
    }

    func test_linkStylingSuppressionAndURLNormalization() {
        let red = PlatformColor(red: 1, green: 0, blue: 0)
        let customMapper = AttributedStringMapper(styleSheet: .default, appearance: EditorAppearance { $0.linkColor = red })
        XCTAssertEqual(PlatformColor.attribute(customMapper.attributes(for: CharacterAttributes(link: "https://example.com"), style: .body)[.foregroundColor]), red)

        let linkDict = mapper.attributes(for: CharacterAttributes(link: "https://x.com"), style: .body)
        XCTAssertEqual(linkDict[.link] as? String, "https://x.com")
        XCTAssertEqual(PlatformColor.attribute(linkDict[.foregroundColor]), PlatformColor.system(.link))
        XCTAssertNil(linkDict[.underlineStyle])

        for linkVal: Any in ["https://x.com", URL(string: "https://x.com")!] {
            let ca = mapper.characterAttributes(from: [.link: linkVal, .foregroundColor: PlatformColor.system(.link).ink,
                                                       .underlineStyle: 1, .font: LoomFont.systemFont(ofSize: 16)])
            XCTAssertEqual(ca.link, "https://x.com"); XCTAssertFalse(ca.underline); XCTAssertNil(ca.foreground)
        }

        let plain = mapper.characterAttributes(from: [.foregroundColor: red.ink, .underlineStyle: 1, .font: LoomFont.systemFont(ofSize: 16)])
        XCTAssertNil(plain.link); XCTAssertTrue(plain.underline); XCTAssertNil(plain.foreground)

        let runs = mapper.runs(from: mapper.attributedString(for: ParagraphBlock(id: BlockID("p"), runs: [
            TextRun(text: "see "), TextRun(text: "here", attributes: CharacterAttributes(link: "https://x.com")),
        ])))
        let linked = runs.first { $0.attributes.link != nil }
        XCTAssertEqual(linked?.text, "here"); XCTAssertEqual(linked?.attributes.link, "https://x.com")
        XCTAssertEqual(linked?.attributes.underline, false); XCTAssertNil(linked?.attributes.foreground)
    }
}
