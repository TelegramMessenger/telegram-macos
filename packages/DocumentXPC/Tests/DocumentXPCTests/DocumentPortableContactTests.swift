import Contacts
import DocumentContactCore
import DocumentImportCore
import XCTest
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
            let portable = try XCTUnwrap(DocumentVCardParser.contact(data) { $0 })
            XCTAssertEqual(portable.givenName, apple.givenName, card)
            XCTAssertEqual(portable.familyName, apple.familyName, card)
            XCTAssertEqual(portable.middleName, apple.middleName, card)
            XCTAssertEqual(portable.namePrefix, apple.namePrefix, card)
            XCTAssertEqual(portable.nameSuffix, apple.nameSuffix, card)
            XCTAssertEqual(portable.organizationName, apple.organizationName, card)
            XCTAssertEqual(portable.jobTitle, apple.jobTitle, card)
            XCTAssertEqual(portable.fields.filter { $0.kind == .phone }.map(\.value), apple.phoneNumbers.map(\.value.stringValue), card)
            XCTAssertEqual(portable.fields.filter { $0.kind == .phone }.map(\.label), apple.phoneNumbers.map(\.label), card)
            XCTAssertEqual(portable.fields.filter { $0.kind == .email }.map(\.value), apple.emailAddresses.map { $0.value as String }, card)
            XCTAssertEqual(portable.fields.filter { $0.kind == .email }.map(\.label), apple.emailAddresses.map(\.label), card)
            XCTAssertEqual(portable.fields.filter { $0.kind == .url }.map(\.value), apple.urlAddresses.map { $0.value as String }, card)
            XCTAssertEqual(portable.fields.filter { $0.kind == .postal }.map(\.value), apple.postalAddresses.map { [$0.value.street, $0.value.city, $0.value.state, $0.value.postalCode, $0.value.country].filter { !$0.isEmpty }.joined(separator: "\n") }, card)
            XCTAssertEqual(portable.birthday?.year, apple.birthday?.year, card)
            XCTAssertEqual(portable.birthday?.month, apple.birthday?.month, card)
            XCTAssertEqual(portable.birthday?.day, apple.birthday?.day, card)
        }
    }

    func testHelperReadsNonLatinCardsThatContactsGarbles() throws {
        let card = Data("BEGIN:VCARD\r\nVERSION:4.0\r\nN:Иванов;Иван;;;\r\nFN:Иван Иванов\r\nORG:株式会社\r\nTITLE:Café 🚀\r\nEND:VCARD\r\n".utf8)
        let contact = try XCTUnwrap(DocumentImporter.contact(card))
        XCTAssertEqual(contact.familyName, "Иванов")
        XCTAssertEqual(contact.givenName, "Иван")
        XCTAssertEqual(contact.organizationName, "株式会社")
        XCTAssertEqual(contact.jobTitle, "Café 🚀")
    }

    func testLabelsMatchContacts() throws {
        let fields = [
            "TEL;TYPE=mobile:1", "TEL;TYPE=CELL:1", "TEL;TYPE=WORK,FAX:1", "TEL;TYPE=foo:1",
            "URL;TYPE=Telegram:https://t.me/x", "URL;TYPE=pref:https://example.org", "URL:https://example.org",
            "item1.TEL;type=HOME:1\r\nitem1.X-ABLabel:_$!<Other>!$_", "item1.EMAIL;type=INTERNET:a@example.org\r\nitem1.X-ABLabel:_$!<Other>!$_",
            "item1.URL;type=HOME:https://example.org\r\nitem1.X-ABLabel:_$!<HomePage>!$_", "item1.ADR;type=HOME:;;1 Main St;London;;SW1;UK\r\nitem1.X-ABLabel:Office",
            "item1.TEL;type=HOME:1\r\nitem1.X-ABLabel:"
        ]
        for field in fields {
            let data = Data("BEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Alice;;;\r\n\(field)\r\nEND:VCARD\r\n".utf8)
            let apple = try XCTUnwrap(try CNContactVCardSerialization.contacts(with: data).first)
            let labels = apple.phoneNumbers.map(\.label) + apple.emailAddresses.map(\.label) + apple.urlAddresses.map(\.label) + apple.postalAddresses.map(\.label)
            XCTAssertEqual(try XCTUnwrap(DocumentImporter.contact(data)).fields.map(\.label), labels, field)
        }
    }
}
