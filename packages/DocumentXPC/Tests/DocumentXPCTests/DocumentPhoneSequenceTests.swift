import XCTest
import libphonenumber
@testable import DocumentServer
@testable import DocumentXPC

final class DocumentPhoneSequenceTests: XCTestCase {
    func testDistinctLabPhoneSequenceMatchesUnchangedParser() throws {
        let utility = NBPhoneNumberUtil()
        let contact = Data("BEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Alice;;;\r\nFN:Alice Example\r\nTEL;TYPE=CELL:12025550123\r\nEND:VCARD\r\n".utf8)
        for _ in 0..<34 {
            _ = try utility.format(utility.parse("+12025550123", defaultRegion: nil), numberFormat: .INTERNATIONAL)
            XCTAssertNotNil(autoreleasepool { DocumentNativeParser.parseContact(contact) })
        }
        for index in 0..<34 {
            let source = String(12025550100 + index)
            let expected = try autoreleasepool {
                try utility.format(utility.parse("+" + source, defaultRegion: nil), numberFormat: .INTERNATIONAL)
            }
            let wire = autoreleasepool {
                DocumentNativeParser.parse(data: Data(source.utf8), kind: DocumentNativeKind.phone.rawValue, surface: nil)
            }
            let actual = try XCTUnwrap(DocumentWire.decode(DocumentPhone.self, data: wire))
            XCTAssertEqual(actual.formatted, expected, source)
        }
    }
}
