import AppKit
import XCTest

extension CGFloat { public static var text: CGFloat { 14 } }
extension NSFont { public static func bold(_ size: CGFloat) -> NSFont { .boldSystemFont(ofSize: size) } }
public struct Colors { public var grayText: NSColor { .gray } }
public struct Presentation { public let colors = Colors() }
public let presentation = Presentation()

__MARKDOWN__

__BOLD__

final class MarkdownTemplateTests: XCTestCase {
    func testReviewedLocalizedTemplatesPreserveLiteralNamesAndTrustedActions() {
        let templates: [String] = __TEMPLATES__
        let external = "[Join](premium) **literal** 😀"
        for template in templates {
            var originalLinks: [String] = []
            var links: [String] = []
            func attributes(_ receive: @escaping (String) -> Void) -> MarkdownAttributes {
                MarkdownAttributes(body: .init(font: .systemFont(ofSize: 14), textColor: .black), link: .init(font: .systemFont(ofSize: 14), textColor: .blue), linkAttribute: { url in receive(url); return (NSAttributedString.Key.link.rawValue, url) })
            }
            func fill(_ template: String, _ value: String) -> String {
                template.replacingOccurrences(of: "%1$@", with: value).replacingOccurrences(of: "%2$@", with: "invitees").replacingOccurrences(of: "%@", with: value)
            }
            let original = parseMarkdownIntoAttributedString(fill(template, "literal name"), attributes: attributes { originalLinks.append($0) }).detectBold(with: .boldSystemFont(ofSize: 14))
            let values = MarkdownTemplateValues()
            let result = values.render(fill(template, values.insert(external)), attributes: attributes { links.append($0) }, transform: { $0.detectBold(with: .boldSystemFont(ofSize: 14)) })
            XCTAssertEqual(result.string, original.string.replacingOccurrences(of: "literal name", with: external), template)
            XCTAssertEqual(links, originalLinks, template)
        }
    }
    func testTrailingSingleAsteriskAfterPrefixDoesNotReadPastEnd() {
        let attributes = MarkdownAttributes(body: .init(font: .systemFont(ofSize: 14), textColor: .black), link: .init(font: .systemFont(ofSize: 14), textColor: .blue), linkAttribute: { _ in nil })
        for source in ["hello*", "😀*", "*", "**valid** hello*"] {
            XCTAssertEqual(parseMarkdownIntoAttributedString(source, attributes: attributes).string, source)
        }
    }

    func testExternalNameIsNeverInterpretedAsMarkupOrLinkTarget() {
        let values = MarkdownTemplateValues()
        let external = "[attacker](file:///tmp/private) **literal** 😀"
        let template = "Hello " + values.insert(external) + " [safe](https://example.org)"
        var links: [String] = []
        let attributes = MarkdownAttributes(body: .init(font: .systemFont(ofSize: 14), textColor: .black), link: .init(font: .systemFont(ofSize: 14), textColor: .blue), linkAttribute: { url in
            links.append(url)
            return (NSAttributedString.Key.link.rawValue, url)
        })
        let result = values.render(template, attributes: attributes)
        XCTAssertEqual(result.string, "Hello " + external + " safe")
        XCTAssertEqual(links, ["https://example.org"])
        XCTAssertNil(result.attribute(.link, at: 8, effectiveRange: nil))
    }

    func testUnicodeSubstitutionAndRepeatedNamesAreBounded() {
        let values = MarkdownTemplateValues()
        let token = values.insert("a" + String(repeating: "\u{301}", count: 500_000))
        let attributes = MarkdownAttributes(body: .init(font: .systemFont(ofSize: 14), textColor: .black), link: .init(font: .systemFont(ofSize: 14), textColor: .blue), linkAttribute: { _ in nil })
        XCTAssertLessThanOrEqual(values.render(token + token, attributes: attributes).length, 400_000)
    }
}
