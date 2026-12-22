import DocumentMessages
import DocumentRecords
import XCTest

final class DocumentPreviewRequestTests: XCTestCase {
    private let magic = Data([68, 79, 67, 82, 69, 81, 0, 1])

    private func words(_ values: Int...) -> Data {
        var writer = DocumentWireWriter(data: Data())
        values.forEach { writer.integer($0) }
        return writer.data
    }

    private func pixels(width: Int = 2, height: Int = 3, row: Int = 12, count: Int = 36, colorSpace: Data = Data([1, 2])) -> DocumentPixels? {
        DocumentPixels(data: Data(repeating: 5, count: count), width: width, height: height, bytesPerRow: row, bgra: true, colorSpace: colorSpace)
    }

    private func roundTrip(_ request: DocumentPreviewRequest) throws -> DocumentPreviewRequest {
        let data = try XCTUnwrap(request.encode())
        for count in 0 ..< data.count {
            XCTAssertNil(DocumentPreviewRequest.decode(data.prefix(count)))
        }
        XCTAssertNil(DocumentPreviewRequest.decode(data + Data([0])))
        for version in [0, 2, 255] as [UInt8] {
            var changed = data
            changed[7] = version
            XCTAssertNil(DocumentPreviewRequest.decode(changed))
        }
        return try XCTUnwrap(DocumentPreviewRequest.decode((Data([9]) + data).dropFirst()))
    }

    func testPageRequestsKeepTheirBytesAndBounds() throws {
        let data = Data("%PDF".utf8), page = try XCTUnwrap(DocumentPageRequest(data: data, page: 258, includeText: true))
        XCTAssertEqual(DocumentPreviewRequest.page(page).encode(), magic + words(1, 258, 1, 4) + data)
        guard case let .page(decoded) = try roundTrip(.page(page)) else { return XCTFail("Expected a page request") }
        XCTAssertEqual(decoded.data, data)
        XCTAssertEqual(decoded.page, 258)
        XCTAssertTrue(decoded.includeText)
        for fields in [words(1, 1 << 31, 0, 4), words(1, -1, 0, 4), words(1, 0, 2, 4), words(0, 0, 0, 4), words(5, 0, 0, 4)] {
            XCTAssertNil(DocumentPreviewRequest.decode(magic + fields + data))
        }
        XCTAssertNil(DocumentPreviewRequest.decode(magic + words(1, 0, 0, 0)))
        XCTAssertNil(DocumentPageRequest(data: data, page: -1, includeText: false))
        XCTAssertNil(DocumentPageRequest(data: data, page: Int(Int32.max) + 1, includeText: false))
        XCTAssertNil(DocumentPageRequest(data: Data(), page: 0, includeText: false))
        XCTAssertNil(DocumentPageRequest(data: Data(count: DocumentLimits.maximumInputBytes + 1), page: 0, includeText: false))
    }

    func testVectorRequestsCheckTheSizeForTheirKind() throws {
        func request(_ kind: DocumentVectorRequest.Kind, _ width: CGFloat, count: Int = 3) -> DocumentVectorRequest? {
            DocumentVectorRequest(kind: kind, input: DocumentFaviconInput(data: Data(count: count), size: CGSize(width: width, height: 9), scale: 2, allowSVG: true))
        }
        for kind in [.favicon, .sizedImage, .preparedSVG, .boundedImage] as [DocumentVectorRequest.Kind] {
            guard case let .vector(decoded) = try roundTrip(.vector(XCTUnwrap(request(kind, 20)))) else { return XCTFail("Expected a vector request") }
            XCTAssertEqual(decoded.kind, kind)
            XCTAssertEqual(decoded.input.size, CGSize(width: 20, height: 9))
            XCTAssertEqual(request(kind, 0.5) == nil, kind == .sizedImage || kind == .boundedImage)
            XCTAssertEqual(request(kind, 2049) == nil, kind == .boundedImage)
            XCTAssertEqual(request(kind, 20, count: DocumentVectorRequest.maximumPreparedBytes + 1) == nil, kind == .preparedSVG)
            XCTAssertNil(request(kind, .nan))
            XCTAssertNil(request(kind, 8193))
        }
        let input = try XCTUnwrap(DocumentImageWire.encode(XCTUnwrap(request(.favicon, 20)).input))
        for kind in [0, 5, 7, 10, -1] {
            XCTAssertNil(DocumentPreviewRequest.decode(magic + words(2, kind, input.count) + input))
        }
    }

    func testPixelRequestsRejectShortRowsAndCounts() throws {
        guard case let .recognition(decoded, mode, reportProgress) = try roundTrip(.recognition(XCTUnwrap(pixels()), .qr, reportProgress: true)) else { return XCTFail("Expected a recognition request") }
        XCTAssertEqual([decoded.width, decoded.height, decoded.bytesPerRow, decoded.data.count], [2, 3, 12, 36])
        XCTAssertEqual(decoded.colorSpace, Data([1, 2]))
        XCTAssertTrue(decoded.bgra && reportProgress)
        XCTAssertEqual(mode, .qr)
        for invalid in [pixels(count: 35), pixels(count: 37), pixels(row: 7, count: 21), pixels(width: 0), pixels(height: 0, count: 0), pixels(width: 8193, height: 1, row: 36), pixels(row: .max), pixels(colorSpace: Data(count: DocumentPixels.maximumColorSpaceBytes + 1))] {
            XCTAssertNil(invalid)
        }
        let body = Data(repeating: 5, count: 36)
        XCTAssertNotNil(DocumentPreviewRequest.decode(magic + words(3, 1, 0, 2, 3, 12, 0, 0, 36) + body))
        for fields in [words(3, 0, 0, 2, 3, 12, 0, 0, 36), words(3, 4, 0, 2, 3, 12, 0, 0, 36), words(3, 1, 2, 2, 3, 12, 0, 0, 36), words(3, 1, 0, 2, 3, 12, 2, 0, 36), words(3, 1, 0, 2, 4, 12, 0, 0, 36), words(3, 1, 0, -1, -1, -1, 0, 0, 36), words(3, 1, 0, 2, 3, 12, 0, -1, 36)] {
            XCTAssertNil(DocumentPreviewRequest.decode(magic + fields + body))
        }
    }

    func testSubjectRequestsNeedAColorSpaceAndAFinitePoint() throws {
        let value = try XCTUnwrap(pixels())
        for point in [nil, CGPoint.zero, CGPoint(x: 0.25, y: 1)] {
            guard case let .subject(decoded, selected) = try roundTrip(.subject(value, point)) else { return XCTFail("Expected a subject request") }
            XCTAssertEqual(decoded.data, value.data)
            XCTAssertEqual(selected, point)
        }
        for point in [CGPoint(x: CGFloat.nan, y: 0), CGPoint(x: 0, y: CGFloat.infinity), CGPoint(x: -0.1, y: 0), CGPoint(x: 0, y: 1.1)] {
            XCTAssertNil(DocumentPreviewRequest.subject(value, point).encode())
        }
        XCTAssertNil(DocumentPreviewRequest.subject(try XCTUnwrap(pixels(colorSpace: Data())), nil).encode())
        let wide = DocumentLimits.maximumSubjectSide + 1
        XCTAssertNil(DocumentPreviewRequest.subject(try XCTUnwrap(pixels(width: wide, height: 1, row: wide * 4, count: wide * 4)), nil).encode())
        var hidden = try XCTUnwrap(DocumentPreviewRequest.subject(value, CGPoint(x: 1, y: 1)).encode())
        hidden[12] = 0
        XCTAssertNil(DocumentPreviewRequest.decode(hidden))
    }

    func testFailureRepliesAreBounded() {
        XCTAssertEqual(DocumentNaturalFrame.failure("size"), Data([68, 79, 67, 70, 65, 73, 76, 0, 115, 105, 122, 101]))
        XCTAssertEqual(DocumentNaturalFrame.diagnostic(DocumentNaturalFrame.failure("size")), "size")
        XCTAssertEqual(DocumentNaturalFrame.diagnostic(DocumentNaturalFrame.failure(String(repeating: "a", count: 200)))?.count, 128)
        for data in [Data(), DocumentNaturalFrame.failure(""), DocumentNaturalFrame.failure("size") + Data(count: 512), DocumentNaturalFrame.failure("") + Data([255])] {
            XCTAssertNil(DocumentNaturalFrame.diagnostic(data))
        }
    }
}
