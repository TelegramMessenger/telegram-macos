import DocumentMessages
import DocumentRecords
import XCTest

final class DocumentRasterFrameTests: XCTestCase {
    private let metadata = DocumentPDFMetadata(text: "Résumé", pageCount: 3, pageSize: CGSize(width: 4, height: 3))
    private let colors = 7

    private func header(half: Bool = false, color: Int = 0, metadata: DocumentPDFMetadata? = nil) throws -> Data {
        try XCTUnwrap(DocumentRasterFrame.encode(metadata: metadata ?? self.metadata, bits: half ? 16 : 8, pixelBits: half ? 64 : 32, info: half ? 0x1101 : 0x2002, color: color, profile: Data(repeating: 9, count: color == DocumentRasterFrame.displayColor ? 32 : 0)))
    }

    private func replacing(_ data: Data, at offset: Int, with value: UInt32) -> Data {
        var data = data
        data.replaceSubrange(offset ..< offset + 4, with: (0 ..< 4).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) })
        return data
    }

    func testRasterHeaderKeepsItsBytesAndRoundTrips() throws {
        let expected = Data([68, 79, 67, 82, 65, 83, 84, 1, 72, 0, 0, 0, 8, 0, 0, 0, 32, 0, 0, 0, 2, 32, 0, 0, 5, 0, 0, 0])
        XCTAssertEqual(try header(color: 5), expected + (try XCTUnwrap(DocumentPDFWire.encode(metadata))))
        for (half, color, row) in [(false, 0, 16), (true, 6, 32), (true, DocumentRasterFrame.displayColor, 32)] {
            let header = try header(half: half, color: color)
            let frame = try XCTUnwrap(DocumentRasterFrame.header((Data([1, 2]) + header).dropFirst(2), colorSpaces: colors))
            XCTAssertEqual([frame.width, frame.height, frame.row, frame.color], [4, 3, row, color])
            XCTAssertEqual(frame.profile, Data(repeating: 9, count: color == DocumentRasterFrame.displayColor ? 32 : 0))
            XCTAssertEqual(frame.metadata.text, metadata.text)
        }
    }

    func testRasterHeaderRejectsTruncatedMismatchedAndOversizedFrames() throws {
        for color in [0, DocumentRasterFrame.displayColor] {
            let header = try header(color: color)
            for count in 0 ..< header.count {
                XCTAssertNil(DocumentRasterFrame.header(header.prefix(count), colorSpaces: colors))
            }
            XCTAssertNil(DocumentRasterFrame.header(header + Data([0]), colorSpaces: colors))
            for version in [0, 2, 3, 4, 255] as [UInt8] {
                var changed = header
                changed[7] = version
                XCTAssertNil(DocumentRasterFrame.header(changed, colorSpaces: colors))
            }
            for (offset, value) in [(8, 0), (8, 71), (8, .max), (12, 16), (16, 64), (16, 128), (20, 0), (20, 0x1101), (20, .max), (24, 7), (24, .max - 1)] as [(Int, UInt32)] {
                XCTAssertNil(DocumentRasterFrame.header(replacing(header, at: offset, with: value), colorSpaces: colors), "offset \(offset)")
            }
        }
        let largest = CGSize(width: 8192, height: 8192)
        XCTAssertNotNil(DocumentRasterFrame.header(try header(metadata: DocumentPDFMetadata(text: "", pageCount: 1, pageSize: largest)), colorSpaces: colors))
        for (size, half) in [(largest, true), (CGSize(width: 8193, height: 1), false), (CGSize(width: 1.5, height: 1), false), (CGSize(width: CGFloat.nan, height: 1), false)] {
            XCTAssertNil(DocumentRasterFrame.encode(metadata: DocumentPDFMetadata(text: "", pageCount: 1, pageSize: size), bits: half ? 16 : 8, pixelBits: half ? 64 : 32, info: half ? 0x1101 : 0x2002, color: 0, profile: Data()))
        }
    }

    func testNaturalReplyRejectsShortPixelsAndForgedLengths() throws {
        let header = try XCTUnwrap(DocumentNaturalFrame.encode(metadata)), reply = header + Data(count: 48)
        XCTAssertEqual(header, Data([72, 0, 0, 0]) + (try XCTUnwrap(DocumentPDFWire.encode(metadata))))
        let frame = try XCTUnwrap(DocumentNaturalFrame.decode(reply))
        XCTAssertEqual([frame.width, frame.height, frame.pixelOffset, frame.metadata.pageCount], [4, 3, header.count, 3])
        for count in 0 ..< reply.count {
            XCTAssertNil(DocumentNaturalFrame.decode(reply.prefix(count)))
        }
        for data in [reply + Data([0]), replacing(reply, at: 0, with: 71), replacing(reply, at: 0, with: .max), replacing(reply, at: 8, with: 0x03000000)] {
            XCTAssertNil(DocumentNaturalFrame.decode(data))
        }
        XCTAssertNil(DocumentNaturalFrame.encode(DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 1.5, height: 1))))
    }

    func testRecognitionReplyRejectsExcessAndNonfiniteObservations() throws {
        func value(_ text: String = "a", x: CGFloat = 0.5, width: CGFloat = 0.25) -> DocumentRecognition {
            DocumentRecognition(kind: .qr, text: text, topLeft: CGPoint(x: x, y: 1), topRight: .zero, bottomLeft: .zero, bottomRight: .zero, boundingBox: CGRect(x: 0.5, y: 0.5, width: width, height: 0.5))
        }
        func decoded(_ values: [DocumentRecognition]) throws -> [DocumentRecognition]? {
            DocumentRecordWire.decodeRecognitions(try XCTUnwrap(DocumentRecordWire.encode(values)))
        }
        let json = Data(#"[{"kind":"qr","text":"a","topLeft":[0.5,1],"topRight":[0,0],"bottomLeft":[0,0],"bottomRight":[0,0],"boundingBox":[[0.5,0.5],[0.25,0.5]]}]"#.utf8)
        let reply = try XCTUnwrap(DocumentRecordWire.decodeRecognitions(json)?.first)
        XCTAssertEqual(reply.kind, .qr)
        XCTAssertEqual(reply.topLeft, CGPoint(x: 0.5, y: 1))
        XCTAssertEqual(reply.boundingBox, value().boundingBox)
        for count in 0 ..< json.count {
            XCTAssertNil(DocumentRecordWire.decodeRecognitions(json.prefix(count)))
        }
        XCTAssertEqual(try decoded(Array(repeating: value(), count: 4096))?.count, 4096)
        XCTAssertEqual(try decoded([])?.count, 0)
        let half = String(repeating: "a", count: DocumentLimits.maximumTextUnits / 2)
        XCTAssertNotNil(try decoded([value(half), value(half)]))
        for values in [Array(repeating: value(), count: 4097), [value(half), value(half), value()], [value(x: 1.02)], [value(x: -0.02)], [value(width: 0.52)]] {
            XCTAssertNil(try decoded(values))
        }
        XCTAssertNil(DocumentRecordWire.encode([value(x: .nan)]))
        XCTAssertFalse(value(x: .infinity).isValid)
        for reply in [Data(), Data("[{}]".utf8), Data(String(decoding: json, as: UTF8.self).replacingOccurrences(of: "qr", with: "face").utf8), Data(count: DocumentLimits.maximumReplyBytes + 1)] {
            XCTAssertNil(DocumentRecordWire.decodeRecognitions(reply))
        }
    }

    func testSubjectMetadataBounds() {
        XCTAssertTrue(DocumentSubject(width: 10, height: 20, rect: CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5)).isValid)
        for bad in [
            DocumentSubject(width: 0, height: 20, rect: CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5)),
            DocumentSubject(width: 10, height: 20000, rect: CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5)),
            DocumentSubject(width: 10, height: 20, rect: CGRect(x: 0.9, y: 0.1, width: 0.5, height: 0.5)),
            DocumentSubject(width: 10, height: 20, rect: CGRect(x: CGFloat.nan, y: 0.1, width: 0.5, height: 0.5)),
        ] { XCTAssertFalse(bad.isValid) }
    }

    func testFaviconWireUsesBoundedRawBytesAndRejectsTruncation() throws {
        let bytes = Data(repeating: 120, count: 4096)
        let input = DocumentFaviconInput(data: bytes, size: CGSize(width: 20, height: 20), scale: 2, allowSVG: true)
        let encoded = try XCTUnwrap(DocumentImageWire.encode(input))
        XCTAssertLessThanOrEqual(encoded.count, bytes.count + 48)
        let preview = DocumentImagePreview(data: bytes, width: 32, height: 32, size: CGSize(width: 16, height: 16))
        let output = try XCTUnwrap(DocumentImageWire.encode(preview))
        XCTAssertLessThanOrEqual(output.count, bytes.count + 48)
        for count in 0 ..< encoded.count {
            XCTAssertNil(DocumentImageWire.decodeInput(encoded.prefix(count)))
        }
        for count in 0 ..< output.count {
            XCTAssertNil(DocumentImageWire.decodePreview(output.prefix(count)))
        }
        XCTAssertNil(DocumentImageWire.decodePreview(output + Data([0])))
        XCTAssertEqual(DocumentImageWire.decodePreview(output)?.data, bytes)
        XCTAssertEqual(DocumentImageWire.decodeInput(encoded)?.data, bytes)
        XCTAssertEqual(DocumentImageWire.decodePreview((Data([0]) + output).dropFirst())?.data, bytes)
        var invalidFlag = encoded
        invalidFlag[32] = 2
        XCTAssertNil(DocumentImageWire.decodeInput(invalidFlag))
        var invalidWidth = output
        invalidWidth.replaceSubrange(8 ..< 12, with: [255, 255, 255, 255])
        XCTAssertNil(DocumentImageWire.decodePreview(invalidWidth))
        XCTAssertFalse(DocumentFaviconInput(data: bytes, size: CGSize(width: CGFloat.nan, height: 20), scale: 2, allowSVG: true).isValid)
        XCTAssertFalse(DocumentFaviconInput(data: bytes, size: CGSize(width: 8193, height: 20), scale: 2, allowSVG: true).isValid)
        XCTAssertFalse(DocumentFaviconInput(data: bytes, size: .zero, scale: .infinity, allowSVG: true).isValid)
    }

    func testReaderHandlesSlicesAndIncompleteFields() throws {
        var writer = DocumentWireWriter(data: Data(count: 11))
        writer.integer(Int(UInt32.max))
        writer.number(-Double.pi)
        writer.content(Data([12, 13]))
        let slice = writer.data.dropFirst(3)
        var reader = DocumentWireReader(data: slice)
        XCTAssertEqual(try reader.integer(), Int(UInt32.max))
        XCTAssertEqual(try reader.number(), -Double.pi)
        XCTAssertEqual(try reader.content(limit: 2), Data([12, 13]))
        for n in 0 ..< slice.count {
            var truncated = DocumentWireReader(data: slice.prefix(n))
            XCTAssertThrowsError(try [truncated.integer(), Int(truncated.number()), truncated.content(limit: 2).count])
        }
        var oversized = DocumentWireReader(data: slice, offset: 8)
        XCTAssertThrowsError(try oversized.content(limit: Int.max))
    }

    func testSurfaceLayoutValidatesGeometryPrecisionAndRejectsOverflowOrPlanar() {
        for pixelBytes in [4, 8] {
            let format: UInt32 = pixelBytes == 8 ? 0x52476841 : 0x42475241
            XCTAssertTrue(DocumentSurfaceLayout(width: 401, height: 603, pixelBytes: pixelBytes, bytesPerRow: 4096, allocationSize: 4096 * 603 + 4096, planeCount: 0, pixelFormat: format).isValid(width: 401, height: 603, pixelBytes: pixelBytes, format: format))
        }
        for layout in [
            DocumentSurfaceLayout(width: 8, height: 8, pixelBytes: 8, bytesPerRow: 63, allocationSize: 512, planeCount: 0, pixelFormat: 0x52476841),
            DocumentSurfaceLayout(width: 8, height: 8, pixelBytes: 8, bytesPerRow: 64, allocationSize: 511, planeCount: 0, pixelFormat: 0x52476841),
            DocumentSurfaceLayout(width: 8, height: 8, pixelBytes: 8, bytesPerRow: Int.max, allocationSize: Int.max, planeCount: 0, pixelFormat: 0x52476841),
            DocumentSurfaceLayout(width: 8, height: 8, pixelBytes: 8, bytesPerRow: 64, allocationSize: DocumentLimits.maximumPixelBytes + 1, planeCount: 0, pixelFormat: 0x52476841),
            DocumentSurfaceLayout(width: 8, height: 8, pixelBytes: 8, bytesPerRow: 64, allocationSize: 512, planeCount: 1, pixelFormat: 0x52476841)
        ] {
            XCTAssertFalse(layout.isValid(width: 8, height: 8, pixelBytes: 8, format: 0x52476841))
        }
        let valid = DocumentSurfaceLayout(width: 8, height: 8, pixelBytes: 8, bytesPerRow: 64, allocationSize: 512, planeCount: 0, pixelFormat: 0x52476841)
        XCTAssertFalse(valid.isValid(width: 9, height: 8, pixelBytes: 8, format: 0x52476841))
        XCTAssertFalse(valid.isValid(width: 8, height: 9, pixelBytes: 8, format: 0x52476841))
        XCTAssertFalse(valid.isValid(width: 8, height: 8, pixelBytes: 4, format: 0x52476841))
        XCTAssertFalse(valid.isValid(width: 8, height: 8, pixelBytes: 8, format: 0x42475241))
        for width in [0, 8193, Int.max] {
            XCTAssertFalse(DocumentSurfaceLayout(width: width, height: 8, pixelBytes: 8, bytesPerRow: 64, allocationSize: 512, planeCount: 0, pixelFormat: 0x52476841).isValid(width: width, height: 8, pixelBytes: 8, format: 0x52476841))
        }
    }

    func testInputOrderUsesBothByteOrderAndAlphaPlacement() throws {
        let pixels = try XCTUnwrap(DocumentPixelLayout(width: 1, height: 1, bytesPerRow: 4, pageSize: 1))
        for little in [false, true] {
            for alpha in [DocumentInputPlan.Alpha.premultipliedFirst, .skipFirst, .other] {
                let plan = DocumentInputPlan(pixels: pixels, littleEndian32: little, alpha: alpha)
                let bgra = little && alpha != .other
                XCTAssertEqual(plan.bgra, bgra)
                XCTAssertEqual(plan.reservedBytes, 8)
                for format: UInt32 in [0x42475241, 0x52474241, 0x52476841, 0] {
                    let surface = DocumentSurfaceLayout(width: 1, height: 1, pixelBytes: 4, bytesPerRow: 4, allocationSize: 4, planeCount: 0, pixelFormat: format)
                    XCTAssertEqual(plan.accepts(surface), format == (bgra ? 0x42475241 : 0x52474241))
                }
            }
        }
    }

    func testInputSurfaceCannotSpendTheScratchReservation() throws {
        let pixels = try XCTUnwrap(DocumentPixelLayout(width: 71, height: 197, bytesPerRow: 384, pageSize: 16384))
        let plan = DocumentInputPlan(pixels: pixels, littleEndian32: false, alpha: .other)
        func accepts(width: Int = 71, height: Int = 197, pixelBytes: Int = 4, row: Int = 384, bytes: Int = 81920, planes: Int = 0) -> Bool {
            plan.accepts(DocumentSurfaceLayout(width: width, height: height, pixelBytes: pixelBytes, bytesPerRow: row, allocationSize: bytes, planeCount: planes, pixelFormat: 0x52474241))
        }
        XCTAssertEqual(plan.reservedBytes, 81920 + 32768)
        XCTAssertTrue(accepts())
        XCTAssertTrue(accepts(row: 284, bytes: 284 * 197))
        XCTAssertTrue(accepts(row: 320))
        XCTAssertFalse(accepts(width: 70))
        XCTAssertFalse(accepts(height: 196))
        XCTAssertFalse(accepts(pixelBytes: 8))
        XCTAssertFalse(accepts(planes: 1))
        XCTAssertFalse(accepts(row: 283))
        XCTAssertFalse(accepts(row: 385))
        XCTAssertFalse(accepts(bytes: 384 * 197 - 1))
        XCTAssertFalse(accepts(bytes: pixels.surfaceBytes + 1))
        XCTAssertFalse(accepts(bytes: plan.reservedBytes))
        for value in [Int.min, -1, 0, Int.max] {
            XCTAssertFalse(accepts(row: value))
            XCTAssertFalse(accepts(bytes: value))
        }
    }

    func testInputPlanAcceptsTheMaximumBitmap() throws {
        let pixels = try XCTUnwrap(DocumentPixelLayout(width: 8192, height: 8192, bytesPerRow: 32768, pageSize: 16384))
        let plan = DocumentInputPlan(pixels: pixels, littleEndian32: true, alpha: .skipFirst)
        XCTAssertTrue(plan.accepts(DocumentSurfaceLayout(width: 8192, height: 8192, pixelBytes: 4, bytesPerRow: 32768, allocationSize: DocumentLimits.maximumPixelBytes, planeCount: 0, pixelFormat: 0x42475241)))
    }

    func testALiftedSubjectNeedsItsOwnTightlyPackedSurface() {
        func layout(width: Int = 10, height: Int = 20, pixelBytes: Int = 4, row: Int = 64, allocation: Int = 1280, planes: Int = 0, format: UInt32 = 0x52474241) -> DocumentSurfaceLayout {
            DocumentSurfaceLayout(width: width, height: height, pixelBytes: pixelBytes, bytesPerRow: row, allocationSize: allocation, planeCount: planes, pixelFormat: format)
        }
        let subject = DocumentSubject(width: 10, height: 20, rect: CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertTrue(layout().holds(subject, alignedRow: 64))
        XCTAssertTrue(layout(row: 40, allocation: 800).holds(subject, alignedRow: 64))
        XCTAssertFalse(layout(row: 128, allocation: 2560).holds(subject, alignedRow: 64))
        for bad in [layout(width: 11), layout(height: 21, allocation: 1344), layout(pixelBytes: 8), layout(row: 39), layout(allocation: 1279), layout(planes: 1), layout(format: 0x42475241), layout(width: .max)] {
            XCTAssertFalse(bad.holds(subject, alignedRow: { XCTFail("the row of a refused surface was computed"); return 64 }()))
        }
        XCTAssertFalse(layout().holds(DocumentSubject(width: 10, height: 20, rect: CGRect(x: 0, y: 0, width: 0, height: 1)), alignedRow: 64))
        let wide = DocumentSubject(width: DocumentLimits.maximumSubjectSide + 1, height: 1, rect: subject.rect)
        XCTAssertFalse(layout(width: wide.width, height: 1, row: wide.width * 4, allocation: wide.width * 4).holds(wide, alignedRow: .max))
    }
}
