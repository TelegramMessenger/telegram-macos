import XCTest
@testable import DocumentXPC
@testable import DocumentServer

@available(macOS 12.0, *)
final class DocumentMarkdownWireTests: XCTestCase {
    func testSmallMarkdownHasBoundedTransportOverhead() throws {
        let value = try XCTUnwrap(DocumentParser.importMarkdown(data: Data("# Title\n\n**bold** [link](a.md)\n".utf8)))
        let wire = try XCTUnwrap(DocumentWire.encode(value))
        XCTAssertLessThan(wire.count, 512)
        let decoded = try XCTUnwrap(DocumentWire.decode(DocumentMarkdownText.self, data: wire))
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(try encoder.encode(value), try encoder.encode(decoded))
    }

    func testEveryTruncationTrailingBytesAndSlicedData() throws {
        let value = try XCTUnwrap(DocumentParser.importMarkdown(data: Data("> **🦆** [link](other.md)\n".utf8)))
        let wire = try XCTUnwrap(DocumentWire.encode(value))
        for count in 0 ..< wire.count {
            XCTAssertNil(DocumentWire.decode(DocumentMarkdownText.self, data: Data(wire.prefix(count))))
        }
        XCTAssertNil(DocumentWire.decode(DocumentMarkdownText.self, data: wire + Data([0])))
        let padded = Data([9, 8, 7]) + wire
        XCTAssertEqual(DocumentWire.decode(DocumentMarkdownText.self, data: padded.dropFirst(3))?.text, value.text)
    }

    func testCorruptScalarFlagsUTF8AndCountsFailClosed() throws {
        let value = try XCTUnwrap(DocumentParser.importMarkdown(data: Data("# x".utf8)))
        let wire = try XCTUnwrap(DocumentWire.encode(value))
        for offset in [8, 13, 17, 21, 25, 29, 33, 37, 41, 45, 49] {
            var changed = wire
            changed.replaceSubrange(offset ..< offset + 4, with: [255, 255, 255, 255])
            XCTAssertNil(DocumentWire.decode(DocumentMarkdownText.self, data: changed), "offset \(offset)")
        }
        var invalidUTF8 = wire
        invalidUTF8[12] = 255
        XCTAssertNil(DocumentWire.decode(DocumentMarkdownText.self, data: invalidUTF8))
    }

    func testImmutableMarkdownDoesNotRepeatGraphValidation() {
        let runs = (0 ..< 8192).map { DocumentMarkdownText.Run(location: $0, length: 1, components: [.init(identity: 1, kind: 0)], inline: 0, link: nil, image: nil, alternate: nil) }
        let value = DocumentMarkdownText(text: String(repeating: "x", count: runs.count), runs: runs)
        let start = DispatchTime.now().uptimeNanoseconds
        for _ in 0 ..< 128 { XCTAssertTrue(value.isValid) }
        XCTAssertLessThan(DispatchTime.now().uptimeNanoseconds - start, 100_000_000)
    }
}
