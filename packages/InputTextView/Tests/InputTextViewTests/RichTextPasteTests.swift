import Cocoa
import XCTest
import InputView
import LoomAppKit; import FoundationUtils; import Colors
@testable import InputTextView

final class RichTextPasteTests: XCTestCase {
    func testSelfReferentialLinkNormalization() {
        XCTAssertTrue(rtfLinkIsSelfReferential(text: "https://example.com", url: "https://example.com"))
        XCTAssertTrue(rtfLinkIsSelfReferential(text: "https://example.com", url: "https://example.com/"))
        XCTAssertTrue(rtfLinkIsSelfReferential(text: "example.com", url: "https://example.com"))
        XCTAssertTrue(rtfLinkIsSelfReferential(text: "example.com", url: "http://example.com/"))
        XCTAssertTrue(rtfLinkIsSelfReferential(text: "user@example.com", url: "MAILTO:user@example.com"))
        XCTAssertTrue(rtfLinkIsSelfReferential(text: "https://example.com/привет", url: "https://example.com/%D0%BF%D1%80%D0%B8%D0%B2%D0%B5%D1%82"))
        XCTAssertTrue(rtfLinkIsSelfReferential(text: "  https://example.com  ", url: "https://example.com"))

        XCTAssertFalse(rtfLinkIsSelfReferential(text: "http://example.com", url: "https://example.com"))
        XCTAssertFalse(rtfLinkIsSelfReferential(text: "Example", url: "https://example.com"))
        XCTAssertFalse(rtfLinkIsSelfReferential(text: "", url: "https://example.com"))
        XCTAssertFalse(rtfLinkIsSelfReferential(text: "https://example.com", url: ""))
    }

    func testStripsSelfReferentialLinkAndKeepsLabeledLink() {
        let paste = RichTextPaste(runs: [.init(text: "https://example.com", link: "https://example.com/"), .init(text: " and "), .init(text: "click", link: "https://telegram.org")])
        XCTAssertTrue(paste.attachments.isEmpty)
        XCTAssertEqual(paste.state.attributes, [.url(24 ..< 29, "https://telegram.org")])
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
        let first = NSTextAttachment()
        let second = NSTextAttachment()
        let paste = RichTextPaste(runs: [.init(text: "\r\n\n"), .init(text: "\u{fffc}", attachment: first), .init(text: "text", font: .boldSystemFont(ofSize: 12)), .init(text: "\u{fffc}", attachment: second), .init(text: "\n\u{2029}\n")])
        XCTAssertEqual(paste.state.string, "\u{fffc}text\u{fffc}")
        XCTAssertEqual(paste.state.attributes, [.bold(1 ..< 5)])
        XCTAssertTrue(paste.attachments.count == 2 && paste.attachments[0] === first && paste.attachments[1] === second)
    }

    func testMatchesTheAttributedPaste() {
        let body = LoomFont.systemFont(ofSize: 13)
        let bold = LoomFont.boldSystemFont(ofSize: 13)
        let italic = NSFontManager.shared.convert(body, toHaveTrait: .italicFontMask)
        let boldItalic = NSFontManager.shared.convert(bold, toHaveTrait: .italicFontMask)
        let mono = NSFont.userFixedPitchFont(ofSize: 13)!
        let boldMono = NSFontManager.shared.convert(mono, toHaveTrait: .boldFontMask)
        let single = NSUnderlineStyle.single.rawValue
        let samples: [[RichTextPaste.Run]] = [
            [.init(text: "plain")],
            [.init(text: "\n\nlead"), .init(text: " bold", font: bold), .init(text: " tail\n\n")],
            [.init(text: "a", font: italic), .init(text: "b", font: boldItalic), .init(text: "c", font: bold), .init(text: "d", font: mono), .init(text: "e", font: boldMono)],
            [.init(text: "https://telegram.org", font: bold, link: "https://telegram.org"), .init(text: " and "), .init(text: "named", font: bold, link: "https://telegram.org"), .init(text: " link", font: italic, link: "https://telegram.org")],
            [.init(text: "tele", link: "https://telegram.org/"), .init(text: "gram.org", font: bold, link: "https://telegram.org/"), .init(text: " x", underline: single)],
            [.init(text: "strike", strikethrough: single), .init(text: "both", underline: single, strikethrough: single), .init(text: "zero", underline: 0, strikethrough: 0)],
            [.init(text: "мир 👨‍👩‍👧 ", font: bold), .init(text: "عربي", font: italic), .init(text: " \u{fffc}", attachment: NSTextAttachment()), .init(text: "😀", font: mono, underline: single)],
            [.init(text: "\n"), .init(text: "\n\n")],
            [.init(text: "mail me", link: "mailto:me@example.com"), .init(text: " me@example.com", link: "mailto:me@example.com")],
        ]
        for runs in samples {
            let paste = RichTextPaste(runs: runs)
            let (legacy, attachments) = legacyPaste(runs)
            XCTAssertEqual(paste.state, Updated_ChatTextInputState(storage: legacy), runs.map(\.text).joined())
            XCTAssertEqual(paste.attachments.count, attachments.count)
            XCTAssertTrue(zip(paste.attachments, attachments).allSatisfy { $0 === $1 })
        }
    }

    private func legacyPaste(_ runs: [RichTextPaste.Run]) -> (NSAttributedString, [NSTextAttachment]) {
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
        var attachments: [NSTextAttachment] = []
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
                if key == .attachment { attachments.append(attr[key] as! NSTextAttachment) }
                modified.removeAttribute(key, range: range)
            }
        }
        modified.enumerateAttribute(TextInputAttributes.textUrl, in: NSRange(location: 0, length: modified.length)) { value, range, _ in
            guard let attribute = value as? TextInputTextUrlAttribute else { return }
            if rtfLinkIsSelfReferential(text: modified.string.nsstring.substring(with: range), url: attribute.url) {
                modified.removeAttribute(TextInputAttributes.textUrl, range: range)
            }
        }
        return (modified, attachments)
    }
}
