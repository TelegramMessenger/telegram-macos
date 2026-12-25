import DocumentMessages
import DocumentRecords
import Foundation
import XCTest

final class DocumentWireCodingTests: XCTestCase {
    func testWireHelpersRoundTripAndRejectMalformedInputs() throws {
        let magic = Data("TESTWIRE".utf8)
        let preview = DocumentImagePreview(data: Data([1, 2, 3, 4]), width: 1, height: 1, size: CGSize(width: 1, height: 1))
        var writer = DocumentWireWriter(magic: magic, capacity: 64)
        writer.bool(true)
        writer.bool(false)
        writer.size(CGSize(width: 12.5, height: 34.25))
        writer.optionalString("label")
        writer.optionalString(nil)
        XCTAssertTrue(writer.optionalContent(preview, encode: DocumentImageWire.encode))
        XCTAssertTrue(writer.optionalContent(nil as DocumentImagePreview?, encode: DocumentImageWire.encode))
        XCTAssertFalse(writer.optionalContent("x") { _ in nil })
        writer.preview(preview)
        XCTAssertNotNil(writer.finish(limit: writer.data.count))
        XCTAssertNil(writer.finish(limit: writer.data.count - 1))

        let decoded: (Bool, Bool, CGSize, String?, String?, DocumentImagePreview?, DocumentImagePreview?, DocumentImagePreview)? =
            DocumentWireReader.decode(writer.data, magic: magic, limit: writer.data.count) { reader in
                try (reader.bool(), reader.bool(), reader.size(), reader.optionalString(limit: 16), reader.optionalString(limit: 16),
                     reader.optionalContent(limit: 128, decode: DocumentImageWire.decodePreview),
                     reader.optionalContent(limit: 128, decode: DocumentImageWire.decodePreview),
                     reader.preview(limit: 16))
            }
        let values = try XCTUnwrap(decoded)
        XCTAssertEqual([values.0, values.1], [true, false])
        XCTAssertEqual(values.2, CGSize(width: 12.5, height: 34.25))
        XCTAssertEqual(values.3, "label")
        XCTAssertNil(values.4)
        XCTAssertEqual(values.5?.data, preview.data)
        XCTAssertNil(values.6)
        XCTAssertEqual(values.7.data, preview.data)

        XCTAssertNil(DocumentWireReader.decode(writer.data + Data([0]), magic: magic, limit: writer.data.count + 1) { _ in true })
        XCTAssertNil(DocumentWireReader.decode(writer.data, magic: Data("OTHERMAG".utf8), limit: writer.data.count) { _ in true })
        XCTAssertNil(DocumentWireReader.decode(writer.data, magic: magic, limit: writer.data.count - 1) { _ in true })

        var badBool = DocumentWireWriter(magic: magic)
        badBool.integer(2)
        XCTAssertNil(DocumentWireReader.decode(badBool.data, magic: magic, limit: 64) { try $0.bool() })

        var badOptional = DocumentWireWriter(magic: magic)
        badOptional.content(Data([1, 2, 3]))
        XCTAssertNil(DocumentWireReader.decode(badOptional.data, magic: magic, limit: 64) { try $0.optionalContent(limit: 16, decode: DocumentImageWire.decodePreview) })
    }

    func testWallpaperHelpersDecompressAndValidateMetadata() throws {
        let plain = DocumentWallpaperInput(data: Data("<svg/>".utf8), size: CGSize(width: 4, height: 4), pattern: nil, render: true)
        XCTAssertEqual(plain.decompressedData { _, _ in XCTFail("plain data should not inflate"); return nil }, plain.data)

        let gzipped = DocumentWallpaperInput(data: Data([0x1f, 0x8b, 0x08, 0x00]), size: CGSize(width: 4, height: 4), pattern: nil, render: true)
        var observedLimit = 0
        XCTAssertEqual(gzipped.decompressedData { _, limit in observedLimit = limit; return Data("<svg/>".utf8) }, Data("<svg/>".utf8))
        XCTAssertEqual(observedLimit, DocumentWallpaperInput.maximumDataBytes)
        XCTAssertNil(gzipped.decompressedData { _, _ in nil })

        let validJSON: [String: Any] = [
            "version": 1, "imageSize": ["w": 64.0, "h": 64.0], "scale": 2.0, "offset": ["x": 0.0, "y": 0.0],
            "slots": [["i": 0, "pixel": ["x": 1.0, "y": 2.0, "w": 10.0, "h": 12.0]]], "neatSpot": 0
        ]
        let metadata = try XCTUnwrap(DocumentWallpaperMetadata.decode(jsonObject: validJSON))
        XCTAssertEqual(metadata.slots.count, 1)
        var badVersion = validJSON
        badVersion["version"] = 2
        XCTAssertNil(DocumentWallpaperMetadata.decode(jsonObject: badVersion))
        XCTAssertNil(DocumentWallpaperMetadata.decode(jsonObject: "not-a-json-object"))

        let encodedResult = try XCTUnwrap(DocumentWallpaperWire.encode(DocumentWallpaperResult(image: nil, metadata: metadata)))
        let decodedResult = try XCTUnwrap(DocumentWallpaperWire.decodeResult(encodedResult))
        XCTAssertNil(decodedResult.image)
        XCTAssertEqual(decodedResult.metadata?.neatSpot, 0)
    }
}
