import DocumentMessages
import DocumentRecords
import XCTest

final class DocumentImportMessagesTests: XCTestCase {
    private func replacing(_ data: Data, _ index: Int, _ byte: UInt8) -> Data {
        var data = data
        data[data.startIndex + index] = byte
        return data
    }

    func testInlineMarkdownKeepsEveryEntityAndRejectsEveryTruncation() throws {
        let kinds: [DocumentInlineMarkdown.Entity.Kind] = [.Bold, .Italic, .Code, .Strikethrough, .Spoiler, .Pre(language: nil), .Pre(language: ""), .Pre(language: "swift"), .BlockQuote(isCollapsed: false), .BlockQuote(isCollapsed: true), .TextUrl(url: "https://example.org")]
        let value = DocumentInlineMarkdown(text: "😀 " + String(repeating: "й", count: kinds.count), entities: kinds.enumerated().map { .init(range: $0 + 3 ..< $0 + 4, type: $1) }, wantsPage: true)
        let data = try XCTUnwrap(DocumentInlineMarkdownWire.encode(value))
        let decoded = try XCTUnwrap(DocumentInlineMarkdownWire.decode(data))
        XCTAssertEqual(decoded.text, value.text)
        XCTAssertEqual(decoded.entities.map(\.type), kinds)
        XCTAssertEqual(decoded.entities.map(\.range), value.entities.map(\.range))
        XCTAssertTrue(decoded.wantsPage)
        for count in 0 ..< data.count { XCTAssertNil(DocumentInlineMarkdownWire.decode(data.prefix(count))) }
        XCTAssertNil(DocumentInlineMarkdownWire.decode(data + [0]))
    }

    func testForgedInlineMarkdownIsRejected() throws {
        let data = try XCTUnwrap(DocumentInlineMarkdownWire.encode(.init(text: "ab", entities: [.init(range: 0 ..< 1, type: .Bold)], wantsPage: false)))
        XCTAssertEqual(data.count, 34)
        for (index, byte) in [(7, 2), (8, 2), (16, 0xff), (18, 2), (22, 2), (26, 0), (26, 3), (29, 0xff), (30, 7), (30, 10)] as [(Int, UInt8)] {
            XCTAssertNil(DocumentInlineMarkdownWire.decode(replacing(data, index, byte)), "\(index) \(byte)")
        }
        for entity in [DocumentInlineMarkdown.Entity(range: 0 ..< 3, type: .Bold), .init(range: 0 ..< 1, type: .TextUrl(url: "javascript:alert(1)")), .init(range: 0 ..< 1, type: .Pre(language: String(repeating: "x", count: 257)))] {
            XCTAssertNil(DocumentInlineMarkdownWire.encode(.init(text: "ab", entities: [entity], wantsPage: false)))
        }
        XCTAssertNil(DocumentInlineMarkdownWire.decode(replacing(try XCTUnwrap(DocumentInlineMarkdownWire.encode(.init(text: "😀", entities: [.init(range: 0 ..< 2, type: .Bold)], wantsPage: false))), 28, 1)))
    }

    func testARunPastTheReturnedTextIsRejected() throws {
        let data = try XCTUnwrap(DocumentTextWire.encode(.init(text: "ab", runs: [.init(location: 0, length: 2, bold: true)])))
        XCTAssertNotNil(DocumentTextWire.decode(data))
        XCTAssertNil(DocumentTextWire.decode(replacing(data, 22, 3)))
        XCTAssertNil(DocumentTextWire.decode(replacing(data, 18, 1)))
        for count in 0 ..< data.count { XCTAssertNil(DocumentTextWire.decode(data.prefix(count))) }
        XCTAssertNil(DocumentTextWire.encode(.init(text: "ab", runs: [.init(location: 1, length: 2)])))
    }

    func testContactRepliesRejectForgedFields() throws {
        let contact = DocumentContact(fields: [.init(kind: .email, label: "work", value: "a@example.org", identifier: "1")], organizationName: "", jobTitle: "", birthday: DateComponents(month: 2, day: 29), givenName: "Аліса")
        let data = try XCTUnwrap(DocumentContactWire.encode(contact))
        let decoded = try XCTUnwrap(DocumentContactWire.decode(data))
        XCTAssertEqual(decoded.givenName, "Аліса")
        XCTAssertEqual(decoded.birthday, contact.birthday)
        XCTAssertEqual(decoded.fields.map(\.value), ["a@example.org"])
        for count in 0 ..< data.count { XCTAssertNil(DocumentContactWire.decode(data.prefix(count))) }
        XCTAssertNil(DocumentContactWire.decode(data + [0]))
        XCTAssertNil(DocumentContactWire.decode(Data(count: DocumentContactLimits.maximumReplyBytes + 1)))
        XCTAssertNil(DocumentContactWire.encode(.init(fields: [], organizationName: String(repeating: "x", count: 1025), jobTitle: "", birthday: nil)))
    }
}
