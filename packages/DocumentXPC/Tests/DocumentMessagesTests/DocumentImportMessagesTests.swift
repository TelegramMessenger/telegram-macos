import DocumentMessages
import DocumentRecords
import XCTest

final class DocumentImportMessagesTests: XCTestCase {
    private let source = Data("text".utf8)
    private let labels = DocumentMarkdownLockdown(imageWithAlt: "{alt}", image: "зображення")

    private func replacing(_ data: Data, _ index: Int, _ byte: UInt8) -> Data {
        var data = data
        data[data.startIndex + index] = byte
        return data
    }

    private func describe(_ request: DocumentImportRequest?) -> String {
        switch request {
        case let .text(data, format, lockdown): return "text \(Array(data)) \(format) \(lockdown?.imageWithAlt ?? "-") \(lockdown?.image ?? "-")"
        case let .contact(data): return "contact \(Array(data))"
        case nil: return "none"
        }
    }

    func testRequestsKeepTheirValuesAndRejectEveryTruncation() throws {
        let formats: [DocumentTextFormat] = [.rtf, .rtfd, .html, .sanitizedRTF, .sanitizedRTFD, .sanitizedHTML, .inlineMarkdown, .streamingMarkdown, .outgoingMarkdown]
        let requests = formats.map { DocumentImportRequest.text(source, $0) } + [.text(source, .inlineMarkdown, labels), .text(source, .streamingMarkdown, labels), .contact(source)]
        for request in requests {
            let data = try XCTUnwrap(request.encode())
            XCTAssertEqual(describe(DocumentImportRequest(data)), describe(request))
            XCTAssertEqual(describe(DocumentImportRequest((Data([9]) + data).dropFirst())), describe(request))
            for count in 0 ..< data.count { XCTAssertNil(DocumentImportRequest(data.prefix(count)), "\(request) \(count)") }
            XCTAssertNil(DocumentImportRequest(data + [0]))
        }
        XCTAssertEqual(DocumentImportRequest.contact(Data([7])).encode(), Data([68, 79, 67, 73, 77, 80, 81, 1, 0, 0, 0, 0, 1, 0, 0, 0, 7]))
    }

    func testRequestsOutsideTheRulesAreNeverSent() {
        let long = DocumentMarkdownLockdown(imageWithAlt: String(repeating: "x", count: 4097), image: "")
        let requests: [DocumentImportRequest] = [
            .text(Data(), .html), .contact(Data()), .contact(Data(count: DocumentLimits.maximumContactBytes + 1)),
            .text(Data(count: DocumentTextPolicy.maximumInputBytes + 1), .sanitizedHTML), .text(Data(count: DocumentTextPolicy.maximumInputBytes + 1), .inlineMarkdown),
            .text(Data(count: DocumentLimits.maximumRichTextBytes), .html), .text(source, .html, labels), .text(source, .outgoingMarkdown, labels),
            .text(source, .inlineMarkdown, long), .text(source, .markdown), .text(source, .sanitizedMarkdown), .text(source, .preparedMarkdown),
        ]
        for request in requests { XCTAssertNil(request.encode()) }
        XCTAssertNotNil(DocumentImportRequest.text(Data(count: DocumentTextPolicy.maximumInputBytes), .sanitizedHTML).encode())
    }

    func testForgedRequestsAreRejected() throws {
        let data = try XCTUnwrap(DocumentImportRequest.text(source, .html).encode())
        XCTAssertNotNil(DocumentImportRequest(data))
        for (index, byte) in [(7, 2), (8, 4), (8, 11), (8, 13), (11, 0x80), (12, 1), (12, 2), (16, 5), (19, 0xff)] as [(Int, UInt8)] {
            XCTAssertNil(DocumentImportRequest(replacing(data, index, byte)), "\(index) \(byte)")
        }
        let locked = try XCTUnwrap(DocumentImportRequest.text(source, .inlineMarkdown, labels).encode())
        XCTAssertNil(DocumentImportRequest(replacing(locked, 20, 0xff)))
        XCTAssertNil(DocumentImportRequest(replacing(locked, 8, UInt8(DocumentTextFormat.outgoingMarkdown.rawValue))))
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
        let data = DocumentImportReply.text(.init(text: "ab", runs: [.init(location: 0, length: 2, bold: true)])).encode()
        XCTAssertNotNil(DocumentTextWire.decode(data))
        XCTAssertNil(DocumentTextWire.decode(replacing(data, 22, 3)))
        XCTAssertNil(DocumentTextWire.decode(replacing(data, 18, 1)))
        for count in 0 ..< data.count { XCTAssertNil(DocumentTextWire.decode(data.prefix(count))) }
        guard case .rejected? = DocumentImportReply(DocumentImportReply.text(.init(text: "ab", runs: [.init(location: 1, length: 2)])).encode(), answering: .text(source, .html)) else { return XCTFail("an invalid text was sent") }
    }

    func testContactRepliesRejectForgedFields() throws {
        let contact = DocumentContact(fields: [.init(kind: .email, label: "work", value: "a@example.org", identifier: "1")], organizationName: "", jobTitle: "", birthday: DateComponents(month: 2, day: 29), givenName: "Аліса")
        let data = DocumentImportReply.contact(contact).encode()
        let decoded = try XCTUnwrap(DocumentContactWire.decode(data))
        XCTAssertEqual(decoded.givenName, "Аліса")
        XCTAssertEqual(decoded.birthday, contact.birthday)
        XCTAssertEqual(decoded.fields.map(\.value), ["a@example.org"])
        for count in 0 ..< data.count { XCTAssertNil(DocumentContactWire.decode(data.prefix(count))) }
        XCTAssertNil(DocumentContactWire.decode(data + [0]))
        XCTAssertNil(DocumentContactWire.decode(Data(count: DocumentContactLimits.maximumReplyBytes + 1)))
        XCTAssertNil(DocumentContactWire.encode(.init(fields: [], organizationName: String(repeating: "x", count: 1025), jobTitle: "", birthday: nil)))
    }

    func testRepliesMustAnswerTheirRequest() throws {
        let plain = DocumentImportReply.text(.init(text: "a", runs: [])).encode()
        let unsafe = DocumentImportReply.text(.init(text: "a", runs: [.init(location: 0, length: 1, link: "file:///etc/passwd")])).encode()
        let bold = DocumentImportReply.inlineMarkdown(.init(text: "a", entities: [.init(range: 0 ..< 1, type: .Bold)], wantsPage: false)).encode()
        let link = DocumentImportReply.inlineMarkdown(.init(text: "a", entities: [.init(range: 0 ..< 1, type: .TextUrl(url: "https://example.org"))], wantsPage: false)).encode()
        let page = DocumentImportReply.inlineMarkdown(.init(text: "a", entities: [], wantsPage: true)).encode()
        let card = DocumentImportReply.contact(.init(fields: [], organizationName: "", jobTitle: "", birthday: nil)).encode()
        let html = DocumentImportRequest.text(source, .html), sanitized = DocumentImportRequest.text(source, .sanitizedHTML)
        let inline = DocumentImportRequest.text(source, .inlineMarkdown), locked = DocumentImportRequest.text(source, .inlineMarkdown, labels), contact = DocumentImportRequest.contact(source)
        let accepted: [(Data, [DocumentImportRequest])] = [(plain, [html, sanitized]), (unsafe, [html]), (bold, [inline, locked]), (link, [inline]), (page, [inline]), (card, [contact]), (DocumentImportReply.rejected.encode(), [html, sanitized, inline, locked, contact]), (Data(), [])]
        for (index, (data, requests)) in accepted.enumerated() {
            for request in [html, sanitized, inline, locked, contact] {
                XCTAssertEqual(DocumentImportReply(data, answering: request) != nil, requests.contains { describe($0) == describe(request) }, "\(index) \(describe(request))")
            }
        }
    }
}
