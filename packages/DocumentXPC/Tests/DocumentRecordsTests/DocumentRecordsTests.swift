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

    func testVCardUnfoldsUTF8CharactersWithoutAcceptingInvalidBytes() throws {
        let prefix = Data("BEGIN:VCARD\r\nVERSION:4.0\r\nFN:René\r\nORG:".utf8)
        let suffix = Data("\r\nEMAIL:rene@example.org\r\nEND:VCARD\r\n".utf8)
        let padding = String(repeating: "a", count: 70)
        for (character, whitespace) in [("é", UInt8(32)), ("界", 9), ("😀", 32)] {
            let bytes = Array(character.utf8)
            for i in 1..<bytes.count {
                let folded = Data(bytes[..<i]) + Data([13, 10, whitespace]) + Data(bytes[i...])
                let contact = try XCTUnwrap(DocumentVCardParser.contact(prefix + Data(padding.utf8) + folded + suffix) { $0 })
                XCTAssertEqual(contact.organizationName, padding + character)
                XCTAssertEqual(contact.fields.first?.value, "rene@example.org")
            }
        }
        for bytes: [UInt8] in [[0xc3, 10, 32, 0xa9], [0xc3, 13, 10, 0xa9], [0xc3, 13, 10, 32, 32, 0xa9], [0xc3, 13, 10, 9, 0xff], [0xc0, 13, 10, 32, 0x80]] {
            XCTAssertNil(DocumentVCardParser.contact(prefix + Data(bytes) + suffix) { $0 })
        }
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

    func testValidVCardAcceptsLineEndingsFoldingEscapesAndFormattedName() throws {
        let folded = Data("BEGIN:VCARD\nVERSION:3.0\nN:Example;Alice;;;\nORG:A very long organi\n zation na\n\tme folded\nEMAIL:al\n ice@example.org\nTEL;TYPE=CELL:+14155552671\nEND:VCARD\n".utf8)
        let foldedContact = try XCTUnwrap(DocumentVCardParser.contact(folded) { $0 })
        XCTAssertEqual(foldedContact.organizationName, "A very long organization name folded")
        XCTAssertEqual(foldedContact.fields.first { $0.kind == .email }?.value, "alice@example.org")

        let escaped = Data("BEGIN:VCARD\r\nVERSION:3.0\r\nN:Ex\\;ample;Al\\,ice;J\\\\;;\r\nORG:A\\;B;C\\,D\r\nTITLE:x\\\\y\\nz\r\nTEL:+1\\;ext=2\r\nADR:;;1 Main\\nFlat 2;Lon\\,don;;;U\\;K\r\nEND:VCARD\r\n".utf8)
        let escapedContact = try XCTUnwrap(DocumentVCardParser.contact(escaped) { $0 })
        XCTAssertEqual(escapedContact.givenName, "Al,ice")
        XCTAssertEqual(escapedContact.familyName, "Ex;ample")
        XCTAssertEqual(escapedContact.middleName, "J\\")
        XCTAssertEqual(escapedContact.organizationName, "A;B")
        XCTAssertEqual(escapedContact.jobTitle, "x\\y\nz")
        XCTAssertEqual(escapedContact.fields.first { $0.kind == .phone }?.value, "+1;ext=2")
        XCTAssertEqual(escapedContact.fields.first { $0.kind == .postal }?.value, "1 Main\nFlat 2\nLon,don\nU;K")

        let formatted = Data("BEGIN:VCARD\r\nVERSION:3.0\r\nFN:Alice Example\r\nTEL:1\r\nEND:VCARD\r\n".utf8)
        let formattedContact = try XCTUnwrap(DocumentVCardParser.contact(formatted) { $0 })
        XCTAssertEqual(formattedContact.givenName, "Alice")
        XCTAssertEqual(formattedContact.familyName, "Example")

        let quoted = Data("BEGIN:VCARD\r\nVERSION:2.1\r\nN;CHARSET=UTF-8;ENCODING=QUOTED-PRINTABLE:=D0=9F=D0=B5=D1=82;=D0=90=D0=BD=D0=BD=D0=B0;;;\r\nORG;CHARSET=UTF-8;ENCODING=QUOTED-PRINTABLE:=D0=9A=D0=B0=D1=84=D0=B5=\r\n=20=D0=81=D0=BB=D0=BA=D0=B0\r\nTEL:1\r\nEND:VCARD\r\n".utf8)
        let quotedContact = try XCTUnwrap(DocumentVCardParser.contact(quoted) { $0 })
        XCTAssertEqual(quotedContact.givenName, "Анна")
        XCTAssertEqual(quotedContact.familyName, "Пет")
        XCTAssertEqual(quotedContact.organizationName, "Кафе Ёлка")
    }

    private func cardFields(_ version: String, _ lines: String...) throws -> [String] {
        let text = (["BEGIN:VCARD", "VERSION:\(version)"] + lines + ["TEL:1", "END:VCARD", ""]).joined(separator: "\r\n")
        let contact = try XCTUnwrap(DocumentVCardParser.contact(Data(text.utf8)) { $0 }, text)
        return [contact.familyName, contact.givenName, contact.jobTitle]
    }

    func testReadableTextIsNotDecodedAgain() throws {
        for version in ["2.1", "3.0", "4.0"] {
            for charset in ["", ";CHARSET=UTF-8", ";CHARSET=windows-1251", ";CHARSET=ISO-8859-1", ";CHARSET=macintosh"] {
                XCTAssertEqual(try cardFields(version, "N\(charset):Иванов;Jörg;;;", "TITLE\(charset):山田 🚀"), ["Иванов", "Jörg", "山田 🚀"], version + charset)
            }
        }
    }

    func testQuotedPrintableUsesTheNamedCharset() throws {
        let names = [
            ("KOI8-R", "=E9=D7=C1=CE", "Иван"), ("koi8-u", "=E9=D7=C1=CE", "Иван"), ("ISO-8859-5", "=B8=D2=D0=DD", "Иван"),
            ("windows-1251", "=C8=E2=E0=ED", "Иван"), ("windows-1252", "O=92Brien", "O’Brien"), ("windows-1250", "Wa=B3=EAsa", "Wałęsa"),
            ("ISO-8859-2", "Wa=B3=EAsa", "Wałęsa"), ("ISO-8859-1", "M=FCller", "Müller"), ("ISO-8859-15", "=A4", "€"),
            ("ISO-8859-7", "=C1=E8", "Αθ"), ("windows-1253", "=C1=E8", "Αθ"), ("ISO-8859-9", "=DDz", "İz"), ("windows-1254", "=DDz", "İz"),
            ("SHIFT_JIS", "=8ER=93c", "山田"), ("EUC-JP", "=BB=B3=C5=C4", "山田"), ("EUC-JP", "A=A4=A2=A5=A2=BB=FE=F4=A4=8E=B1", "Aあア時瑤ｱ"), ("GB2312", "=CD=F5", "王"), ("GBK", "=CD=F5", "王"), ("GB18030", "=CD=F5", "王"),
            ("BIG5", "=A4=FD", "王"), ("EUC-KR", "=B1=E8", "김"), ("macintosh", "M=9Fller", "Müller"), ("UTF-8", "=E7=8E=8B", "王")
        ]
        for (charset, source, name) in names {
            XCTAssertEqual(try cardFields("2.1", "N;CHARSET=\(charset);ENCODING=QUOTED-PRINTABLE:\(source);\(source);;;"), [name, name, ""], charset)
        }
    }

    func testQuotedPrintableWithoutACharsetPrefersUTF8() throws {
        XCTAssertEqual(try cardFields("2.1", "N;ENCODING=QUOTED-PRINTABLE:=D0=98=D0=B2;M=C3=BCller;;;"), ["Ив", "Müller", ""])
        XCTAssertEqual(try cardFields("2.1", "N;ENCODING=QUOTED-PRINTABLE:M=9Fller;J=9Arg;;;"), ["Müller", "Jörg", ""])
    }

    func testQuotedPrintableLineBreaksKeepSpacesAndSplitEscapes() throws {
        let title = "TITLE;CHARSET=UTF-8;ENCODING=QUOTED-PRINTABLE:"
        for (source, expected) in [
            ("Head of the=\r\n sales team", "Head of the sales team"), ("Head of the =\r\nsales team", "Head of the sales team"),
            ("=D0=98=\r\n =D0=B2", "И в"), ("=D0=98\r\n =D0=B2", "Ив"), ("=D0=\r\n 98=D0=B2", "Ив")
        ] {
            XCTAssertEqual(try cardFields("2.1", title + source)[2], expected, source)
        }
        XCTAssertEqual(try cardFields("2.1", "TITLE;ENCODING=\r\n QUOTED-PRINTABLE:Head=\r\n of sales")[2], "Head of sales")
        XCTAssertEqual(try cardFields("3.0", "TITLE:a=\r\n b")[2], "a=b")
    }

    func testParameterDotKeepsThePropertyAndEmptyNameDoesNotEraseFormattedName() throws {
        let dotted = Data("BEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Alice;;;\r\nX-SOCIALPROFILE;type=twitter;x-user=john.doe:https://example.org/john\r\nADR;TYPE=HOME;LABEL=\"1 Main St.\":;;1 Main St.;London;;SW1;UK\r\nTEL:1\r\nEND:VCARD\r\n".utf8)
        let dottedContact = try XCTUnwrap(DocumentVCardParser.contact(dotted) { $0 })
        XCTAssertEqual(dottedContact.fields.first { $0.kind == .social }?.value, "https://example.org/john")
        XCTAssertEqual(dottedContact.fields.first { $0.kind == .postal }?.value, "1 Main St.\nLondon\nSW1\nUK")

        let formattedThenEmpty = Data("BEGIN:VCARD\r\nVERSION:3.0\r\nFN:Alice Example\r\nN:;;;;\r\nTEL:1\r\nEND:VCARD\r\n".utf8)
        let formattedThenEmptyContact = try XCTUnwrap(DocumentVCardParser.contact(formattedThenEmpty) { $0 })
        XCTAssertEqual(formattedThenEmptyContact.givenName, "Alice")
        XCTAssertEqual(formattedThenEmptyContact.familyName, "Example")

        let emptyThenFormatted = Data("BEGIN:VCARD\r\nVERSION:3.0\r\nN:;;;;\r\nFN:Alice Example\r\nTEL:1\r\nEND:VCARD\r\n".utf8)
        let emptyThenFormattedContact = try XCTUnwrap(DocumentVCardParser.contact(emptyThenFormatted) { $0 })
        XCTAssertEqual(emptyThenFormattedContact.givenName, "Alice")
        XCTAssertEqual(emptyThenFormattedContact.familyName, "Example")
    }

    func testMarksInsideOtherCharactersDoNotSplitFields() throws {
        func contact(_ lines: String...) throws -> DocumentContact {
            let text = (["BEGIN:VCARD", "VERSION:3.0"] + lines + ["TEL:1", "END:VCARD", ""]).joined(separator: "\r\n")
            return try XCTUnwrap(DocumentVCardParser.contact(Data(text.utf8)) { $0 }, text.debugDescription)
        }
        let joined = try contact("N:Пет;\u{301}ров;А\u{600};нна\u{37e}J;;", "ORG:a\\\u{301};b", "TITLE:c\\n\u{301}\\\\n\\")
        XCTAssertEqual([joined.familyName, joined.givenName, joined.middleName], ["Пет;\u{301}ров", "А\u{600};нна", "J"])
        XCTAssertEqual(joined.organizationName, "a\\\u{301}")
        XCTAssertEqual(joined.jobTitle, "cn\u{301}\\n")

        let quoted = try contact("TITLE;X=\"a:b;c\":Lead: design", "item1.EMAIL;TYPE=\"home,work\":a@b.c", "item1.X-ABLabel:Дача", "TEL\u{37e}TYPE=CELL:2")
        XCTAssertEqual(quoted.jobTitle, "Lead: design")
        XCTAssertEqual(quoted.fields.map(\.label), ["_$!<Mobile>!$_", "", "Дача"])
    }

    func testPhotoDoesNotChangeTheContact() throws {
        let fields = "N:Петрова;Анна;;;\r\nTEL;TYPE=CELL:+14155552671\r\n"
        let photo = "PHOTO;ENCODING=b;TYPE=JPEG:" + Array(repeating: String(repeating: "Qk+/", count: 18), count: 1500).joined(separator: "\r\n ") + "==\r\n"
        for lines in [fields + photo, photo + fields] {
            let contact = try XCTUnwrap(DocumentVCardParser.contact(Data(("BEGIN:VCARD\r\nVERSION:3.0\r\n" + lines + "END:VCARD\r\n").utf8)) { $0 })
            XCTAssertEqual(contact.familyName + contact.givenName, "ПетроваАнна")
            XCTAssertEqual(contact.fields.map(\.value), ["+14155552671"])
        }
        XCTAssertNotNil(DocumentVCardParser.sources(Data(("BEGIN:VCARD\r\n" + photo + "END:VCARD\r\n").utf8))?.first)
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
