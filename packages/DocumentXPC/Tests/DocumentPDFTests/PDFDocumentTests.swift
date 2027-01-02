import DocumentPDF
import Foundation
import Svg
import XCTest

final class PDFDocumentTests: XCTestCase {
    private func sample(_ stream: [UInt8], filter: String = "") -> Data {
        var data = Data("%PDF-1.7\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1/MediaBox[0 0 10 10]>>endobj\n3 0 obj<</Type/Page/Parent 2 0 R/Contents 4 0 R/Resources<</Font<</F<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding/WinAnsiEncoding>>>>>> >>endobj\n4 0 obj<<\(filter)/Length \(stream.count)>>stream\n".utf8)
        data.append(contentsOf: stream)
        data.append(contentsOf: "\nendstream\nendobj\ntrailer<</Root 1 0 R>>\n%%EOF\n".utf8)
        return data
    }

    func testBridgeOpensRendersReadsTextAndChecksBounds() throws {
        var askedFonts = false
        let fonts = PDFFonts { _ in
            askedFonts = true
            return []
        }
        XCTAssertNil(PDFDocument(Data(), fonts: fonts))
        XCTAssertNil(PDFDocument(Data("GIF89a".utf8), fonts: fonts))
        let data = sample(Array("1 0 0 rg 0 0 10 10 re f BT /F 6 Tf (Hi) Tj ET".utf8))
        let document = try XCTUnwrap(PDFDocument(data, fonts: fonts))
        XCTAssertEqual(document.pageCount, 1)
        XCTAssertEqual(document.size(ofPage: 0), CGSize(width: 10, height: 10))
        XCTAssertNil(document.size(ofPage: -1))
        XCTAssertNil(document.size(ofPage: 1))
        let pixels = try XCTUnwrap(document.bgraPixels(ofPage: 0, width: 10, height: 10))
        XCTAssertEqual(pixels.count, 400)
        XCTAssertEqual(Array(pixels.prefix(4)), [0, 0, 255, 255])
        XCTAssertTrue(askedFonts)
        XCTAssertNil(document.bgraPixels(ofPage: -1, width: 10, height: 10))
        XCTAssertNil(document.bgraPixels(ofPage: 1, width: 10, height: 10))
        XCTAssertNil(document.bgraPixels(ofPage: 0, width: 0, height: 10))
        XCTAssertNil(document.bgraPixels(ofPage: 0, width: 1 << 20, height: 1 << 20))
        XCTAssertEqual(document.text(ofPage: 0), "Hi")
        XCTAssertNil(document.text(ofPage: -1))
        XCTAssertNil(document.text(ofPage: 1))
    }

    func testBridgeUnpacksFlateAndHonorsCancellation() throws {
        let fonts = PDFFonts { _ in [] }
        let compressed: [UInt8] = [120, 156, 51, 84, 48, 0, 194, 162, 116, 48, 101, 8, 70, 69, 169, 10, 105, 0, 54, 142, 4, 234]
        let flate = sample(compressed, filter: "/Filter/FlateDecode")
        var cancelled = false
        let document = try XCTUnwrap(PDFDocument(flate, isCancelled: { cancelled }, fonts: fonts))
        let pixels = try XCTUnwrap(document.bgraPixels(ofPage: 0, width: 10, height: 10))
        XCTAssertEqual(Array(pixels.prefix(4)), [0, 0, 255, 255])
        cancelled = true
        XCTAssertNil(document.bgraPixels(ofPage: 0, width: 10, height: 10))
        XCTAssertNil(PDFDocument(flate, isCancelled: { true }, fonts: fonts))
    }
}
