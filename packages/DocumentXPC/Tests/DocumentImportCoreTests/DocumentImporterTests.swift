import DocumentImportCore
import DocumentMessages
import DocumentRecords
import XCTest

final class DocumentImporterTests: XCTestCase {
    private let labels = DocumentMarkdownLockdown(imageWithAlt: "{alt} (image from {host})", image: "(image from {host})")

    private func send(_ request: DocumentImportRequest) throws -> DocumentImportReply {
        let data = DocumentImporter.reply(to: try XCTUnwrap(request.encode()))
        return try XCTUnwrap(DocumentImportReply(data, answering: request))
    }

    private func text(_ source: String, _ format: DocumentTextFormat = .sanitizedHTML) throws -> DocumentAttributedText? {
        guard case let .text(value) = try send(.text(Data(source.utf8), format)) else { return nil }
        return value
    }

    private func markdown(_ source: String, _ format: DocumentTextFormat = .inlineMarkdown, _ lockdown: DocumentMarkdownLockdown? = nil) throws -> DocumentInlineMarkdown? {
        guard case let .inlineMarkdown(value) = try send(.text(Data(source.utf8), format, lockdown)) else { return nil }
        return value
    }

    private func contact(_ source: String) throws -> DocumentContact? {
        guard case let .contact(value) = try send(.contact(Data(source.utf8))) else { return nil }
        return value
    }

    private func phones(_ values: [String]) throws -> [String]? {
        let lines = values.map { "TEL:\($0)\r\n" }.joined()
        return try contact("BEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Alice;;;\r\n\(lines)END:VCARD\r\n")?.fields.map(\.value)
    }

    private func isRejected(_ request: DocumentImportRequest) throws -> Bool {
        if case .rejected = try send(request) { return true }
        return false
    }

    func testHTMLTableKeepsCellAndRowBoundaries() throws {
        let source = "<table><tr><th>Qty</th>\n <th>Unit</th></tr><tr><td><b>😀</b><td></td><td><a href='https://example.org'>34</a></table>"
        for format in [DocumentTextFormat.html, .sanitizedHTML] {
            let result = try XCTUnwrap(text(source, format))
            XCTAssertEqual(result.text, "Qty\tUnit\n😀\t\t34\n")
            let bold = try XCTUnwrap(result.runs.first(where: \.bold))
            XCTAssertEqual(NSRange(location: bold.location, length: bold.length), NSRange(location: 9, length: 2))
            let link = try XCTUnwrap(result.runs.first(where: { $0.link == "https://example.org" }))
            XCTAssertEqual(NSRange(location: link.location, length: link.length), NSRange(location: 13, length: 2))
            let nested = "<table><tr><td>A<table><tr><td>B<td>C</table><td>D</table>"
            XCTAssertEqual(try text(nested, format)?.text, "A\nB\tC\n\tD\n")
        }
    }

    func testHTMLKeepsTextAndDropsOutsideResources() throws {
        let source = "<p>Hello <b>bold</b> <a href=\"https://example.org\">site</a> 😀</p><script>alert(1)</script><img src=\"https://evil.example/x.png\"><a href=\"javascript:alert(1)\">bad</a>"
        let value = try XCTUnwrap(text(source))
        XCTAssertTrue(value.text.contains("Hello bold site 😀"))
        XCTAssertFalse(value.text.contains("alert"))
        XCTAssertEqual(value.runs.compactMap(\.link), ["https://example.org"])
        let units = Array(value.text.utf16)
        let bold = value.runs.filter(\.bold).map { String(decoding: units[$0.location ..< $0.location + $0.length], as: UTF16.self).trimmingCharacters(in: .whitespaces) }
        XCTAssertEqual(bold, ["bold"])
        XCTAssertEqual(try text("<p>plain</p>", .html)?.text.trimmingCharacters(in: .whitespacesAndNewlines), "plain")
    }

    func testMarkdownKeepsItsEntitiesAndFormat() throws {
        let value = try XCTUnwrap(markdown("**bold** 😀 [web](https://example.org) ||hidden||"))
        XCTAssertEqual(value.text, "bold 😀 web hidden")
        XCTAssertEqual(value.entities.map(\.type), [.Bold, .TextUrl(url: "https://example.org"), .Spoiler])
        XCTAssertEqual(value.entities.map(\.range), [0 ..< 4, 8 ..< 11, 12 ..< 18])
        XCTAssertEqual(try markdown("open **mark", .streamingMarkdown)?.text, DocumentImporter.inlineMarkdown(Data("open **mark".utf8), format: .streamingMarkdown)?.text)
        XCTAssertEqual(try markdown("**sent**", .outgoingMarkdown)?.entities.map(\.type), [.Bold])
    }

    func testLockdownKeepsLabelsAndNoLinks() throws {
        let value = try XCTUnwrap(markdown("[Example](https://www.example.org) ![Cat](https://images.org/cat.png)", .inlineMarkdown, labels))
        XCTAssertEqual(value.text, "Example (example.org) Cat (image from images.org)")
        XCTAssertTrue(value.entities.isEmpty)
        XCTAssertFalse(value.wantsPage)
    }

    func testContactKeepsItsFieldsAndFormatsThePhone() throws {
        let value = try XCTUnwrap(contact("BEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Alice;;;\r\nORG:Café\r\nTEL;TYPE=CELL:14155552671\r\nEMAIL:a@example.org\r\nEND:VCARD\r\n"))
        XCTAssertEqual([value.givenName, value.familyName, value.organizationName], ["Alice", "Example", "Café"])
        XCTAssertEqual(value.fields.map(\.kind), [.phone, .email])
        XCTAssertEqual(value.fields.map(\.value), ["+1 415-555-2671", "a@example.org"])
    }

    func testContactPhonesAreFormattedOrKeptAsWritten() throws {
        let formatted = [
            ("+442079460018", "+44 20 7946 0018"),
            ("971501234567", "+971 50 123 4567"),
            ("+1 (415) 555-2671 ext. 42", "+1 415-555-2671 ext. 42"),
            ("1 800 FLOWERS", "+1 800-356-9377"),
            ("7999", "+7 999")
        ]
        let kept = ["8 (999) 123-45-67", "441", "7999\u{1F4DE}1234567", "not a phone", "5551234;phone-context=", String(repeating: "1", count: 250), String(repeating: "\u{1F600}", count: 1024)]
        XCTAssertEqual(try phones(formatted.map(\.0) + kept), formatted.map(\.1) + kept)
    }

    func testEmptyPhonesAreSkippedAndAnOversizedOneRejectsTheContact() throws {
        XCTAssertEqual(try phones(["", " ", "1"]), ["1"])
        XCTAssertNil(try phones(["1", String(repeating: "1", count: 2049)]))
    }

    func testInvalidEncodingIsRejected() throws {
        let broken = Data([0xff, 0x00, 0xff])
        for request in [.text(broken, .sanitizedHTML), .text(broken, .html), .text(broken, .inlineMarkdown), .contact(broken)] as [DocumentImportRequest] {
            XCTAssertTrue(try isRejected(request), "\(request)")
        }
    }

    func testExcessiveNestingIsRejected() throws {
        XCTAssertNotNil(try text(String(repeating: "<div>", count: 32) + "deep" + String(repeating: "</div>", count: 32)))
        XCTAssertNil(try text(String(repeating: "<div>", count: 65) + "deep" + String(repeating: "</div>", count: 65)))
    }

    func testOversizedContactsAreRejected() throws {
        let card = "BEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Alice;;;\r\nTEL:1\r\nEND:VCARD\r\n"
        XCTAssertNotNil(try contact(String(repeating: card, count: DocumentContactLimits.maximumCards)))
        XCTAssertNil(try contact(String(repeating: card, count: DocumentContactLimits.maximumCards + 1)))
        XCTAssertNil(try contact("BEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Alice;;;\r\nORG:" + String(repeating: "x", count: 1025) + "\r\nTEL:1\r\nEND:VCARD\r\n"))
        XCTAssertNil(DocumentImportRequest.contact(Data(count: DocumentLimits.maximumContactBytes + 1)).encode())
    }

    func testRichTextIsReadWithoutAppKit() throws {
        let source = "{\\rtf1\\ansi {\\b bold} {\\field{\\*\\fldinst HYPERLINK \"https://example.org\"}{\\fldrslt site}}\\par}"
        for format in [DocumentTextFormat.rtf, .sanitizedRTF] {
            let value = try XCTUnwrap(text(source, format))
            XCTAssertEqual(value.text, "bold site\n")
            XCTAssertEqual(value.runs.first?.bold, true)
            XCTAssertEqual(value.runs.compactMap(\.link), ["https://example.org"])
        }
        XCTAssertTrue(try isRejected(.text(Data("text".utf8), .sanitizedRTF)))
    }

    private func flatRTFD(_ entries: [(String, Data)]) -> Data {
        var file = DocumentWireWriter(data: Data("rtfd".utf8))
        file.integer(0)
        file.integer(3)
        file.integer(entries.count)
        for (name, _) in entries { file.string(name) }
        for (_, bytes) in entries { file.integer(bytes.count) }
        for (_, bytes) in entries { file.data.append(bytes) }
        return file.data
    }

    private func member(_ source: String, attributes: Data? = nil) -> Data {
        let bytes = Data(source.utf8)
        var file = DocumentWireWriter(data: Data())
        file.integer(1)
        if let attributes {
            file.integer(0x8000_0000)
            file.integer(bytes.count)
            file.content(attributes)
            file.data.append(bytes)
        } else {
            file.content(bytes)
        }
        return file.data
    }

    func testFlatRTFDImportsOnlyTheSanitizedTextMember() throws {
        let source = #"{\rtf1 {\b bold} {{\NeXTGraphic photo.tif \width240 \height300}\'ac}{\field{\*\fldinst HYPERLINK "https://example.org"}{\fldrslt site}}}"#
        let attachment = member(#"{\rtf1 not the document}"#)
        for metadata in [nil, Data([0, 7, 42])] {
            let main = member(source, attributes: metadata)
            let data = flatRTFD([("photo.tif", attachment), ("TXT.rtf", main), (".", attachment)])
            guard case let .text(value) = try send(.text(data, .sanitizedRTFD)) else { return XCTFail("No preview") }
            XCTAssertEqual(value.text, "bold site")
            XCTAssertEqual(value.runs.first?.bold, true)
            XCTAssertEqual(value.runs.compactMap(\.link), ["https://example.org"])
            XCTAssertTrue(value.isSanitized)
            XCTAssertTrue(try isRejected(.text(data, .rtfd)))
            for end in 1 ..< data.count {
                XCTAssertTrue(try isRejected(.text(data.prefix(end), .sanitizedRTFD)), "prefix \(end)")
            }
        }
    }

    func testFlatRTFDRejectsInconsistentDirectoriesAndMembers() throws {
        let body = member(#"{\rtf1 text}"#)
        let main = ("TXT.rtf", body)
        let file = flatRTFD([main])
        for data in [flatRTFD([]), flatRTFD([main, main]), flatRTFD([("folder/TXT.rtf", body)]),
                     flatRTFD([("TXT.rtf", member("plain"))]), flatRTFD([("TXT.rtf", file)]), file + Data([0])] {
            XCTAssertTrue(try isRejected(.text(data, .sanitizedRTFD)))
        }
        let extended = flatRTFD([("TXT.rtf", member(#"{\rtf1 text}"#, attributes: Data([1])))])
        for field in [0, 4, 8, 12, 16, 27, 31, 35, 39, 43] {
            var broken = extended
            broken.replaceSubrange(field ..< field + 4, with: [255, 255, 255, 255])
            XCTAssertTrue(try isRejected(.text(broken, .sanitizedRTFD)), "field \(field)")
        }
    }

    func testBareRTFIsNotAnRTFDDocument() throws {
        for format in [DocumentTextFormat.rtfd, .sanitizedRTFD] {
            XCTAssertTrue(try isRejected(.text(Data("{\\rtf1 text}".utf8), format)), "\(format)")
        }
        XCTAssertNil(DocumentImporter.inlineMarkdown(Data("text".utf8), format: .html))
    }

    func testMalformedRequestsAreRejected() throws {
        let rejection = DocumentImportReply.rejected.encode()
        let request = try XCTUnwrap(DocumentImportRequest.text(Data("**a**".utf8), .inlineMarkdown).encode())
        XCTAssertNotEqual(DocumentImporter.reply(to: request), rejection)
        for data in [Data(), Data([1, 2, 3]), request.dropLast(), request + [0]] {
            XCTAssertEqual(DocumentImporter.reply(to: data), rejection)
        }
    }
}
