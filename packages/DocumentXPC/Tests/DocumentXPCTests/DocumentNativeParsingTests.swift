import XCTest
import Contacts
import libphonenumber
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

    func testInvalidVCardAndMRZFailWithoutFrameworkObjects() {
        XCTAssertNil(DocumentNativeParser.parseContact(Data([255, 0, 255])))
        XCTAssertNil(DocumentNativeParser.parsePassportText("invalid"))
        XCTAssertNil(DocumentNativeParser.parsePassportText(String(repeating: "A", count: 1025)))
    }

    func testPhoneFormattingMatchesUnchangedParser() throws {
        let utility = NBPhoneNumberUtil()
        for source in ["14155552671", "+442079460018", "971501234567", "not a phone", ""] {
            let expected = (try? utility.format(utility.parse("+" + source, defaultRegion: nil), numberFormat: .INTERNATIONAL)) ?? source
            let result = try XCTUnwrap(DocumentNativeParser.formatPhone(source))
            XCTAssertTrue(result.isValid)
            XCTAssertEqual(result.formatted, expected)
        }
    }
}
