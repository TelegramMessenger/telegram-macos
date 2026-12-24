import AppKit
import PlatformDocumentMac
import XCTest

final class MacDocumentPictureTests: XCTestCase {
    private func pdf() throws -> Data {
        let data = NSMutableData()
        let context = try XCTUnwrap(CGDataConsumer(data: data).flatMap { CGContext(consumer: $0, mediaBox: nil, nil) })
        for page in 0 ..< 2 {
            var box = CGRect(x: 0, y: 0, width: 120 + page * 40, height: 80)
            context.beginPage(mediaBox: &box)
            context.textPosition = CGPoint(x: 10, y: 40)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "Page \(page)", attributes: [.font: NSFont.systemFont(ofSize: 16)])), context)
            context.endPage()
        }
        context.closePDF()
        return data as Data
    }

    func testAPDFReportsAndDrawsTheSelectedPage() throws {
        let data = try pdf(), picture = try XCTUnwrap(MacDocumentPicture(data: data))
        XCTAssertEqual(picture.pageCount, 2)
        XCTAssertFalse(picture.isBitmap)
        XCTAssertFalse(MacDocumentPicture.isBitmap(data))
        XCTAssertEqual(picture.size, CGSize(width: 120, height: 80))
        picture.select(page: 1)
        XCTAssertEqual(picture.size, CGSize(width: 160, height: 80))
        let half = try XCTUnwrap(picture.raster(scale: 0.5))
        XCTAssertEqual([half.width, half.height], [80, 40])
        for includeText in [true, false] {
            let contents = try XCTUnwrap(picture.contents(ofPage: 1, includeText: includeText))
            XCTAssertEqual(contents.text.contains("Page 1"), includeText)
            XCTAssertEqual(contents.pageCount, 2)
            XCTAssertEqual(contents.size, CGSize(width: 160, height: 80))
            XCTAssertNil(picture.contents(ofPage: 2, includeText: includeText))
        }
    }

    func testABitmapHasNoPagesAndFitsAnotherSize() throws {
        let source = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        let data = try XCTUnwrap(source?.representation(using: .png, properties: [:])), picture = try XCTUnwrap(MacDocumentPicture(data: data))
        XCTAssertTrue(picture.isBitmap)
        XCTAssertTrue(MacDocumentPicture.isBitmap(data))
        XCTAssertNil(picture.pageCount)
        XCTAssertNil(picture.contents(ofPage: 0, includeText: false))
        XCTAssertEqual(picture.raster()?.width, 8)
        XCTAssertEqual(picture.fitted(to: CGSize(width: 20, height: 30))?.size, CGSize(width: 20, height: 30))
        XCTAssertNil(MacDocumentPicture(data: Data("garbage".utf8)))
    }
}
