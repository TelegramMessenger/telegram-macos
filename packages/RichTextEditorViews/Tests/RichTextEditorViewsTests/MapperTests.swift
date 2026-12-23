import Colors
import XCTest
import AppKit
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class MapperTests: XCTestCase {
    private let mapper = AttributedStringMapper()

    func test_fontsAttributesRunsAndInlineCodeRoundTrip() throws {
        for size: CGFloat in [12, 18, 32] {
            for font in [NSFont.systemFont(ofSize: size), NSFont.boldSystemFont(ofSize: size)] {
                let attrs = mapper.characterAttributes(from: [.font: font])
                XCTAssertNil(attrs.fontFamily)
                XCTAssertEqual(attrs.fontSize, Double(size))
                XCTAssertEqual(attrs.bold, font.fontDescriptor.symbolicTraits.contains(.bold))
            }
            let custom = try XCTUnwrap(NSFont(name: "Georgia", size: size))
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
        XCTAssertEqual((codeDict[.font] as? NSFont)?.pointSize, 14)
        XCTAssertNotEqual((codeDict[.font] as? NSFont)?.fontName, NSFont.systemFont(ofSize: 16).fontName)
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
        let customMapper = AttributedStringMapper(styleSheet: .default, appearance: EditorAppearance { $0.linkColor = .red })
        XCTAssertEqual(PlatformColor.attribute(customMapper.attributes(for: CharacterAttributes(link: "https://example.com"), style: .body)[.foregroundColor]), .red)

        let linkDict = mapper.attributes(for: CharacterAttributes(link: "https://x.com"), style: .body)
        XCTAssertEqual(linkDict[.link] as? String, "https://x.com")
        XCTAssertEqual(PlatformColor.attribute(linkDict[.foregroundColor]), PlatformColor(.linkColor))
        XCTAssertNil(linkDict[.underlineStyle])

        for linkVal: Any in ["https://x.com", URL(string: "https://x.com")!] {
            let ca = mapper.characterAttributes(from: [.link: linkVal, .foregroundColor: NSColor.linkColor,
                                                       .underlineStyle: NSUnderlineStyle.single.rawValue, .font: NSFont.systemFont(ofSize: 16)])
            XCTAssertEqual(ca.link, "https://x.com"); XCTAssertFalse(ca.underline); XCTAssertNil(ca.foreground)
        }

        let plain = mapper.characterAttributes(from: [.foregroundColor: NSColor.red, .underlineStyle: NSUnderlineStyle.single.rawValue, .font: NSFont.systemFont(ofSize: 16)])
        XCTAssertNil(plain.link); XCTAssertTrue(plain.underline); XCTAssertNil(plain.foreground)

        let runs = mapper.runs(from: mapper.attributedString(for: ParagraphBlock(id: BlockID("p"), runs: [
            TextRun(text: "see "), TextRun(text: "here", attributes: CharacterAttributes(link: "https://x.com")),
        ])))
        let linked = runs.first { $0.attributes.link != nil }
        XCTAssertEqual(linked?.text, "here"); XCTAssertEqual(linked?.attributes.link, "https://x.com")
        XCTAssertEqual(linked?.attributes.underline, false); XCTAssertNil(linked?.attributes.foreground)
    }
}
