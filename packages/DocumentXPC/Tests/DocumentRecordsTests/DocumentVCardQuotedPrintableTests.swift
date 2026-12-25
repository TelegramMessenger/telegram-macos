import DocumentContactCore
import DocumentRecords
import XCTest

final class DocumentVCardQuotedPrintableTests: XCTestCase {
    private func title(version: String = "2.1", _ encoded: String) throws -> String {
        let data = Data("BEGIN:VCARD\r\nVERSION:\(version)\r\nN:Example;Alice;;;\r\nTITLE;CHARSET=UTF-8;ENCODING=QUOTED-PRINTABLE:\(encoded)\r\nTEL:1\r\nEND:VCARD\r\n".utf8)
        let contact = try XCTUnwrap(DocumentVCardParser.contact(data) { $0 })
        return contact.jobTitle
    }

    func testFoldedLineBreaksPreserveLowercaseHexEscapes() throws {
        XCTAssertEqual(try title("=d0=\r\n b2"), "в")
        XCTAssertEqual(try title("=c3=\r\n a9"), "é")
        XCTAssertEqual(try title("=e2=\r\n 82=\r\n ac"), "€")
        XCTAssertEqual(try title("=D0=\r\n B2"), "в")
        XCTAssertEqual(try title("=C3=\r\n A9"), "é")
        XCTAssertEqual(try title("Head of the=\r\n sales team"), "Head of the sales team")
        XCTAssertEqual(try title("=d0=98=\r\n =d0=b2"), "И в")
    }
}
