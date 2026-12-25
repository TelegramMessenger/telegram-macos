import XCTest
@testable import DocumentXPC
@testable import DocumentServer
@testable import DocumentTextCore

final class DocumentExternalPreviewTests: XCTestCase {
    @available(macOS 12.0, *)
    func testMarkdownPreprocessingOccursWithOriginalBytesInsideService() throws {
        let source = "# Title\n\n\\(x^2\\)\n\n```\n$$literal$$\n```"
        let result = try XCTUnwrap(DocumentParser.importPreparedMarkdown(data: Data(source.utf8)))
        XCTAssertTrue(result.isValid)
        XCTAssertEqual(result.formulas.count, 1)
        XCTAssertEqual(result.formulas.first?.latex, "x^2")
        XCTAssertTrue(result.markdown.text.contains("$$literal$$"))
        XCTAssertNil(DocumentParser.importPreparedMarkdown(data: Data(String(repeating: "a", count: 32_769).utf8)))
        let roundtrip = try XCTUnwrap(DocumentWire.decode(DocumentPreparedMarkdown.self, data: DocumentWire.encode(result)))
        XCTAssertTrue(roundtrip.isValid)
    }

    func testInlineMarkdownHasBoundedScalarEntitiesAndSafeLinks() throws {
        let source = "# Title\n**bold** [safe](https://example.org) [unsafe](file:///tmp/a)"
        let value = try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data(source.utf8), arriving: false))
        XCTAssertTrue(value.isValid)
        XCTAssertTrue(value.wantsPage)
        XCTAssertTrue(value.text.contains("bold"))
        XCTAssertTrue(value.entities.contains { $0.type == .Bold })
        XCTAssertTrue(value.entities.contains { $0.type == .TextUrl(url: "https://example.org") })
        XCTAssertFalse(value.entities.contains { $0.type == .TextUrl(url: "file:///tmp/a") })
        XCTAssertNil(DocumentInlineMarkdownParser.parse(data: Data(repeating: 65, count: 2_097_153), arriving: false))
        XCTAssertNil(DocumentInlineMarkdownParser.parse(data: Data(String(repeating: "a", count: 400_001).utf8), arriving: false))
    }

    func testFileReaderBoundsRTFDAndRejectsSymlinkAndOversize() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bundle = root.appendingPathComponent("example.rtfd")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: false)
        let text = Data("{\\rtf1 received}".utf8)
        try text.write(to: bundle.appendingPathComponent("TXT.rtf"))
        try Data(repeating: 0, count: 3_000_000).write(to: bundle.appendingPathComponent("attachment.bin"))
        XCTAssertEqual(DocumentFilePreview.read(bundle)?.data, text)
        let link = root.appendingPathComponent("link.rtf")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: bundle.appendingPathComponent("TXT.rtf"))
        XCTAssertNil(DocumentFilePreview.read(link))
        try Data(repeating: 65, count: 2_097_153).write(to: root.appendingPathComponent("large.md"))
        XCTAssertNil(DocumentFilePreview.read(root.appendingPathComponent("large.md")))
        XCTAssertNil(DocumentFilePreview.read(URL(string: "https://example.org" + bundle.appendingPathComponent("TXT.rtf").path)!))
        let unnamed = root.appendingPathComponent("resource")
        try text.write(to: unnamed)
        XCTAssertEqual(DocumentFilePreview.read(unnamed, formatHint: "rtf")?.data, text)
        XCTAssertNil(DocumentFilePreview.read(unnamed, formatHint: "html"))
    }

    func testInlineMarkdownKeepsSafeBareURLs() throws {
        let parsed = try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data("See https://example.org and file:///tmp/local".utf8), arriving: false))
        XCTAssertTrue(parsed.entities.contains { $0.type == .TextUrl(url: "https://example.org") })
        XCTAssertFalse(parsed.entities.contains { $0.type == .TextUrl(url: "file:///tmp/local") })
    }

    func testOlderMarkdownPreviewAcceptsUTF16WithByteOrderMark() throws {
        for encoding in [String.Encoding.utf16LittleEndian, .utf16BigEndian] {
            var data = encoding == .utf16LittleEndian ? Data([0xff, 0xfe]) : Data([0xfe, 0xff])
            data.append(try XCTUnwrap("**Received** 😀".data(using: encoding)))
            let parsed = try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: data, arriving: false))
            XCTAssertEqual(parsed.text, "Received 😀")
            XCTAssertTrue(parsed.entities.contains { $0.type == .Bold })
        }
    }

    func testPreviewRoutesIncludeOlderMarkdownAndRTFD() {
        for ext in ["md", "markdown", "rtf", "rtfd", "svg", "SVG"] {
            XCTAssertTrue(DocumentFilePreview.requiresIsolation(extension: ext))
        }
        XCTAssertFalse(DocumentFilePreview.requiresIsolation(extension: "png"))
        XCTAssertEqual(DocumentFilePreview.format(extension: "", mimeType: "text/markdown; charset=utf-8"), "md")
        XCTAssertEqual(DocumentFilePreview.format(extension: "txt", mimeType: "APPLICATION/RTF"), "rtf")
        XCTAssertEqual(DocumentFilePreview.format(extension: "png", mimeType: "image/svg+xml"), "svg")
        XCTAssertEqual(DocumentFilePreview.format(extension: "", mimeType: "application/rtfd"), "rtfd")
        XCTAssertNil(DocumentFilePreview.format(extension: "png", mimeType: "image/png"))
    }

    func testPreparedSVGRejectsInvalidDimensionsAndTruncation() throws {
        let validate = try XCTUnwrap(DocumentParser.previews.preparedSVG).validate
        let header = Data([0, 16, 0, 0, 1, 0, 0, 0])
        XCTAssertTrue(validate(header + [3, 7]))
        XCTAssertFalse(validate(Data([1, 16, 0, 0, 1, 0, 0, 0])))
        XCTAssertFalse(validate(header + [6, 0, 0]))
        XCTAssertFalse(validate(header + [4, 0, 0, 128, 127, 0, 0, 0, 0]))
        for bytes in [Data(), Data(repeating: 255, count: 8), Data([1, 0, 0, 0, 1, 0, 0, 0, 255])] {
            let input = DocumentFaviconInput(data: bytes, size: CGSize(width: 90, height: 90), scale: 2, allowSVG: true)
            XCTAssertNil(DocumentNativeParser.parse(data: DocumentWire.encode(input) ?? Data(), kind: .preparedSVG))
        }
    }

    func testCompressedWallpaperInflatesInsideDocumentService() throws {
        let bytes = try XCTUnwrap(Data(base64Encoded: "H4sIAAAAAAAC/7MpLktXqMjNySu2VcooKSmw0tcvLy/XKzfWyy9K1zcyMDDQB6pQUijPTCnJsFUyUVLISM1MzygBMe1silKTS7BK6dvZgPTZAQAT6jFqXwAAAA=="))
        let value = try XCTUnwrap(DocumentParser.wallpaperSVG(.init(data: bytes, size: CGSize(width: 4, height: 4), pattern: nil, render: true)))
        XCTAssertNotNil(value.image)
        XCTAssertNil(DocumentParser.wallpaperSVG(.init(data: Data(bytes.prefix(20)), size: CGSize(width: 4, height: 4), pattern: nil, render: true)))
    }

    func testWallpaperBitmapSharesDocumentBoundary() throws {
        let data = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAIAAAAmkwkpAAAAEElEQVR42mP4z8AARwzEcQCukw/xOF6MEQAAAABJRU5ErkJggg=="))
        let result = try XCTUnwrap(DocumentParser.wallpaperSVG(.init(data: data, size: CGSize(width: 4, height: 4), pattern: nil, render: true)))
        XCTAssertEqual(result.image?.width, 4)
    }

    func testLockdownSanitizesLinksImagesAndRejectsExpansionAndOversize() throws {
        let lockdown = DocumentMarkdownLockdown(imageWithAlt: "{alt} (image from {host})", image: "(image from {host})")
        XCTAssertNil(DocumentLockdownMarkdown.sanitize(String(repeating: "![a](https://example.org) ", count: 100), labels: .init(imageWithAlt: String(repeating: "x", count: 4096), image: "")))
        let transformed = try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data("[Example](https://www.example.org) ![Cat](https://images.org/cat.png) ![](https://images.org/a) <img src='https://evil.org'> [Unsafe](file:///tmp/a)".utf8), arriving: false, lockdown: lockdown))
        XCTAssertEqual(transformed.text, "Example (example.org) Cat (image from images.org) (image from images.org)  Unsafe")
        XCTAssertTrue(transformed.entities.isEmpty)
        XCTAssertFalse(transformed.wantsPage)
        XCTAssertTrue(transformed.isValid)

        let brackets = String(repeating: "[", count: 10_000)
        XCTAssertEqual(DocumentInlineMarkdownParser.parse(data: Data(brackets.utf8), arriving: false, lockdown: lockdown)?.text, brackets)
        XCTAssertNil(DocumentInlineMarkdownParser.parse(data: Data(String(repeating: "[", count: 400_001).utf8), arriving: false, lockdown: lockdown))
        XCTAssertNil(DocumentInlineMarkdownParser.parse(data: Data("valid".utf8), arriving: false, lockdown: .init(imageWithAlt: String(repeating: "x", count: 4097), image: "")))

        let literal = try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data("![{host} [Join](tg://login)](https://images.org/a) [Site](https://www.example.org)".utf8), arriving: false, lockdown: lockdown))
        XCTAssertFalse(literal.entities.contains { if case .TextUrl = $0.type { return true }; return false })
        XCTAssertFalse(literal.wantsPage)
    }
}
