import Cocoa
import XCTest
import InputView
import RichTextPasteCore
import LoomAppKit; import FoundationUtils; import Colors
@testable import InputTextView

final class RichTextPasteTests: XCTestCase {
    func testStripsSelfReferentialLinkAndKeepsLabeledLink() {
        let paste = RichTextPaste(runs: [.init(text: "https://example.com", link: "https://example.com/"), .init(text: " and "), .init(text: "click", link: "https://telegram.org")])
        XCTAssertTrue(paste.attachments.isEmpty)
        XCTAssertEqual(paste.state.attributes, [.url(24 ..< 29, "https://telegram.org")])
    }

    func testDistinctUnicodeLinksSurvivePasteAndSendPreparation() {
        let first = "https://example.org/café", second = "https://example.org/cafe\u{301}"
        let paste = RichTextPaste(runs: [.init(text: "😀", link: first), .init(text: "b", link: second)]).state
        let storage = paste.storageText(fontSize: 13, textColor: .black, accentTextColor: .accent, spoilersRevealed: false)
        let restored = Updated_ChatTextInputState(storage: storage)
        let sent = restored.textInputState().subInputState(from: NSRange(location: 0, length: restored.length))
        let overlap = Updated_ChatTextInputState(string: "😀b", attributes: [.url(0 ..< 3, first), .url(2 ..< 3, second)])
        for attributes in [paste.attributes, restored.attributes, sent.attributes, overlap.attributes] {
            XCTAssertEqual(attributes.map(\.range), [0 ..< 2, 2 ..< 3])
            for (attribute, expected) in zip(attributes, [first, second]) {
                guard case let .url(_, target) = attribute else { return XCTFail("Expected a link") }
                XCTAssertEqual(Array(target.utf8), Array(expected.utf8))
            }
        }
        XCTAssertNotEqual(TextInputTextUrlAttribute(url: first), TextInputTextUrlAttribute(url: second))
        XCTAssertEqual(TextInputTextUrlAttribute(url: first), TextInputTextUrlAttribute(url: first))
    }

    func testKeepsTabsFollowedByZero() {
        XCTAssertEqual(RichTextPaste(text: "a\t0\t0\n\t0x01").state.string, "a\t0\t0\n\t0x01")
    }

    func testKeepsStrikethroughAndUnderlineOutsideLinks() {
        let single = NSUnderlineStyle.single.rawValue
        let paste = RichTextPaste(runs: [.init(text: "gone", strikethrough: single), .init(text: " "), .init(text: "under", underline: single), .init(text: " "), .init(text: "link", link: "https://telegram.org", underline: single)])
        XCTAssertEqual(paste.state.attributes.sorted { $0.range.lowerBound < $1.range.lowerBound }, [.strikethrough(0 ..< 4), .underline(5 ..< 10), .url(11 ..< 15, "https://telegram.org")])
    }

    func testTrimsNewlinesAndKeepsAttachmentsInOrder() {
        let first = PastedTextAttachment(data: Data([1]), filename: "first.png")
        let second = PastedTextAttachment(data: Data([2]), filename: "second.png")
        let paste = RichTextPaste(runs: [.init(text: "\r\n\n"), .init(text: "\u{fffc}", attachment: first), .init(text: "text", isBold: true), .init(text: "\u{fffc}", attachment: second), .init(text: "\n\u{2029}\n")])
        XCTAssertEqual(paste.state.string, "\u{fffc}text\u{fffc}")
        XCTAssertEqual(paste.state.attributes, [.bold(1 ..< 5)])
        XCTAssertEqual(paste.attachments, [first, second])
        let files = paste.attachments.compactMap(\.fileWrapper)
        XCTAssertEqual(files.map(\.filename), ["first.png", "second.png"])
        XCTAssertEqual(files.map(\.regularFileContents), [Data([1]), Data([2])])
    }

    private struct Sample {
        let text: String
        var font: NSFont?
        var link: String?
        var underline: Int?
        var strikethrough: Int?
        var attachment: PastedTextAttachment?

        var run: RichTextPaste.Run {
            let traits = font?.fontDescriptor.symbolicTraits ?? []
            return .init(text: text, isBold: traits.contains(.bold), isItalic: traits.contains(.italic), isMonospaced: traits.contains(.monoSpace), link: link, underline: underline, strikethrough: strikethrough, attachment: attachment)
        }
    }

    func testMatchesTheAttributedPaste() {
        let body = LoomFont.systemFont(ofSize: 13)
        let bold = LoomFont.boldSystemFont(ofSize: 13)
        let italic = NSFontManager.shared.convert(body, toHaveTrait: .italicFontMask)
        let boldItalic = NSFontManager.shared.convert(bold, toHaveTrait: .italicFontMask)
        let mono = NSFont.userFixedPitchFont(ofSize: 13)!
        let boldMono = NSFontManager.shared.convert(mono, toHaveTrait: .boldFontMask)
        let single = NSUnderlineStyle.single.rawValue
        let samples: [[Sample]] = [
            [.init(text: "plain")],
            [.init(text: "\n\nlead"), .init(text: " bold", font: bold), .init(text: " tail\n\n")],
            [.init(text: "a", font: italic), .init(text: "b", font: boldItalic), .init(text: "c", font: bold), .init(text: "d", font: mono), .init(text: "e", font: boldMono)],
            [.init(text: "https://telegram.org", font: bold, link: "https://telegram.org"), .init(text: " and "), .init(text: "named", font: bold, link: "https://telegram.org"), .init(text: " link", font: italic, link: "https://telegram.org")],
            [.init(text: "tele", link: "https://telegram.org/"), .init(text: "gram.org", font: bold, link: "https://telegram.org/"), .init(text: " x", underline: single)],
            [.init(text: "strike", strikethrough: single), .init(text: "both", underline: single, strikethrough: single), .init(text: "zero", underline: 0, strikethrough: 0)],
            [.init(text: "мир 👨‍👩‍👧 ", font: bold), .init(text: "عربي", font: italic), .init(text: " \u{fffc}", attachment: .init(data: Data([3]), filename: "file")), .init(text: "😀", font: mono, underline: single)],
            [.init(text: "\n"), .init(text: "\n\n")],
            [.init(text: "mail me", link: "mailto:me@example.com"), .init(text: " me@example.com", link: "mailto:me@example.com")],
        ]
        for runs in samples {
            let paste = RichTextPaste(runs: runs.map(\.run))
            let (legacy, attachments) = legacyPaste(runs)
            XCTAssertEqual(paste.state, Updated_ChatTextInputState(storage: legacy), runs.map(\.text).joined())
            XCTAssertEqual(paste.attachments, attachments)
        }
    }

    private func legacyPaste(_ runs: [Sample]) -> (NSAttributedString, [PastedTextAttachment]) {
        let source = NSMutableAttributedString()
        for (index, run) in runs.enumerated() where !run.text.isEmpty {
            var fields: [NSAttributedString.Key: Any] = [.init("LoomSpanIdentity"): index]
            fields[.font] = run.font
            fields[.link] = run.link
            fields[.underlineStyle] = run.underline
            fields[.strikethroughStyle] = run.strikethrough
            fields[.attachment] = run.attachment
            source.append(NSAttributedString(string: run.text, attributes: fields))
        }
        let modified = NSMutableAttributedString(attributedString: source)
        var range = modified.string.nsstring.rangeOfCharacter(from: .newlines)
        while !modified.string.isEmpty, range.location == 0 {
            modified.replaceCharacters(in: NSMakeRange(0, 1), with: "")
            range = modified.string.nsstring.rangeOfCharacter(from: .newlines)
        }
        while !modified.string.isEmpty, modified.string.rangeOfCharacter(from: .newlines, options: [], range: modified.string.index(modified.string.endIndex, offsetBy: -1) ..< modified.string.endIndex) != nil {
            modified.replaceCharacters(in: NSMakeRange(modified.string.nsstring.length - 1, 1), with: "")
        }
        var attachments: [PastedTextAttachment] = []
        modified.enumerateAttributes(in: NSRange(location: 0, length: modified.length), options: []) { attr, range, _ in
            if let url = attr[.link] as? String {
                modified.addAttribute(TextInputAttributes.textUrl, value: TextInputTextUrlAttribute(url: url), range: range)
            } else if let font = attr[.font] as? NSFont {
                let traits = font.fontDescriptor.symbolicTraits
                if traits.contains(.monoSpace) {
                    modified.addAttribute(TextInputAttributes.monospace, value: true as NSNumber, range: range)
                } else if traits.contains(.bold) && traits.contains(.italic) {
                    modified.addAttribute(TextInputAttributes.bold, value: true as NSNumber, range: range)
                    modified.addAttribute(TextInputAttributes.italic, value: true as NSNumber, range: range)
                } else if traits.contains(.bold) {
                    modified.addAttribute(TextInputAttributes.bold, value: true as NSNumber, range: range)
                } else if traits.contains(.italic) {
                    modified.addAttribute(TextInputAttributes.italic, value: true as NSNumber, range: range)
                }
            }
            if attr[.link] == nil, let style = attr[.strikethroughStyle] as? Int, style != 0 {
                modified.addAttribute(TextInputAttributes.strikethrough, value: true as NSNumber, range: range)
            }
            if attr[.link] == nil, let style = attr[.underlineStyle] as? Int, style != 0 {
                modified.addAttribute(TextInputAttributes.underline, value: true as NSNumber, range: range)
            }
            for key in attr.keys where key != .font && key != .link {
                if key == .attachment { attachments.append(attr[key] as! PastedTextAttachment) }
                modified.removeAttribute(key, range: range)
            }
        }
        modified.enumerateAttribute(TextInputAttributes.textUrl, in: NSRange(location: 0, length: modified.length)) { value, range, _ in
            guard let attribute = value as? TextInputTextUrlAttribute else { return }
            if PastedText.isSelfReferential(label: modified.string.nsstring.substring(with: range), url: attribute.url) {
                modified.removeAttribute(TextInputAttributes.textUrl, range: range)
            }
        }
        return (modified, attachments)
    }
}
