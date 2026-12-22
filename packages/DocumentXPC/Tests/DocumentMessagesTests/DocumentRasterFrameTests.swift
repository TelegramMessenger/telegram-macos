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

    func testRasterReplyKeepsItsBytesAndRoundTrips() throws {
        let expected = Data([68, 79, 67, 82, 65, 83, 84, 1, 72, 0, 0, 0, 8, 0, 0, 0, 32, 0, 0, 0, 2, 32, 0, 0, 5, 0, 0, 0])
        XCTAssertEqual(try header(color: 5), expected + (try XCTUnwrap(DocumentPDFWire.encode(metadata))))
        for (half, color, row) in [(false, 0, 16), (true, 6, 32), (true, DocumentRasterFrame.displayColor, 32)] {
            let header = try header(half: half, color: color)
            let frame = try XCTUnwrap(DocumentRasterFrame.reply((Data([1, 2]) + header + Data(count: row * 3)).dropFirst(2), colorSpaces: colors))
            XCTAssertEqual([frame.width, frame.height, frame.row, frame.pixelCount, frame.pixelOffset, frame.color], [4, 3, row, row * 3, header.count, color])
            XCTAssertEqual(frame.profile, Data(repeating: 9, count: color == DocumentRasterFrame.displayColor ? 32 : 0))
            XCTAssertEqual(frame.metadata.text, metadata.text)
        }
    }

    func testRasterReplyRejectsTruncatedMismatchedAndOversizedFrames() throws {
        for color in [0, DocumentRasterFrame.displayColor] {
            let header = try header(color: color), reply = header + Data(count: 48)
            XCTAssertNotNil(DocumentRasterFrame.header(header, colorSpaces: colors))
            for count in 0 ..< reply.count {
                XCTAssertNil(DocumentRasterFrame.reply(reply.prefix(count), colorSpaces: colors))
                XCTAssertEqual(DocumentRasterFrame.header(reply.prefix(count), colorSpaces: colors) == nil, count != header.count)
            }
            XCTAssertNil(DocumentRasterFrame.reply(reply + Data([0]), colorSpaces: colors))
            for version in [0, 2, 3, 4, 255] as [UInt8] {
                var changed = reply
                changed[7] = version
                XCTAssertNil(DocumentRasterFrame.reply(changed, colorSpaces: colors))
            }
            for (offset, value) in [(8, 0), (8, 71), (8, .max), (12, 16), (16, 64), (16, 128), (20, 0), (20, 0x1101), (20, .max), (24, 7), (24, .max - 1)] as [(Int, UInt32)] {
                XCTAssertNil(DocumentRasterFrame.reply(replacing(reply, at: offset, with: value), colorSpaces: colors), "offset \(offset)")
            }
        }
        XCTAssertNil(DocumentRasterFrame.header(try header() + Data(count: DocumentRasterFrame.maximumReplyBytes), colorSpaces: colors))
        let largest = CGSize(width: 8192, height: 8192)
        XCTAssertNotNil(DocumentRasterFrame.header(try header(metadata: DocumentPDFMetadata(text: "", pageCount: 1, pageSize: largest)), colorSpaces: colors))
        for (size, half) in [(largest, true), (CGSize(width: 8193, height: 1), false), (CGSize(width: 1.5, height: 1), false), (CGSize(width: CGFloat.nan, height: 1), false)] {
            XCTAssertNil(DocumentRasterFrame.encode(metadata: DocumentPDFMetadata(text: "", pageCount: 1, pageSize: size), bits: half ? 16 : 8, pixelBits: half ? 64 : 32, info: half ? 0x1101 : 0x2002, color: 0, profile: Data()))
        }
    }

    func testMappedAndBufferedFramesCheckThePixelStorage() throws {
        let page = 4096, header = try header()
        XCTAssertEqual(DocumentRasterFrame.split(header, colorSpaces: colors, pixels: 48, page: page)?.offset, 0)
        let mapped = DocumentRasterFrame.encodeMapped(header, offset: 100)
        XCTAssertEqual(mapped, Data([68, 79, 67, 82, 65, 83, 84, 2, 100, 0, 0, 0]) + header)
        XCTAssertEqual(DocumentRasterFrame.split(mapped, colorSpaces: colors, pixels: page, page: page)?.offset, 100)
        for (data, pixels) in [(header, 47), (header, 49), (mapped, 0), (mapped, 148), (mapped, page * 2), (mapped + Data([0]), page), (replacing(mapped, at: 8, with: 4096), page * 2), (replacing(mapped, at: 8, with: .max), page)] {
            XCTAssertNil(DocumentRasterFrame.split(data, colorSpaces: colors, pixels: pixels, page: page))
        }
        for count in 0 ..< mapped.count {
            XCTAssertNil(DocumentRasterFrame.split(mapped.prefix(count), colorSpaces: colors, pixels: page, page: page))
        }
        let buffered = DocumentRasterFrame.encodeBuffered(header)
        XCTAssertEqual(buffered, Data([68, 79, 67, 82, 65, 83, 84, 3]) + header)
        XCTAssertEqual(DocumentRasterFrame.buffered(buffered, colorSpaces: colors, capacity: 48)?.row, 16)
        XCTAssertNil(DocumentRasterFrame.buffered(buffered, colorSpaces: colors, capacity: 47))
        XCTAssertNil(DocumentRasterFrame.buffered(buffered.dropLast(), colorSpaces: colors, capacity: 48))
        XCTAssertNil(DocumentRasterFrame.buffered(header, colorSpaces: colors, capacity: 48))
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

    func testRecognitionPixelsMustFillTheirMapping() {
        func valid(_ length: Int, offset: Int = 0, width: Int = 32, height: Int = 32, row: Int = 128) -> Bool {
            DocumentPixelMapping.isValid(length: length, offset: offset, width: width, height: height, bytesPerRow: row, page: 4096)
        }
        XCTAssertTrue(valid(4096))
        XCTAssertTrue(valid(8192, offset: 1))
        for rejected in [valid(4095), valid(8192), valid(4096, offset: 1), valid(4096, offset: -1), valid(8192, offset: 4096), valid(4096, width: 0), valid(4096, height: -1), valid(4096, row: 132), valid(4096, width: 31), valid(4096, width: .max, height: .max, row: .max)] {
            XCTAssertFalse(rejected)
        }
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
}
