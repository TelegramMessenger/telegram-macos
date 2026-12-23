import RichTextEditorCore
@testable import RichTextEditorViews
import Testing

struct EditorStyleTests {
    @Test func fontOverridesKeepHeadingWeightAndQuoteEmphasis() {
        guard #available(macOS 12, *) else { return }
        let sheet = StyleSheet.default
        let custom = CharacterAttributes(bold: true, fontSize: 17.5)
        let heading = sheet.fontTraits(for: .heading1, attributes: custom)
        #expect(heading.size == 17.5)
        #expect(heading.headingWeight == .bold)
        #expect(sheet.fontTraits(for: .heading3, attributes: .plain).headingWeight == .medium)
        #expect(sheet.fontTraits(for: .body, attributes: custom).headingWeight == nil)
        #expect(sheet.fontTraits(for: .pullQuote, attributes: .plain).italic)
        #expect(sheet.fontTraits(for: .caption, attributes: .plain).size == 12)
    }

    @Test func onlyBodyAddsSpacingAndOnlyQuotesOverrideAlignment() {
        guard #available(macOS 12, *) else { return }
        var sheet = StyleSheet.default
        sheet.bodyParagraphSpacingAfter = 3
        let source = ParagraphAttributes(alignment: .right, paragraphSpacingAfter: 2)
        let body = sheet.resolvedParagraph(for: .body, attributes: source)
        #expect(body == ParagraphAttributes(alignment: .right, paragraphSpacingAfter: 5, lineHeightMultiple: 1.10))
        let quote = sheet.resolvedParagraph(for: .pullQuote, attributes: source)
        #expect(quote == ParagraphAttributes(alignment: .center, paragraphSpacingAfter: 2, lineHeightMultiple: 1.10))
        #expect(sheet.resolvedParagraph(for: .heading2, attributes: source).lineHeightMultiple == 1.05)
    }

    @Test(arguments: [(ListMarker.bullet, 60.0), (.ordered, 64.0), (.checklist, 69.0)])
    func nestedListAddsToBothIndents(marker: ListMarker, inset: Double) {
        guard #available(macOS 12, *) else { return }
        let source = ParagraphAttributes(firstLineIndent: 2, headIndent: 4, lineHeightMultiple: 1.5)
        let list = ListMembership(marker: marker, level: 2)
        let result = StyleSheet.default.resolvedParagraph(for: .body, attributes: source, list: list)
        #expect(result == ParagraphAttributes(firstLineIndent: 2 + inset, headIndent: 4 + inset, lineHeightMultiple: 1.5))
    }
}
