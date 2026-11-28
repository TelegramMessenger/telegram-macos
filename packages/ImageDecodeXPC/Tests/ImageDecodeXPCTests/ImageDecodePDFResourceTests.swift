import CoreGraphics
import CoreText
import Foundation
import ImageIO
import XCTest
import zlib
@testable import ImageDecodeXPC
@testable import ImageDecodeServer

final class ImageDecodePDFResourceTests: XCTestCase {
    private func compressedPixels(count: Int) throws -> Data {
        var stream = z_stream()
        XCTAssertEqual(deflateInit_(&stream, Z_BEST_COMPRESSION, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)), Z_OK)
        defer { deflateEnd(&stream) }
        var input = [UInt8](repeating: 0, count: 65536)
        var output = [UInt8](repeating: 0, count: 65536)
        var result = Data()
        var remaining = count
        repeat {
            let inputCount = min(remaining, input.count)
            remaining -= inputCount
            try input.withUnsafeMutableBytes { inputBytes in
                stream.next_in = inputBytes.baseAddress!.assumingMemoryBound(to: UInt8.self)
                stream.avail_in = uInt(inputCount)
                repeat {
                    try output.withUnsafeMutableBytes { outputBytes in
                        stream.next_out = outputBytes.baseAddress!.assumingMemoryBound(to: UInt8.self)
                        stream.avail_out = uInt(outputBytes.count)
                        let status = deflate(&stream, remaining == 0 ? Z_FINISH : Z_NO_FLUSH)
                        guard status == Z_OK || status == Z_STREAM_END else { throw NSError(domain: "PDFTestCompression", code: Int(status)) }
                        result.append(outputBytes.bindMemory(to: UInt8.self).baseAddress!, count: outputBytes.count - Int(stream.avail_out))
                    }
                } while stream.avail_in > 0 || stream.avail_out == 0
            }
        } while remaining > 0
        return result
    }

    private func document(objects: [Data]) -> Data {
        var data = Data("%PDF-1.4\n".utf8)
        var offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(data.count)
            data.append(Data("\(index + 1) 0 obj\n".utf8))
            data.append(object)
            data.append(Data("\nendobj\n".utf8))
        }
        let xref = data.count
        data.append(Data("xref\n0 \(objects.count + 1)\n0000000000 65535 f \n".utf8))
        for offset in offsets { data.append(Data(String(format: "%010d 00000 n \n", offset).utf8)) }
        data.append(Data("trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n".utf8))
        return data
    }

    private func stream(_ data: Data, dictionary: String = "") -> Data {
        var object = Data("<< /Length \(data.count) \(dictionary) >>\nstream\n".utf8)
        object.append(data)
        object.append(Data("\nendstream".utf8))
        return object
    }

    private func imagePDF(width: Int, height: Int) throws -> Data {
        return document(objects: [
            Data("<< /Type /Catalog /Pages 2 0 R >>".utf8),
            Data("<< /Type /Pages /Kids [3 0 R] /Count 1 >>".utf8),
            Data("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 64 64] /Resources << /XObject << /Im 5 0 R >> >> /Contents 4 0 R >>".utf8),
            stream(Data("q 64 0 0 64 0 0 cm /Im Do Q".utf8)),
            stream(try compressedPixels(count: width * height * 3), dictionary: "/Type /XObject /Subtype /Image /Width \(width) /Height \(height) /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode")
        ])
    }

    private func pagePDF(resources: String, content: Data, extra: [Data], pageEntries: String = "") -> Data {
        return document(objects: [
            Data("<< /Type /Catalog /Pages 2 0 R >>".utf8),
            Data("<< /Type /Pages /Kids [3 0 R] /Count 1 >>".utf8),
            Data("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 64 64] /Resources \(resources) /Contents 4 0 R \(pageEntries) >>".utf8),
            stream(content)
        ] + extra)
    }

    private func reserve(_ data: Data, workingSet: ImageDecodeWorkingSet = ImageDecodeWorkingSet()) throws {
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        let pdf = try XCTUnwrap(CGPDFDocument(provider))
        try ImageDecodePDFResources(data: data, workingSet: workingSet).reserve(page: XCTUnwrap(pdf.page(at: 1)))
    }

    func testOversizedInlineImageAndAliasedContentCannotBypassAdmission() throws {
        let content = Data("q BI /W 8192 /H 8192 /CS /RGB /BPC 8 ID abc EI Q".utf8)
        for alias in ["", "/Alias 4 0 R", "/A 4 0 R", "/Z 4 0 R", "/Private 4 0 R"] {
            let data = pagePDF(resources: "<< >>", content: content, extra: [], pageEntries: alias)
            XCTAssertThrowsError(try reserve(data), alias)
        }
    }

    func testResourceNamedParentCannotHideAnEmbeddedImage() throws {
        let image = stream(Data([0]), dictionary: "/Subtype /Image /Width 8192 /Height 8192 /BitsPerComponent 8 /ColorSpace /DeviceRGB")
        let data = pagePDF(resources: "<< /XObject << /Parent 5 0 R >> >>", content: Data("/Parent Do".utf8), extra: [image])
        XCTAssertThrowsError(try reserve(data))
    }

    func testNestedFormsPatternsMasksAndType3GlyphsReserveImages() throws {
        let image = stream(Data([0]), dictionary: "/Subtype /Image /Width 8192 /Height 8192 /BitsPerComponent 8 /ColorSpace /DeviceRGB")
        let variants: [(String, Data)] = [
            ("/XObject << /Form 5 0 R >>", stream(Data("/Im Do".utf8), dictionary: "/Subtype /Form /BBox [0 0 64 64] /Resources << /XObject << /Im 6 0 R >> >>")),
            ("/Pattern << /P 5 0 R >>", stream(Data("/Im Do".utf8), dictionary: "/PatternType 1 /PaintType 1 /TilingType 1 /BBox [0 0 64 64] /XStep 64 /YStep 64 /Resources << /XObject << /Im 6 0 R >> >>")),
            ("/XObject << /Im 5 0 R >>", stream(Data([0, 0, 0]), dictionary: "/Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceRGB /SMask 6 0 R")),
            ("/Font << /F 5 0 R >>", Data("<< /Subtype /Type3 /Resources << /XObject << /Im 6 0 R >> >> /CharProcs << >> >>".utf8))
        ]
        for (resources, object) in variants {
            let data = pagePDF(resources: "<< \(resources) >>", content: Data(), extra: [object, image])
            XCTAssertThrowsError(try reserve(data), resources)
        }
        let inline = Data("BI /W 8192 /H 8192 /CS /RGB /BPC 8 ID abc EI".utf8)
        for dictionary in ["/Subtype /Form /BBox [0 0 64 64]", "/PatternType 1 /BBox [0 0 64 64]"] {
            let data = pagePDF(resources: "<< /XObject << /X 5 0 R >> >>", content: Data(), extra: [stream(inline, dictionary: dictionary)])
            XCTAssertThrowsError(try reserve(data), dictionary)
        }
        let glyph = pagePDF(resources: "<< /Font << /F 5 0 R >> >>", content: Data(), extra: [Data("<< /Subtype /Type3 /CharProcs << /a 6 0 R >> >>".utf8), stream(inline)])
        XCTAssertThrowsError(try reserve(glyph))
    }

    func testRepeatedInlineImagesAreEachAccounted() throws {
        let compressed = try compressedPixels(count: 4096 * 4096 * 3)
        var content = Data()
        for _ in 0 ..< 4 {
            content.append(Data("BI /W 4096 /H 4096 /CS /RGB /BPC 8 /F /Fl ID ".utf8))
            content.append(compressed)
            content.append(Data("\nEI\n".utf8))
        }
        XCTAssertThrowsError(try reserve(pagePDF(resources: "<< >>", content: content, extra: [])))
    }

    func testCyclicAndAliasedResourcesStayBoundedWithoutDuplicateCharges() throws {
        let image = stream(Data([0, 0, 0]), dictionary: "/Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceRGB")
        let data = pagePDF(resources: "5 0 R", content: Data(), extra: [Data("<< /Cycle 5 0 R /XObject << /A 6 0 R /B 6 0 R >> >>".utf8), image])
        let workingSet = ImageDecodeWorkingSet()
        try reserve(data, workingSet: workingSet)
        XCTAssertEqual(workingSet.bytes, 8 + data.count * 7)
    }

    func testPDFResourcesShareAndReleaseTheWorkingSetBudget() throws {
        let data = try imagePDF(width: 256, height: 256)
        let measurement = ImageDecodeWorkingSet()
        try reserve(data, workingSet: measurement)
        let budget = ImageDecodeOutputBudget(maximumBytes: measurement.bytes * 2 - 1)
        var first: ImageDecodeWorkingSet? = ImageDecodeWorkingSet(budget: budget)
        try reserve(data, workingSet: XCTUnwrap(first))
        XCTAssertThrowsError(try reserve(data, workingSet: ImageDecodeWorkingSet(budget: budget))) { error in
            guard case ImageDecodeWorkingSet.Failure.busy = error else { return XCTFail("Expected shared budget contention") }
        }
        first = nil
        XCTAssertNoThrow(try reserve(data, workingSet: ImageDecodeWorkingSet(budget: budget)))
    }

    func testUnboundedFaxGeometryIsRejectedBeforeDrawing() throws {
        for parameters in ["", "/DecodeParms << /Columns 65536 /Rows 65536 >>", "/DecodeParms << /Columns 64 /Rows 0 >>", "/DecodeParms << /Columns 64 /Rows 64 >>", "/DecodeParms << /Columns 64 /Rows 64 /EndOfBlock true >>"] {
            let image = stream(Data([0]), dictionary: "/Subtype /Image /Width 64 /Height 64 /BitsPerComponent 1 /ColorSpace /DeviceGray /Filter /CCITTFaxDecode \(parameters)")
            let data = pagePDF(resources: "<< /XObject << /Im 5 0 R >> >>", content: Data(), extra: [image])
            XCTAssertThrowsError(try reserve(data), parameters)
        }
    }

    func testImageCodecsCannotHideInNonImageResources() throws {
        for filter in ["DCTDecode", "JPXDecode"] {
            let resource = stream(Data([0]), dictionary: "/Filter /\(filter)")
            let data = pagePDF(resources: "<< /Stored 5 0 R >>", content: Data(), extra: [resource])
            XCTAssertThrowsError(try reserve(data), filter)
        }
    }

    func testRepairedStreamLengthCannotLowerExpansionAdmission() throws {
        let compressed = try compressedPixels(count: 65536)
        var object = Data("<< /Length 1 /Filter /FlateDecode >>\nstream\n".utf8)
        object.append(compressed)
        object.append(Data("\nendstream".utf8))
        let data = pagePDF(resources: "<< /Stored 5 0 R >>", content: Data(), extra: [object])
        let workingSet = ImageDecodeWorkingSet()
        try reserve(data, workingSet: workingSet)
        XCTAssertGreaterThanOrEqual(workingSet.bytes, data.count * 1032 * 2)
    }

    func testExactStreamLengthLowersFlateChargeOnlyWithoutObjectStreams() throws {
        let compressed = try compressedPixels(count: 65536)
        let flate = stream(compressed, dictionary: "/Filter /FlateDecode")
        let plain = pagePDF(resources: "<< /Stored 5 0 R >>", content: Data(), extra: [flate])
        let exact = ImageDecodeWorkingSet()
        try reserve(plain, workingSet: exact)
        XCTAssertLessThan(exact.bytes, plain.count * 1032)
        XCTAssertGreaterThanOrEqual(exact.bytes, compressed.count * 1032 * 2)
        let objectStream = pagePDF(resources: "<< /Stored 5 0 R /Marker 6 0 R >>", content: Data(), extra: [flate, Data("<< /Type /ObjStm >>".utf8)])
        let conservative = ImageDecodeWorkingSet()
        try reserve(objectStream, workingSet: conservative)
        XCTAssertGreaterThanOrEqual(conservative.bytes, objectStream.count * 1032 * 2)
    }

    func testAliasedType3CharProcsCannotSkipInlineAdmission() throws {
        for alias in ["A", "Z", "Alias", "Private"] {
            let font = Data("<< /Subtype /Type3 /\(alias) 6 0 R /CharProcs 6 0 R >>".utf8)
            let glyphs = Data("<< /a 7 0 R >>".utf8)
            let content = Data("BI /W 8192 /H 8192 /CS /RGB /BPC 8 ID abc EI".utf8)
            let data = pagePDF(resources: "<< /Font << /F 5 0 R >> >>", content: Data(), extra: [font, glyphs, stream(content)])
            XCTAssertThrowsError(try reserve(data), alias)
        }
    }

    func testUnrelatedPDFPaddingDoesNotRejectSmallCompressedResources() throws {
        let original = try imagePDF(width: 256, height: 256)
        for size in [240 * 1024, 256 * 1024, 4 * 1024 * 1024] {
            var data = original
            data.append(Data(repeating: 32, count: size - original.count))
            let output = try XCTUnwrap(ImageDecodeEngine.decode(data, options: ImageDecodeOptions(maxPixelSize: 64)), "PDF size: \(size)")
            let result = try XCTUnwrap(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: output.2))
            let image = try XCTUnwrap(result.image)
            XCTAssertEqual(image.width, 64)
            XCTAssertEqual(image.height, 64)
            XCTAssertEqual(Array((try XCTUnwrap(image.dataProvider?.data) as Data).prefix(4)), [0, 0, 0, 255])
        }
    }

    func testUnrelatedUncompressedResourceDoesNotInflateSmallFlateCharge() throws {
        let stored = stream(Data(repeating: 32, count: 256 * 1024))
        let image = stream(try compressedPixels(count: 256 * 256 * 3), dictionary: "/Type /XObject /Subtype /Image /Width 256 /Height 256 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode")
        let data = pagePDF(resources: "<< /Stored 5 0 R /XObject << /Im 6 0 R >> >>", content: Data("q 64 0 0 64 0 0 cm /Im Do Q".utf8), extra: [stored, image])
        let output = try XCTUnwrap(ImageDecodeEngine.decode(data, options: ImageDecodeOptions(maxPixelSize: 64)))
        let result = try XCTUnwrap(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: output.2))
        XCTAssertEqual(Array((try XCTUnwrap(result.image?.dataProvider?.data) as Data).prefix(4)), [0, 0, 0, 255])
    }

    func testEmbeddedJPEGHeaderDimensionsAreCharged() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 256, height: 256, bitsPerComponent: 8, bytesPerRow: 1024, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.8, green: 0.2, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
        let encoded = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(encoded, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        for dimension in [16, 256] {
            let image = stream(encoded as Data, dictionary: "/Subtype /Image /Width \(dimension) /Height \(dimension) /BitsPerComponent 8 /ColorSpace /DeviceRGB /Filter /DCTDecode")
            let data = pagePDF(resources: "<< /XObject << /Im 5 0 R >> >>", content: Data("q 64 0 0 64 0 0 cm /Im Do Q".utf8), extra: [image])
            let workingSet = ImageDecodeWorkingSet()
            try reserve(data, workingSet: workingSet)
            XCTAssertGreaterThanOrEqual(workingSet.bytes, 256 * 256 * 8)
            XCTAssertNotNil(ImageDecodeEngine.decode(data, options: ImageDecodeOptions(maxPixelSize: 64)))
        }
    }

    func testEmbeddedFontAndVectorPageStillRender() throws {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 120, height: 48)
        let context = try XCTUnwrap(CGContext(consumer: XCTUnwrap(CGDataConsumer(data: data)), mediaBox: &box, nil))
        context.beginPDFPage(nil)
        context.textPosition = CGPoint(x: 4, y: 16)
        let text = NSAttributedString(string: "PDF text", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 18, nil)])
        CTLineDraw(CTLineCreateWithAttributedString(text), context)
        context.endPDFPage()
        context.closePDF()
        let output = try XCTUnwrap(ImageDecodeEngine.decode(data as Data, options: ImageDecodeOptions(maxPixelSize: 128)))
        let result = try XCTUnwrap(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: output.2))
        let image = try XCTUnwrap(result.image)
        let pixels = try XCTUnwrap(image.dataProvider?.data) as Data
        XCTAssertEqual(image.width, 120)
        XCTAssertTrue(stride(from: 3, to: pixels.count, by: 4).contains(where: { pixels[$0] != 0 }))
    }

    func testSmallPDFPageRejectsOversizedCompressedImageBeforeDrawing() throws {
        let data = try imagePDF(width: 8192, height: 8192)
        XCTAssertLessThan(data.count, 256 * 1024)
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        let pdf = try XCTUnwrap(CGPDFDocument(provider))
        XCTAssertEqual(pdf.page(at: 1)?.getBoxRect(.mediaBox), CGRect(x: 0, y: 0, width: 64, height: 64))
        XCTAssertNil(ImageDecodeEngine.decode(data, options: ImageDecodeOptions(maxPixelSize: 64)))
    }

    func testSmallEmbeddedImageKeepsVisiblePixels() throws {
        let data = try imagePDF(width: 256, height: 256)
        let output = try XCTUnwrap(ImageDecodeEngine.decode(data, options: ImageDecodeOptions(maxPixelSize: 64)))
        let result = try XCTUnwrap(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: output.2))
        let image = try XCTUnwrap(result.image)
        XCTAssertEqual(image.width, 64)
        XCTAssertEqual(image.height, 64)
        let pixels = try XCTUnwrap(image.dataProvider?.data) as Data
        XCTAssertEqual(Array(pixels.prefix(4)), [0, 0, 0, 255])
    }
}
