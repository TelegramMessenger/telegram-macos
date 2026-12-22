import Contacts
import DocumentContactCore
import XCTest
@testable import DocumentServer
@testable import DocumentXPC

final class DocumentPortableContactTests: XCTestCase {
    func testPortableParserMatchesContactsOnTheCardsTheAppAlreadyTests() throws {
        let cards = [
            "BEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Alice;;;\r\nFN:Alice Example\r\nTEL;TYPE=CELL:+14155552671\r\nEMAIL;TYPE=HOME:alice@example.org\r\nADR;TYPE=HOME:;;1 Main St;London;;SW1;UK\r\nORG:Example\r\nTITLE:Engineer\r\nBDAY:1985-04-12\r\nEND:VCARD\r\n",
            "BEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Alice;Jane;Dr.;Jr.\r\nFN:Dr. Alice Jane Example Jr.\r\nTEL;TYPE=CELL:+14155552671\r\nEMAIL;TYPE=HOME:alice@example.org\r\nURL;TYPE=HOME:https://example.org\r\nORG:Example\r\nEND:VCARD\r\n",
            "BEGIN:VCARD\nVERSION:3.0\nN:Doe;John;;;\nFN:John Doe\nTEL;TYPE=CELL:+1 202 555 0143\nEMAIL:john@example.org\nEND:VCARD\n"
        ]
        for card in cards {
            let data = Data(card.utf8)
            let apple = try XCTUnwrap(try CNContactVCardSerialization.contacts(with: data).first)
            let portable = try XCTUnwrap(DocumentVCardParser.sources(data)?.first)
            XCTAssertEqual(portable.givenName, apple.givenName, card)
            XCTAssertEqual(portable.familyName, apple.familyName, card)
            XCTAssertEqual(portable.middleName, apple.middleName, card)
            XCTAssertEqual(portable.namePrefix, apple.namePrefix, card)
            XCTAssertEqual(portable.nameSuffix, apple.nameSuffix, card)
            XCTAssertEqual(portable.organizationName, apple.organizationName, card)
            XCTAssertEqual(portable.jobTitle, apple.jobTitle, card)
            XCTAssertEqual(portable.phones.map(\.value), apple.phoneNumbers.map(\.value.stringValue), card)
            XCTAssertEqual(portable.phones.map(\.label), apple.phoneNumbers.map(\.label), card)
            XCTAssertEqual(portable.emails.map(\.value), apple.emailAddresses.map { $0.value as String }, card)
            XCTAssertEqual(portable.emails.map(\.label), apple.emailAddresses.map(\.label), card)
            XCTAssertEqual(portable.urls.map(\.value), apple.urlAddresses.map { $0.value as String }, card)
            XCTAssertEqual(portable.postalAddresses.map(\.value), apple.postalAddresses.map { DocumentContactSource.postalText(street: $0.value.street, city: $0.value.city, country: $0.value.country) }, card)
            XCTAssertEqual(portable.birthday?.year, apple.birthday?.year, card)
            XCTAssertEqual(portable.birthday?.month, apple.birthday?.month, card)
            XCTAssertEqual(portable.birthday?.day, apple.birthday?.day, card)
        }
    }

    func testMacParserStillUsesContactsForAppleEdges() throws {
        let folded = Data("BEGIN:VCARD\r\nVERSION:4.0\r\nN:Çødé;Ünï;;;\r\nFN:Ünï Çødé 王\r\nORG:株式会社\r\nEND:VCARD\r\n".utf8)
        let apple = try XCTUnwrap(DocumentNativeParser.parseContact(folded))
        let portable = DocumentVCardParser.contact(folded) { $0 }
        XCTAssertEqual(apple.organizationName, try CNContactVCardSerialization.contacts(with: folded).first?.organizationName)
        XCTAssertNotEqual(portable?.organizationName, apple.organizationName)
    }
}
