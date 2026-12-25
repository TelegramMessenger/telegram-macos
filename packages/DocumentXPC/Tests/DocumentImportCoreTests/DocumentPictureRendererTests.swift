import DocumentImportCore
import DocumentRecords
import XCTest

final class DocumentPictureRendererTests: XCTestCase {
    private final class Picture: DocumentPicture {
        var size: CGSize
        let isBitmap: Bool
        let pageCount: Int?
        var pixels: (Int, Int)?
        var contentsPageCount: Int?
        private(set) var scales: [CGFloat?] = []
        private var selected = 0

        init(_ width: Double, _ height: Double, isBitmap: Bool = false, pages: Int? = nil, pixels: (Int, Int)? = nil) {
            (size, self.isBitmap, pageCount, self.pixels) = (CGSize(width: width, height: height), isBitmap, pages, pixels)
        }

        func select(page: Int) { selected = page }

        func fitted(to size: CGSize) -> Picture? { Picture(Double(size.width), Double(size.height), isBitmap: isBitmap, pages: pageCount) }

        func raster(scale: CGFloat?) -> (image: String, width: Int, height: Int)? {
            scales.append(scale)
            let (width, height) = pixels ?? (Int((size.width * (scale ?? 1)).rounded(.up)), Int((size.height * (scale ?? 1)).rounded(.up)))
            return ("page \(selected)", width, height)
        }

        func contents(ofPage page: Int, includeText: Bool) -> (text: String, pageCount: Int, size: CGSize)? {
            (includeText ? "text \(page)" : "", contentsPageCount ?? pageCount ?? 0, CGSize(width: 70, height: 90))
        }
    }

    private let pdf = Data("%PDF-1.7".utf8)
    private let bytes = Data([1, 2, 3])

    private func renderer(_ picture: Picture?) -> DocumentPictureRenderer<Picture> { DocumentPictureRenderer { _ in picture } }

    private func input(_ width: Double, _ height: Double, scale: CGFloat = 2, allowSVG: Bool = true) -> DocumentFaviconInput {
        DocumentFaviconInput(data: bytes, size: CGSize(width: width, height: height), scale: scale, allowSVG: allowSVG)
    }

    func testAReceivedDocumentNeedsASignaturePagesAndADrawableSize() throws {
        let page = try XCTUnwrap(renderer(Picture(40, 30, pages: 3)).receivedPDF(pdf))
        XCTAssertEqual([page.metadata.pageSize, page.metadata.imageSize, page.metadata.renderedSize], Array(repeating: CGSize(width: 40, height: 30), count: 3))
        XCTAssertEqual(page.metadata.pageCount, 3)
        for data in [Data(), bytes] { XCTAssertNil(renderer(Picture(40, 30, pages: 3)).receivedPDF(data)) }
        for picture in [nil, Picture(40, 30), Picture(40, 30, isBitmap: true), Picture(0.5, 30, pages: 1), Picture(40, 8193, pages: 1), Picture(.nan, 30, pages: 1), Picture(40, 30, pages: 1, pixels: (8193, 1)), Picture(40, 30, pages: 0)] {
            XCTAssertNil(renderer(picture).receivedPDF(pdf))
        }
    }

    func testAPageIsSelectedWithinTheDocumentAndDescribedByItsContents() throws {
        for includeText in [true, false] {
            let page = try XCTUnwrap(renderer(Picture(40, 30, pages: 3)).page(2, of: bytes, includeText: includeText))
            XCTAssertEqual(page.image, "page 2")
            XCTAssertEqual(page.metadata.text, includeText ? "text 2" : "")
            XCTAssertEqual(page.metadata.pageSize, CGSize(width: 70, height: 90))
            XCTAssertEqual(page.metadata.imageSize, CGSize(width: 40, height: 30))
        }
        for (index, pages) in [(-1, 3), (3, 3), (0, 0), (0, 100_001)] { XCTAssertNil(renderer(Picture(40, 30, pages: pages)).page(index, of: bytes, includeText: false)) }
        let mismatched = Picture(40, 30, pages: 3)
        mismatched.contentsPageCount = 2
        XCTAssertNil(renderer(mismatched).page(0, of: bytes, includeText: false))
        XCTAssertNil(renderer(Picture(40, 30)).page(0, of: bytes, includeText: true))
        XCTAssertNil(renderer(Picture(40, 30)).page(1, of: bytes, includeText: false))
        XCTAssertEqual(try XCTUnwrap(renderer(Picture(40, 30)).page(0, of: bytes, includeText: false)).metadata.pageSize, CGSize(width: 40, height: 30))
    }

    func testOnlyLargeVectorsAreScaledDownToThePixelLimit() throws {
        for side in [1024.0, 2048, 4096, 8192] {
            let vector = Picture(side, side / 2)
            let page = try XCTUnwrap(renderer(vector).page(0, of: bytes, includeText: false))
            XCTAssertLessThanOrEqual(page.metadata.renderedSize.width * page.metadata.renderedSize.height, CGFloat(DocumentLimits.maximumVectorPixels))
            XCTAssertEqual(page.metadata.renderedSize.width / page.metadata.renderedSize.height, 2, accuracy: 0.01)
            XCTAssertEqual(vector.scales.count, 1)
            XCTAssertEqual(vector.scales[0] == nil, side < 4096)
        }
        for picture in [Picture(8192, 8192, isBitmap: true, pixels: (64, 64)), Picture(8192, 8192, pages: 1, pixels: (64, 64)), Picture(800, 100)] {
            XCTAssertNotNil(renderer(picture).page(0, of: bytes, includeText: false))
            XCTAssertEqual(picture.scales, [nil])
        }
        XCTAssertNil(renderer(Picture(800, 100, pixels: (8000, 8000))).page(0, of: bytes, includeText: false))
    }

    func testABoundedPreviewFitsItsBoxAndNeverExceedsIt() throws {
        for (size, box, expected) in [((4096.0, 4096.0), (2048.0, 2048.0), (2048.0, 2048.0)), ((8192, 1024), (2048, 2048), (2048, 256)), ((800, 100), (2048, 2048), (1600, 200)), ((300, 600), (160, 160), (80, 160))] {
            let page = try XCTUnwrap(renderer(Picture(size.0, size.1)).bounded(input(box.0, box.1)))
            XCTAssertEqual(page.metadata.renderedSize, CGSize(width: expected.0, height: expected.1))
            XCTAssertEqual(page.metadata.imageSize, CGSize(width: size.0, height: size.1))
        }
        for (width, height) in [(0.5, 160.0), (160, 0), (2049, 160), (.infinity, 160)] { XCTAssertNil(renderer(Picture(300, 600)).bounded(input(width, height, scale: 1))) }
        XCTAssertNil(renderer(Picture(300, 600, pixels: (161, 160))).bounded(input(160, 160)))
        XCTAssertNil(DocumentPictureRenderer<Picture>.scale(of: CGSize(width: 1, height: 8192), bounds: CGSize(width: 0.5, height: 2048), scale: 2, isVector: true))
    }

    func testAnIconFallsBackToTheVectorReaderOnlyWhenAllowed() throws {
        let vector = Picture(20, 10), bitmap = Picture(16, 16, isBitmap: true)
        XCTAssertEqual(renderer(bitmap).icon(input(20, 20), bitmapOnly: true, vector: { _ in XCTFail(); return nil })?.size, bitmap.size)
        XCTAssertEqual(renderer(nil).icon(input(20, 20), vector: { _ in vector })?.size, vector.size)
        XCTAssertEqual(renderer(Picture(5, 5)).icon(input(20, 20), bitmapOnly: true, vector: { _ in vector })?.size, vector.size)
        XCTAssertNil(renderer(nil).icon(input(20, 20, allowSVG: false), vector: { _ in XCTFail(); return vector }))
        XCTAssertNil(renderer(bitmap).icon(input(9000, 20), vector: { _ in vector }))
        XCTAssertEqual(renderer(bitmap).icon(input(20, 20), fitting: CGSize(width: 60, height: 40), vector: { _ in nil })?.size, CGSize(width: 60, height: 40))
        for target in [CGSize(width: 0.5, height: 10), CGSize(width: 10, height: 8193), CGSize(width: Double.nan, height: 10)] { XCTAssertNil(renderer(bitmap).icon(input(20, 20), fitting: target, vector: { _ in nil })) }
        for size in [(0.0, 1.0), (1, 8193), (.infinity, 1)] { XCTAssertNil(renderer(Picture(size.0, size.1)).icon(input(20, 20), vector: { _ in nil })) }
        XCTAssertNotNil(renderer(Picture(0.5, 0.5)).icon(input(20, 20), vector: { _ in nil }))
    }

    func testOnlyAttachmentsNamedAsImagesThatAreNotBitmapsGetAPreview() throws {
        func attachment(_ name: String, _ picture: Picture? = Picture(4, 2), data: Data = Data([1, 2, 3]), isBitmap: Bool = false) -> DocumentTextAttachment? {
            renderer(picture).attachment(data, filename: name, isImageExtension: { $0 == "raw" }, isBitmap: { _ in isBitmap }, pixels: { _ in Data(count: 32) })
        }
        for name in ["scan.PDF.PNG", "a.svg", "a.raw", "a//é.png", "a\\\\é.svg//"] {
            let preview = try XCTUnwrap(attachment(name)?.preview, name)
            XCTAssertTrue(preview.isValid)
            XCTAssertEqual([preview.width, preview.height], [4, 2])
        }
        let kept = [attachment("scan.pdf"), attachment("png"), attachment("a//é"), attachment("//"), attachment("a.png", isBitmap: true), attachment("a.png", nil), attachment("a.png", Picture(0.5, 2)), attachment("a.png", Picture(4, 2, pixels: (9000, 1))), attachment("a.png", Picture(4, 2, pixels: (4096, 4096)))]
        for value in kept {
            XCTAssertEqual(try XCTUnwrap(value).data, bytes)
            XCTAssertNil(value?.preview)
        }
        XCTAssertNil(attachment("a.bin", data: Data(count: DocumentTextAttachment.maximumBytes + 1)))
    }
}
