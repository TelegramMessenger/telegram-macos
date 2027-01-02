import DocumentContactCore
import DocumentRecords
import XCTest

final class DocumentRecordsTests: XCTestCase {
    func testSubjectSelectionFlipsTheMaskAndFallsBackToAllInstances() {
        let all = IndexSet([1, 3])
        func selection(_ point: CGPoint?, label: Int) -> IndexSet {
            DocumentSubject.instances(all, at: point, width: 4, height: 3) { x, y in
                XCTAssertEqual([x, y], [3, 2])
                return label
            }
        }
        let edge = CGPoint(x: 1, y: 0)
        XCTAssertEqual(selection(edge, label: 3), IndexSet(integer: 3))
        XCTAssertEqual(selection(edge, label: 2), all)
        XCTAssertEqual(selection(edge, label: 0), all)
        for point in [nil, CGPoint(x: CGFloat.nan, y: 1), CGPoint(x: 0, y: CGFloat.infinity)] {
            XCTAssertEqual(DocumentSubject.instances(all, at: point, width: 4, height: 3) { _, _ in XCTFail(); return 1 }, all)
        }
    }

    func testSubjectCropPacksRGBAWithoutRowPadding() throws {
        let bgra = Data([
            1, 2, 3, 8, 0, 0, 0, 0, 0, 0, 0, 0, 255, 255, 255, 255,
            0, 0, 0, 0, 1, 2, 3, 9, 4, 5, 6, 8, 255, 255, 255, 255,
            0, 0, 0, 0, 7, 8, 9, 0, 10, 11, 12, 255, 255, 255, 255, 255,
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 255, 255, 255, 255
        ])
        let result = try XCTUnwrap(DocumentSubject.crop(bgra: bgra, width: 3, height: 4, bytesPerRow: 16))
        XCTAssertEqual(result.subject.width, 2)
        XCTAssertEqual(result.subject.height, 2)
        XCTAssertEqual(result.subject.rect, CGRect(origin: CGPoint(x: 1.0 / 3, y: 0.25), size: CGSize(width: 2.0 / 3, height: 0.5)))
        XCTAssertEqual(result.rgba, Data([3, 2, 1, 9, 6, 5, 4, 8, 9, 8, 7, 0, 12, 11, 10, 255]))
        let lower = try XCTUnwrap(DocumentSubject.crop(bgra: bgra.dropFirst(32), width: 3, height: 2, bytesPerRow: 16))
        XCTAssertEqual(lower.subject.rect.origin.y, 0.5)
        XCTAssertEqual(lower.rgba, Data([12, 11, 10, 255]))
        XCTAssertNil(DocumentSubject.crop(bgra: bgra.prefix(16), width: 3, height: 1, bytesPerRow: 16))
        XCTAssertNil(DocumentSubject.crop(bgra: bgra.dropLast(), width: 3, height: 4, bytesPerRow: 16))
        XCTAssertNil(DocumentSubject.crop(bgra: bgra, width: 3, height: 4, bytesPerRow: 11))
        XCTAssertNil(DocumentSubject.crop(bgra: bgra, width: 3, height: 4, bytesPerRow: .max))
    }

    func testValidVCardKeepsDisplayedFields() throws {
        for (version, homePreference, mobilePreference) in [("3.0", "", ",PREF"), ("4.0", ";PREF=100", ";PREF=1")] {
            let data = Data("BEGIN:VCARD\r\nVERSION:\(version)\r\nN:Example;Alice;Jane;Dr.;Jr.\r\nFN:Dr. Alice Jane Example Jr.\r\nTEL;TYPE=HOME\(homePreference):+442079460000\r\nTEL;TYPE=CELL\(mobilePreference):+14155552671\r\nEMAIL;TYPE=HOME:alice@example.org\r\nADR;TYPE=HOME:;;1 Main St;London;;SW1;UK\r\nORG:Example\r\nTITLE:Engineer\r\nBDAY:1985-04-12\r\nURL;TYPE=HOME:https://example.org\r\nEND:VCARD\r\n".utf8)
            let contact = try XCTUnwrap(DocumentVCardParser.contact(data) { $0 })
            XCTAssertTrue(contact.isValid)
            XCTAssertEqual(contact.givenName, "Alice")
            XCTAssertEqual(contact.familyName, "Example")
            XCTAssertEqual(contact.middleName, "Jane")
            XCTAssertEqual(contact.namePrefix, "Dr.")
            XCTAssertEqual(contact.nameSuffix, "Jr.")
            XCTAssertEqual(contact.organizationName, "Example")
            XCTAssertEqual(contact.jobTitle, "Engineer")
            XCTAssertEqual(contact.birthday, DateComponents(year: 1985, month: 4, day: 12))
            XCTAssertEqual(contact.fields.map(\.kind), [.phone, .phone, .email, .url, .postal])
            XCTAssertEqual(contact.fields.map(\.identifier), ["phone-1", "phone-0", "email-0", "url-0", "postal-0"])
            XCTAssertEqual(contact.fields.map(\.value), ["+14155552671", "+442079460000", "alice@example.org", "https://example.org", "1 Main St\nLondon\nSW1\nUK"])
            XCTAssertEqual(contact.fields[0].label, "_$!<Mobile>!$_")
            XCTAssertEqual(contact.fields[3].label, "_$!<Home>!$_")
        }
        let leapDay = DocumentVCardParser.contact(Data("BEGIN:VCARD\r\nVERSION:4.0\r\nBDAY:--0229\r\nEND:VCARD\r\n".utf8)) { $0 }
        XCTAssertEqual(leapDay?.birthday, DateComponents(month: 2, day: 29))
    }

    func testVCardAllowsSpacesAfterItsMarks() throws {
        let card = "BEGIN:VCARD \r\nVERSION:3.0\r\nN:Example;Alice;;;\r\nTEL:1\r\nEND:VCARD\t \r\n"
        XCTAssertEqual(DocumentVCardParser.sources(Data((card + card).utf8))?.count, 2)
        XCTAssertNotNil(DocumentVCardParser.contact(Data(card.utf8)) { $0 })
        XCTAssertNil(DocumentVCardParser.sources(Data(card.replacingOccurrences(of: "BEGIN:VCARD", with: "BEGIN:VCARD x").utf8)))
    }

    func testVCardAdapterPreservesDecodedUnicodeAndPhoneFormatting() throws {
        let input = Data("BEGIN:VCARD\r\nVERSION:3.0\r\nN:Иванов;Jörg;;;\r\nTEL:123\r\nX-SOCIALPROFILE;type=twitter:https://example.org/john\r\nX-AIM:Alice Smith\r\nEND:VCARD\r\n".utf8)
        let source = try XCTUnwrap(DocumentVCardParser.sources(input)?.first)
        XCTAssertEqual(source.givenName, "Jörg")
        XCTAssertEqual(source.familyName, "Иванов")
        XCTAssertEqual(source.phones.first?.value, "123")
        XCTAssertEqual(source.socialProfiles.first?.value, "https://example.org/john")
        XCTAssertEqual(source.instantMessages.first?.value, "Alice Smith")
        let contact = try XCTUnwrap(DocumentVCardParser.contact(input) { "formatted " + $0 })
        XCTAssertEqual(contact.fields.map(\.kind), [.phone, .social, .instantMessage])
        XCTAssertEqual(contact.fields.map(\.value), ["formatted 123", "https://example.org/john", "Alice Smith"])
        XCTAssertNil(DocumentVCardParser.contact(input) { _ in nil })
    }

    func testInvalidEncodingIsRejected() {
        XCTAssertNil(DocumentVCardParser.sources(Data([0xff, 0x00, 0xff])))
        XCTAssertNil(DocumentVCardParser.contact(Data([0x80])) { $0 })
        XCTAssertNil(DocumentVCardParser.sources(Data([0xef, 0xbb, 0xbf]) + Data("BEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Alice;;;\r\nTEL:1\r\nEND:VCARD\r\n".utf8)))
        XCTAssertNil(DocumentVCardParser.sources(Data("BEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Al".utf8) + Data([0xff]) + Data("ice;;;\r\nTEL:1\r\nEND:VCARD\r\n".utf8)))
        XCTAssertNil(DocumentVCardParser.sources(Data("BEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Alice;;;\r\nORG:Caf".utf8) + Data([0xc3]) + Data("\r\nTEL:1\r\nEND:VCARD\r\n".utf8)))
    }

    func testOversizedContactsAreRejected() {
        XCTAssertNil(DocumentVCardParser.contact(Data()) { $0 })
        XCTAssertNil(DocumentVCardParser.contact(Data(repeating: 65, count: DocumentLimits.maximumContactBytes + 1)) { $0 })
        let card = "BEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Alice;;;\r\nFN:Alice Example\r\nTEL;TYPE=CELL:+14155552671\r\nEND:VCARD\r\n"
        XCTAssertNotNil(DocumentVCardParser.contact(Data(String(repeating: card, count: 16).utf8)) { $0 })
        XCTAssertNil(DocumentVCardParser.contact(Data(String(repeating: card, count: 17).utf8)) { $0 })
        let emails = (0..<17).map { "EMAIL:a\($0)@example.org\r\n" }.joined()
        XCTAssertNil(DocumentVCardParser.contact(Data(("BEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Alice;;;\r\n" + emails + "END:VCARD\r\n").utf8)) { $0 })
        XCTAssertNil(DocumentVCardParser.contact(Data(("BEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Alice;;;\r\nORG:" + String(repeating: "x", count: 1025) + "\r\nTEL:1\r\nEND:VCARD\r\n").utf8)) { $0 })
        let many = (0..<65).map { DocumentContact.Field(kind: .email, label: "work", value: "a@example.org", identifier: "email\($0)") }
        XCTAssertFalse(DocumentContact(fields: many, organizationName: "", jobTitle: "", birthday: nil).isValid)
        XCTAssertFalse(DocumentContact(fields: [], organizationName: String(repeating: "x", count: 1025), jobTitle: "", birthday: nil).isValid)
    }

    func testContactFieldRulesAndBirthdayBounds() {
        let emails = (0..<17).map { DocumentContact.Field(kind: .email, label: nil, value: "email", identifier: "e\($0)") }
        XCTAssertFalse(DocumentContact(fields: emails, organizationName: "", jobTitle: "", birthday: nil).isValid)
        XCTAssertTrue(DocumentContact(fields: Array(emails.prefix(16)), organizationName: "", jobTitle: "", birthday: nil).isValid)
        XCTAssertFalse(DocumentContact(fields: [emails[0], emails[0]], organizationName: "", jobTitle: "", birthday: nil).isValid)
        XCTAssertFalse(DocumentContact(fields: [], organizationName: "", jobTitle: "", birthday: DateComponents(year: 1985, month: 4, day: 12, hour: 1)).isValid)
        XCTAssertTrue(DocumentContact(fields: [], organizationName: "", jobTitle: "", birthday: DateComponents(month: 4, day: 12)).isValid)
        XCTAssertFalse(DocumentContact(fields: [.init(kind: .email, label: nil, value: "email", identifier: "job_company")], organizationName: "Example", jobTitle: "", birthday: nil).isValid)
    }

    func testPlainTextChecksStillRejectDamagedReplies() {
        let text = String(repeating: "a", count: DocumentTextPolicy.maximumTextUnits)
        XCTAssertTrue(DocumentAttributedText(text: text, runs: []).isSanitized)
        XCTAssertFalse(DocumentAttributedText(text: text + "b", runs: []).isSanitized)
        XCTAssertFalse(DocumentAttributedText(text: text, runs: [.init(location: text.utf8.count, length: 1)]).isValid)
        XCTAssertFalse(DocumentAttributedText(text: "a\u{fffc}b", runs: []).isSanitized)
        XCTAssertFalse(DocumentAttributedText(text: "abc", runs: [.init(location: 0, length: 3, link: "file:///test")]).isSanitized)
        XCTAssertFalse(DocumentAttributedText(text: "a😀b", runs: [.init(location: 0, length: 2)]).isValid)
        XCTAssertTrue(DocumentAttributedText(text: "a😀b", runs: [.init(location: 1, length: 2)]).isSanitized)
    }

    func testRunPastReturnedTextIsRejected() {
        XCTAssertFalse(DocumentAttributedText(text: "a", runs: [.init(location: 0, length: 2, bold: true)]).isValid)
        XCTAssertFalse(DocumentAttributedText(text: "ab", runs: [.init(location: 1, length: 2)]).isValid)
        XCTAssertFalse(DocumentAttributedText(text: "a", runs: [.init(location: 1, length: 1)]).isValid)
        XCTAssertFalse(DocumentAttributedText(text: "a😀b", runs: [.init(location: 1, length: 1, bold: true)]).isValid)
        XCTAssertTrue(DocumentAttributedText(text: "ab", runs: [.init(location: 0, length: 2, bold: true)]).isValid)
        XCTAssertTrue(DocumentAttributedText(text: "", runs: []).isValid)
    }

    func testTextReplyRejectsUnsafeAttributesAndKeepsAllowedOnes() {
        XCTAssertTrue(DocumentAttributedText(text: "bold link", runs: [.init(location: 0, length: 4, bold: true), .init(location: 5, length: 4, link: "https://telegram.org")]).isValid)
        XCTAssertFalse(DocumentAttributedText(text: "x", runs: [.init(location: 0, length: 1, fontSize: 0)]).isValid)
        XCTAssertFalse(DocumentAttributedText(text: "x", runs: [.init(location: 0, length: 1, foreground: [0, 0, 0])]).isValid)
        XCTAssertFalse(DocumentAttributedText(text: "x", runs: [.init(location: 0, length: 1, alignment: 9)]).isValid)
        XCTAssertFalse(DocumentAttributedText(text: String(repeating: "a", count: DocumentTextPolicy.maximumTextUnits + 1), runs: []).isSanitized)
        XCTAssertFalse(DocumentAttributedText(text: "x", runs: [.init(location: 0, length: 1, link: "javascript:alert(1)")]).isSanitized)
        XCTAssertTrue(DocumentAttributedText(text: "hello", runs: []).isSanitized)
        XCTAssertFalse(DocumentAttributedText(text: "\u{fffc}", runs: [.init(location: 0, length: 1, attachment: .init(data: Data([1]), filename: "a"))]).isSanitized)
    }

    func testDecodedRecordsCannotForgeValidation() throws {
        let json = Data(#"{"text":"🦆","runs":[{"location":0,"length":1,"bold":false,"italic":false,"monospaced":false}],"isValid":true}"#.utf8)
        XCTAssertFalse(try JSONDecoder().decode(DocumentAttributedText.self, from: json).isValid)
        let contact = DocumentContact(fields: [], organizationName: "", jobTitle: "", birthday: nil, givenName: String(repeating: "x", count: 1025))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(contact)) as? [String: Any])
        object["isValid"] = true
        XCTAssertFalse(try JSONDecoder().decode(DocumentContact.self, from: JSONSerialization.data(withJSONObject: object)).isValid)
    }

    func testPreviewsAndIconRequestsKeepTheirMessageFormat() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let preview = #"{"data":"AQIDBA==","height":1,"size":[16,12.5],"width":1}"#
        let picture = try JSONDecoder().decode(DocumentImagePreview.self, from: Data(preview.utf8))
        XCTAssertTrue(picture.isValid)
        XCTAssertEqual(picture.size, CGSize(width: 16, height: 12.5))
        XCTAssertEqual(String(decoding: try encoder.encode(picture), as: UTF8.self), preview)

        let input = #"{"allowSVG":true,"data":"AQ==","scale":1.5,"size":[20,24]}"#
        let request = try JSONDecoder().decode(DocumentFaviconInput.self, from: Data(input.utf8))
        XCTAssertTrue(request.isValid && request.allowSVG)
        XCTAssertEqual(request.scale, 1.5)
        XCTAssertEqual(request.size, CGSize(width: 20, height: 24))
        XCTAssertEqual(String(decoding: try encoder.encode(request), as: UTF8.self), input)
    }

    func testSubjectsNeedAnAreaInsideThePicture() {
        for (size, valid) in [(CGSize(width: 0.5, height: 0.25), true), (CGSize(width: 0, height: 0.25), false), (CGSize(width: 0.5, height: 0), false), (CGSize(width: 0.5, height: 0.95), false)] {
            XCTAssertEqual(DocumentSubject(width: 4, height: 4, rect: CGRect(origin: CGPoint(x: 0.25, y: 0.125), size: size)).isValid, valid)
        }
    }

    func testInlineMarkdownRangesFollowCharacterBoundaries() {
        func isValid(_ text: String, _ ranges: Range<Int>...) -> Bool {
            DocumentInlineMarkdown(text: text, entities: ranges.map { .init(range: $0, type: .Bold) }, wantsPage: false).isValid
        }
        for (text, ranges, expected) in [
            ("", [], true), ("", [0 ..< 1], false), ("да", [0 ..< 2], true), ("да", [0 ..< 3], false), ("да", [1 ..< 1], false), ("да", [-1 ..< 1], false),
            ("a😀b", [0 ..< 1, 1 ..< 3, 3 ..< 4], true), ("a😀b", [1 ..< 2], false), ("a😀b", [2 ..< 3], false), ("e\u{301}", [1 ..< 2], true), ("漢字", [0 ..< 1, 1 ..< 2], true),
            ("one two", [0 ..< 3, 4 ..< 7], true), ("one two", [4 ..< 7, 0 ..< 3], false), ("one two", [0 ..< 3, 2 ..< 4], false),
        ] as [(String, [Range<Int>], Bool)] {
            XCTAssertEqual(DocumentInlineMarkdown(text: text, entities: ranges.map { .init(range: $0, type: .Bold) }, wantsPage: false).isValid, expected, "\(text) \(ranges)")
        }
        for text in ["\u{fffc}one", "o\u{fffc}ne", "one\u{fffc}"] {
            XCTAssertFalse(isValid(text))
            XCTAssertFalse(isValid(text, 0 ..< 2))
            XCTAssertFalse(isValid(text, 0 ..< 4))
        }
        XCTAssertTrue(isValid("\u{fffb}\u{fbfc}\u{2ffc}\u{1fffc}", 0 ..< 5))
        for (unit, count) in [("a", 400_000), ("漢", 400_000), ("😀", 200_000)] {
            let atLimit = String(repeating: unit, count: count)
            XCTAssertTrue(isValid(atLimit, 0 ..< 400_000))
            XCTAssertFalse(isValid(atLimit + "a", 0 ..< 400_000))
        }
    }
}
