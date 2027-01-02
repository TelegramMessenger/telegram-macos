import Colors
import DocumentXPC
import Foundation
import InstantPageCore
import TelegramCore
import TelegramMediaResources
import XCTest
@testable import InstantPageRendering

@available(macOS 12.0, *)
final class MarkdownArticleTests: XCTestCase {
    private typealias Component = DocumentMarkdownText.Component
    private typealias Part = (text: String, components: [Component], inline: DocumentMarkdownText.InlineStyle, link: String?, image: String?, alternate: String?)

    private let url = URL(fileURLWithPath: "/tmp/guide.md")
    private let paragraph = Component(identity: 1, kind: 0)

    private func part(_ text: String, _ components: [Component], _ inline: DocumentMarkdownText.InlineStyle = [], link: String? = nil, image: String? = nil, alternate: String? = nil) -> Part {
        (text, components, inline, link, image, alternate)
    }

    private func markdown(_ parts: [Part]) -> DocumentMarkdownText {
        var location = 0
        let runs = parts.map { part -> DocumentMarkdownText.Run in
            defer { location += part.text.utf16.count }
            return .init(location: location, length: part.text.utf16.count, components: part.components, inline: part.inline.rawValue, link: part.link, image: part.image, alternate: part.alternate)
        }
        return DocumentMarkdownText(text: parts.map(\.text).joined(), runs: runs)
    }

    private func read(_ markdown: DocumentMarkdownText, formulas: [DocumentPreparedMarkdown.Formula] = [], link: ((String) -> String?)? = nil) -> MarkdownArticle? {
        DocumentWire.encode(DocumentPreparedMarkdown(markdown: markdown, formulas: formulas)).flatMap { DocumentMarkdownArticle(message: $0) }
            .flatMap { MarkdownArticle.read($0, documentURL: url, link: link) }
    }

    private func article(_ parts: [Part], formulas: [DocumentPreparedMarkdown.Formula] = [], link: ((String) -> String?)? = nil) -> InstantPage? {
        read(markdown(parts), formulas: formulas, link: link)?.page
    }

    private func formula(_ index: Int, block: Bool = false, size: CGSize?) -> DocumentPreparedMarkdown.Formula {
        let raster = size.map { DocumentFormulaRaster(image: DocumentImagePreview(data: Data(repeating: UInt8(index), count: 8 * index), width: 2, height: index, size: $0), fontSize: 20, ascent: 3, descent: 1) }
        return .init(placeholder: "TGMDMATH\(index)TGMD", latex: "x^\(index)", block: block, raster: raster)
    }

    func testReaderDecodesInlineStylesAndTagsInOrder() {
        let parts: [Part] = [
            part("a", [paragraph], [.stronglyEmphasized, .emphasized]),
            part("b", [paragraph], .strikethrough),
            part("c", [paragraph], .code),
            part("<u>", [paragraph], .inlineHTML), part("u", [paragraph]), part("</u>", [paragraph], .inlineHTML),
            part("<sub>", [paragraph], .inlineHTML), part("d", [paragraph]), part("</sub>", [paragraph], .inlineHTML),
            part("<sup>", [paragraph], .inlineHTML), part("e", [paragraph]), part("</sup>", [paragraph], .inlineHTML),
            part("<mark>", [paragraph], .inlineHTML), part("m", [paragraph]), part("</mark>", [paragraph], .inlineHTML),
        ]
        XCTAssertEqual(article(parts)?.blocks, [.paragraph(.concat([
            .italic(.bold(.plain("a"))), .strikethrough(.plain("b")), .fixed(.plain("c")),
            .underline(.plain("u")), .subscript(.plain("d")), .superscript(.plain("e")), .marked(.plain("m")),
        ]))])
    }

    func testLinksPassTheFilterAndRefusedOnesBecomeWords() {
        let parts = [part("a", [paragraph], link: "https://example.com/a"), part("b", [paragraph], link: "tg://resolve?domain=b"), part("c", [paragraph], link: "https://blocked.example"), part("d", [paragraph])]
        XCTAssertEqual(article(parts, link: { $0.contains("blocked") ? nil : $0 == "https://example.com/a" ? "shown" : $0 })?.blocks, [.paragraph(.concat([
            .url(text: .plain("a"), url: "shown", webpageId: nil), .url(text: .plain("b"), url: "tg://resolve?domain=b", webpageId: nil), .plain("cd"),
        ]))])
        XCTAssertEqual(article(parts, link: { _ in nil })?.blocks, [.paragraph(.plain("abcd"))])
    }

    func testFormulasBuildMediaWithScaledWidth() throws {
        let id = EngineMedia.Id(namespace: Namespaces.Media.LocalImage, id: 1), second = EngineMedia.Id(namespace: Namespaces.Media.LocalImage, id: 2)
        let inline = RichText.image(id: id, dimensions: PixelDimensions(width: 11, height: 5))
        let page = try XCTUnwrap(article([
            part("🦆 TGMDMATH1TGMD, TGMDMATH1TGMD TGMDMATH9TGMD", [paragraph]), part("TGMDMATH2TGMD", [Component(identity: 2, kind: 0)]), part("TGMDMATH3TGMD", [Component(identity: 3, kind: 0)]),
        ], formulas: [formula(1, size: CGSize(width: 10.2, height: 5)), formula(2, block: true, size: CGSize(width: 20, height: 5)), formula(3, block: true, size: nil), formula(4, size: CGSize(width: 1, height: 5))]))
        XCTAssertEqual(page.blocks, [
            .paragraph(.concat([.plain("🦆 "), inline, .plain(", "), inline, .plain(" TGMDMATH9TGMD")])),
            .image(id: second, caption: InstantPageCaption(text: .empty, credit: .empty), url: nil, webpageId: nil, spoiler: false), .paragraph(.plain("x^3")),
        ])
        XCTAssertEqual(page.media.count, 2)
        for (id, latex, width) in [(id, "x^1", 10.2), (second, "x^2", 20)] {
            let media = try XCTUnwrap(page.media[id]?._asMedia() as? InstantPageFormulaMedia)
            XCTAssertEqual(media.latex, latex)
            XCTAssertEqual(try XCTUnwrap(media.attachment(fontSize: 20, textColor: PlatformColor(red: 0, green: 0, blue: 0))).rendered.size.width, width * 1.12, accuracy: 0.001)
        }
    }

    func testTheWebpageTakesItsTitleFromTheHeadingOrTheFile() throws {
        func webpage(_ parts: [Part], _ name: String?) throws -> TelegramMediaWebpageLoadedContent? {
            let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: 7), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [],
                                         immediateThumbnailData: nil, mimeType: "text/markdown", size: nil, attributes: name.map { [.FileName(fileName: $0)] } ?? [], alternativeRepresentations: [])
            let page = try XCTUnwrap(read(markdown(parts))).webpage(file: file, fileURL: url)
            XCTAssertEqual(page.webpageId, EngineMedia.Id(namespace: Namespaces.Media.LocalWebpage, id: file.fileId.id))
            guard case let .Loaded(content) = page.content else { return nil }
            return content
        }
        let list = [Component(identity: 5, kind: 0), Component(identity: 4, kind: 4, value: 1), Component(identity: 3, kind: 3)]
        let titled = try webpage([part("Title", [Component(identity: 1, kind: 1, value: 1)]), part("item", list)], "notes.md")
        XCTAssertEqual([titled?.title, titled?.text, titled?.url], ["Title", "item", url.absoluteString])
        XCTAssertEqual(try webpage([part("text", [paragraph])], "notes.md")?.title, "notes")
        XCTAssertEqual(try webpage([part("text", [paragraph])], nil)?.title, "guide")
    }

    func testEachMarkdownFileHasItsOwnPageId() {
        let ids = [1, 2, 1].map { MarkdownArticle.webpageId(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: $0)) }
        XCTAssertNotEqual(ids[0], ids[1])
        XCTAssertEqual(ids[0], ids[2])
        XCTAssertEqual(ids[0].namespace, Namespaces.Media.LocalWebpage)
    }
}
