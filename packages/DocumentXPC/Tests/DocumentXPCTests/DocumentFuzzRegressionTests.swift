import DocumentImportCore
import XCTest
@testable import DocumentServer
@testable import DocumentXPC

final class DocumentFuzzRegressionTests: XCTestCase {
    func testOneByteVCardPayloadDoesNotRaiseObjectiveCException() {
        XCTAssertNil(DocumentImporter.contact(Data([0x80])))
    }

    func testMalformedRTFDPayloadsDoNotRaiseObjectiveCExceptions() {
        let payloads: [[UInt8]] = [[0x01, 0x00, 0x00, 0x00, 0xb9, 0x24, 0x5c, 0xd1, 0xbb, 0x66], [0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x6e, 0x17, 0x69]]
        for payload in payloads {
            for format in [DocumentTextFormat.rtf, .rtfd] {
                XCTAssertNil(DocumentParser.importText(data: Data(payload), format: format))
            }
        }
    }

    func testWallpaperSVGWithByteOrderMarkAndInvalidUTF8IsRejectedBeforeXMLParsing() throws {
        let encoded = "/v88c3ZnIHhtbG5zPSJodHRwOj8vd3d3LnczLm9yZy8yMDAwL3N2ZyIgd2ntlcZJb55bSdiRyGa/PjVpZHRoPSIxNiIgaGVpZ2h0PSIxNiKrPjxyZWN0IHdpZHRoPSIxNiIgaGVpZ2h0PSIxNiIgZmlsbD0icmVkIi8+PHBhdGggZD0iTTAgMEwxNiAxNiIgc3Ryb2tlPSJibHVlIlhUAgsAAABoZWxsbyBmaWxsPSJyZQ=="
        let data = try XCTUnwrap(Data(base64Encoded: encoded))
        for render in [true, false] {
            let input = DocumentWallpaperInput(data: data, size: CGSize(width: 16, height: 16), pattern: nil, render: render)
            XCTAssertNil(DocumentParser.wallpaperSVG(input))
        }
    }

    func testWallpaperSVGRejectsDoctypeAndAlternateEncodings() {
        let documents = [
            "<?xml version=\"1.0\"?><!DOCTYPE svg [<!ENTITY a \"b\">]><svg xmlns=\"http://www.w3.org/2000/svg\" width=\"16\" height=\"16\"/>",
            "<?xml version=\"1.0\" encoding=\"UTF-16\"?><svg xmlns=\"http://www.w3.org/2000/svg\" width=\"16\" height=\"16\"/>",
        ]
        for document in documents {
            for render in [true, false] {
                let input = DocumentWallpaperInput(data: Data(document.utf8), size: CGSize(width: 16, height: 16), pattern: nil, render: render)
                XCTAssertNil(DocumentParser.wallpaperSVG(input))
            }
        }
    }
}
