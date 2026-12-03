import XCTest
import Contacts
import libphonenumber
import ImageIO
import OCR
@testable import DocumentServer
@testable import DocumentXPC

final class DocumentNativeParsingTests: XCTestCase {
    func testContactRejectsOutOfRangeDateAndOversizedFields() {
        let large = DocumentContact.Field(kind: .phone, label: String(repeating: "x", count: 1025), value: "phone", identifier: "phone")
        XCTAssertFalse(DocumentContact(fields: [large], organizationName: "", jobTitle: "", birthday: nil).isValid)
        XCTAssertFalse(DocumentContact(fields: [], organizationName: "", jobTitle: "", birthday: DateComponents(era: Int.max - 1, year: 1985, month: 4, day: 12)).isValid)
        XCTAssertFalse(DocumentContact(fields: [], organizationName: "", jobTitle: "", birthday: DateComponents(year: 1985, month: 4, day: 12, hour: Int.max - 1)).isValid)
        XCTAssertTrue(DocumentContact(fields: [], organizationName: "", jobTitle: "", birthday: DateComponents(month: 4, day: 12)).isValid)
    }

    func testPhoneCacheExpiresAndEvictsWithoutCachingFailures() {
        let cache = DocumentPhoneFormattingCache(capacity: 2, lifetime: 10)
        cache.store("formatted-one", for: "one", now: 0)
        cache.store(nil, for: "failure", now: 1)
        XCTAssertNil(cache.value(for: "failure", now: 1))
        cache.store("formatted-two", for: "two", now: 2)
        XCTAssertEqual(cache.value(for: "one", now: 3), "formatted-one")
        cache.store("formatted-three", for: "three", now: 4)
        XCTAssertNil(cache.value(for: "two", now: 4))
        XCTAssertEqual(cache.value(for: "one", now: 5), "formatted-one")
        XCTAssertNil(cache.value(for: "one", now: 16))
    }

    func testContactPreservesDisplayedFieldsAndPhoneFormatting() throws {
        let data = Data("BEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Alice;;;\r\nFN:Alice Example\r\nTEL;TYPE=CELL:+14155552671\r\nEMAIL;TYPE=HOME:alice@example.org\r\nADR;TYPE=HOME:;;1 Main St;London;;SW1;UK\r\nORG:Example\r\nTITLE:Engineer\r\nBDAY:1985-04-12\r\nEND:VCARD\r\n".utf8)
        let original = try XCTUnwrap(try CNContactVCardSerialization.contacts(with: data).first)
        let value = try XCTUnwrap(DocumentNativeParser.parseContact(data))
        XCTAssertTrue(value.isValid)
        XCTAssertEqual(value.organizationName, original.organizationName)
        XCTAssertEqual(value.jobTitle, original.jobTitle)
        XCTAssertEqual(value.birthday?.month, original.birthday?.month)
        XCTAssertEqual(value.fields.map(\.kind), [.phone, .email, .postal])
        let utility = NBPhoneNumberUtil()
        let number = try utility.parse("+" + original.phoneNumbers[0].value.stringValue, defaultRegion: nil)
        XCTAssertEqual(value.fields[0].value, try utility.format(number, numberFormat: .INTERNATIONAL))
        XCTAssertEqual(value.fields[1].value, "alice@example.org")
        XCTAssertEqual(value.fields[2].value, "1 Main St\nLondon\nUK")
    }

    func testPassportKeepsExistingMRZInterpretation() throws {
        let value = try XCTUnwrap(DocumentNativeParser.parsePassportText("P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<\nL898902C36UTO7408122F1204159ZE184226B<<<<<10"))
        XCTAssertTrue(value.isValid)
        XCTAssertEqual(value.documentType, "P")
        XCTAssertEqual(value.firstName, "ANNA MARIA")
        XCTAssertEqual(value.lastName, "ERIKSSON")
        XCTAssertEqual(value.documentNumber, "L898902C3")
        XCTAssertEqual(value.gender, "F")
    }

    private func passportFixture() throws -> (CGImage, Data) {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(root.appendingPathComponent("tools/tests/docs-lab/Fixtures/passport-specimen.png") as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary))
        let model = try Data(contentsOf: root.appendingPathComponent("Resources/data/ocr_nn.bin"))
        XCTAssertEqual(image.width, 1400)
        XCTAssertEqual(image.height, 900)
        return (image, model)
    }

    private func checkPassport(_ passport: DocumentPassport?, file: StaticString = #filePath, line: UInt = #line) throws {
        let passport = try XCTUnwrap(passport, file: file, line: line)
        XCTAssertTrue(passport.isValid, file: file, line: line)
        XCTAssertEqual(passport.documentType, "P", file: file, line: line)
        XCTAssertEqual(passport.issuingCountry, "UTO", file: file, line: line)
        XCTAssertEqual(passport.nationality, "UTO", file: file, line: line)
        XCTAssertEqual(passport.firstName, "ANNA MARIA", file: file, line: line)
        XCTAssertEqual(passport.lastName, "ERIKSSON", file: file, line: line)
        XCTAssertEqual(passport.documentNumber, "999999999", file: file, line: line)
        XCTAssertEqual(passport.gender, "F", file: file, line: line)
        let calendar = Calendar(identifier: .gregorian)
        XCTAssertEqual(calendar.dateComponents([.year, .month, .day], from: passport.birthDate), DateComponents(year: 1990, month: 2, day: 2), file: file, line: line)
        XCTAssertEqual(calendar.dateComponents([.year, .month, .day], from: passport.expiryDate), DateComponents(year: 2029, month: 2, day: 2), file: file, line: line)
    }

    func testPassportImageProducesExpectedFieldsWithRealNativeOCR() throws {
        let fixture = try passportFixture()
        let text = try XCTUnwrap(recognizeMRZ(fixture.0, nil, fixture.1))
        try checkPassport(DocumentNativeParser.parsePassportText(text))
    }

    func testPassportImageAndModelSurviveSurfaceAndNativeReply() throws {
        let fixture = try passportFixture()
        guard let surface = DocumentLimits.makeSurface(width: fixture.0.width, height: fixture.0.height) else { throw XCTSkip("IOSurface allocation unavailable in execution sandbox") }
        let context = try XCTUnwrap(DocumentLimits.context(surface))
        context.draw(fixture.0, in: CGRect(x: 0, y: 0, width: fixture.0.width, height: fixture.0.height))
        let reply = try XCTUnwrap(DocumentNativeParser.parse(data: fixture.1, kind: DocumentNativeKind.passport.rawValue, surface: surface))
        let result = try XCTUnwrap(DocumentWire.decode(DocumentPassportResult.self, data: reply))
        try checkPassport(result.passport)
    }

    func testInvalidVCardAndMRZFailWithoutFrameworkObjects() {
        XCTAssertNil(DocumentNativeParser.parseContact(Data([255, 0, 255])))
        XCTAssertNil(DocumentNativeParser.parsePassportText("invalid"))
        XCTAssertNil(DocumentNativeParser.parsePassportText(String(repeating: "A", count: 1025)))
    }

    func testPhoneFormattingMatchesUnchangedParser() throws {
        let utility = NBPhoneNumberUtil()
        for source in ["14155552671", "+442079460018", "971501234567", "not a phone", ""] {
            let expected: String
            do {
                expected = try utility.format(utility.parse("+" + source, defaultRegion: nil), numberFormat: .INTERNATIONAL)
            } catch {
                expected = source
            }
            let result = try XCTUnwrap(DocumentNativeParser.formatPhone(source))
            XCTAssertTrue(result.isValid)
            XCTAssertEqual(result.formatted, expected)
        }
    }
}
