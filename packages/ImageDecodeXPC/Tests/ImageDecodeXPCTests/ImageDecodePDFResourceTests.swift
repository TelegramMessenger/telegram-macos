import CoreGraphics
import CoreText
import Foundation
import ImageIO
import XCTest
import zlib
import ImageDecodeCore
import ImageDecodeNative
@testable import ImageDecodeXPC
@testable import ImageDecodeServer

final class ImageDecodePDFResourceTests: XCTestCase {
    private func compressedPixels(count: Int) throws -> Data {
        var stream = z_stream()
        XCTAssertEqual(deflateInit_(&stream, Z_BEST_COMPRESSION, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)), Z_OK)
        defer { deflateEnd(&stream) }
        let capacity = 65536
        let input = try XCTUnwrap(CFDataCreateMutable(nil, capacity)), output = try XCTUnwrap(CFDataCreateMutable(nil, capacity))
        CFDataSetLength(input, capacity); CFDataSetLength(output, capacity)
        defer { withExtendedLifetime((input, output)) {} }
        var result = Data(), remaining = count
        repeat {
            let inputCount = min(remaining, capacity)
            remaining -= inputCount
            stream.next_in = CFDataGetMutableBytePtr(input); stream.avail_in = uInt(inputCount)
            repeat {
                stream.next_out = CFDataGetMutableBytePtr(output); stream.avail_out = uInt(capacity)
                let status = deflate(&stream, remaining == 0 ? Z_FINISH : Z_NO_FLUSH)
                guard status == Z_OK || status == Z_STREAM_END else { throw NSError(domain: "PDFTestCompression", code: Int(status)) }
                result.append((output as Data).prefix(capacity - Int(stream.avail_out)))
            } while stream.avail_in > 0 || stream.avail_out == 0
        } while remaining > 0
        return result
    }

    private func document(objects: [Data]) -> Data {
        var data = Data("%PDF-1.4\n".utf8), offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(data.count)
            data.append(Data("\(index + 1) 0 obj\n".utf8) + object + Data("\nendobj\n".utf8))
        }
        let xref = data.count
        data.append(Data("xref\n0 \(objects.count + 1)\n0000000000 65535 f \n".utf8))
        for offset in offsets { data.append(Data(String(format: "%010d 00000 n \n", offset).utf8)) }
        data.append(Data("trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n".utf8))
        return data
    }

    private func stream(_ data: Data, dictionary: String = "") -> Data {
        Data("<< /Length \(data.count) \(dictionary) >>\nstream\n".utf8) + data + Data("\nendstream".utf8)
    }

    private func pagePDF(resources: String, content: Data = Data(), extra: [Data] = [], pageEntries: String = "") -> Data {
        document(objects: [
            Data("<< /Type /Catalog /Pages 2 0 R >>".utf8),
            Data("<< /Type /Pages /Kids [3 0 R] /Count 1 >>".utf8),
            Data("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 64 64] /Resources \(resources) /Contents 4 0 R \(pageEntries) >>".utf8),
            stream(content)
        ] + extra)
    }

    private func imagePDF(width: Int, height: Int) throws -> Data {
        pagePDF(resources: "<< /XObject << /Im 5 0 R >> >>", content: Data("q 64 0 0 64 0 0 cm /Im Do Q".utf8), extra: [
            stream(try compressedPixels(count: width * height * 3), dictionary: "/Type /XObject /Subtype /Image /Width \(width) /Height \(height) /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode")
        ])
    }

    private func reserve(_ data: Data, workingSet: ImageDecodeWorkingSet = ImageDecodeWorkingSet()) throws {
        let pdf = try XCTUnwrap(CGPDFDocument(try XCTUnwrap(CGDataProvider(data: data as CFData))))
        try ImageDecodePDFResources(data: data, workingSet: workingSet).reserve(page: XCTUnwrap(pdf.page(at: 1)))
    }

    func testNativePDFNameHelpersStayInsideTheirObjects() throws {
        let data = pagePDF(resources: "<< /Kind /Ima#20ge /Filters [/FlateDecode /DCTDecode] /Label (ab) /Empty () /Count 3 >>")
        let document = try XCTUnwrap(CGPDFDocument(try XCTUnwrap(CGDataProvider(data: data as CFData))))
        defer { withExtendedLifetime(document) {} }
        var resources: CGPDFDictionaryRef?
        XCTAssertTrue(CGPDFDictionaryGetDictionary(try XCTUnwrap(document.page(at: 1)?.dictionary), "Resources", &resources))
        let dictionary = try XCTUnwrap(resources)
        XCTAssertEqual(ImageDecodePDFDictionaryCopyName(dictionary, "Kind") as Data?, Data("Ima ge".utf8))
        XCTAssertNil(ImageDecodePDFDictionaryCopyName(dictionary, "Count"))
        XCTAssertNil(ImageDecodePDFDictionaryCopyName(dictionary, "Missing"))
        var array: CGPDFArrayRef?
        XCTAssertTrue(CGPDFDictionaryGetArray(dictionary, "Filters", &array))
        let filters = try XCTUnwrap(array)
        XCTAssertEqual(ImageDecodePDFArrayCopyName(filters, 0) as Data?, Data("FlateDecode".utf8))
        XCTAssertEqual(ImageDecodePDFArrayCopyName(filters, 1) as Data?, Data("DCTDecode".utf8))
        XCTAssertNil(ImageDecodePDFArrayCopyName(filters, 2))
        XCTAssertNil(ImageDecodePDFArrayCopyName(filters, -1))
        var label: CGPDFStringRef?, empty: CGPDFStringRef?
        XCTAssertTrue(CGPDFDictionaryGetString(dictionary, "Label", &label))
        XCTAssertTrue(CGPDFDictionaryGetString(dictionary, "Empty", &empty))
        XCTAssertEqual(ImageDecodePDFStringCopyBytes(try XCTUnwrap(label)) as Data?, Data("ab".utf8))
        XCTAssertEqual(ImageDecodePDFStringCopyBytes(try XCTUnwrap(empty)) as Data?, Data())
        var object: CGPDFObjectRef?
        XCTAssertTrue(CGPDFDictionaryGetObject(dictionary, "Kind", &object))
        XCTAssertEqual(ImageDecodePDFObjectCopyName(try XCTUnwrap(object)) as Data?, Data("Ima ge".utf8))
        XCTAssertTrue(CGPDFDictionaryGetObject(dictionary, "Count", &object))
        XCTAssertNil(ImageDecodePDFObjectCopyName(try XCTUnwrap(object)))
        var keys: [String] = []
        ImageDecodePDFDictionaryApply(dictionary) { key, _ in keys.append(String(decoding: key as Data, as: UTF8.self)) }
        XCTAssertEqual(Set(keys), ["Kind", "Filters", "Label", "Empty", "Count"])
    }

    func testOversizedInlineNestedAliasedAndRepeatedImagesCannotBypassAdmission() throws {
        let inline = Data("q BI /W 8192 /H 8192 /CS /RGB /BPC 8 ID abc EI Q".utf8)
        for alias in ["", "/Alias 4 0 R", "/A 4 0 R", "/Z 4 0 R", "/Private 4 0 R"] {
            XCTAssertThrowsError(try reserve(pagePDF(resources: "<< >>", content: inline, pageEntries: alias)), alias)
        }

        let bigImage = stream(Data([0]), dictionary: "/Subtype /Image /Width 8192 /Height 8192 /BitsPerComponent 8 /ColorSpace /DeviceRGB")
        XCTAssertThrowsError(try reserve(pagePDF(resources: "<< /XObject << /Parent 5 0 R >> >>", content: Data("/Parent Do".utf8), extra: [bigImage])))

        let variants: [(String, Data)] = [
            ("/XObject << /Form 5 0 R >>", stream(Data("/Im Do".utf8), dictionary: "/Subtype /Form /BBox [0 0 64 64] /Resources << /XObject << /Im 6 0 R >> >>")),
            ("/Pattern << /P 5 0 R >>", stream(Data("/Im Do".utf8), dictionary: "/PatternType 1 /PaintType 1 /TilingType 1 /BBox [0 0 64 64] /XStep 64 /YStep 64 /Resources << /XObject << /Im 6 0 R >> >>")),
            ("/XObject << /Im 5 0 R >>", stream(Data([0, 0, 0]), dictionary: "/Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceRGB /SMask 6 0 R")),
            ("/Font << /F 5 0 R >>", Data("<< /Subtype /Type3 /Resources << /XObject << /Im 6 0 R >> >> /CharProcs << >> >>".utf8))
        ]
        for (resources, object) in variants { XCTAssertThrowsError(try reserve(pagePDF(resources: "<< \(resources) >>", extra: [object, bigImage])), resources) }

        let bareInline = Data("BI /W 8192 /H 8192 /CS /RGB /BPC 8 ID abc EI".utf8)
        for dict in ["/Subtype /Form /BBox [0 0 64 64]", "/PatternType 1 /BBox [0 0 64 64]"] {
            XCTAssertThrowsError(try reserve(pagePDF(resources: "<< /XObject << /X 5 0 R >> >>", extra: [stream(bareInline, dictionary: dict)])), dict)
        }
        XCTAssertThrowsError(try reserve(pagePDF(resources: "<< /Font << /F 5 0 R >> >>", extra: [Data("<< /Subtype /Type3 /CharProcs << /a 6 0 R >> >>".utf8), stream(bareInline)])))
        for alias in ["A", "Z", "Alias", "Private"] {
            let font = Data("<< /Subtype /Type3 /\(alias) 6 0 R /CharProcs 6 0 R >>".utf8)
            XCTAssertThrowsError(try reserve(pagePDF(resources: "<< /Font << /F 5 0 R >> >>", extra: [font, Data("<< /a 7 0 R >>".utf8), stream(bareInline)])), alias)
        }

        let compressed = try compressedPixels(count: 4096 * 4096 * 3)
        var repeated = Data()
        for _ in 0 ..< 4 { repeated += Data("BI /W 4096 /H 4096 /CS /RGB /BPC 8 /F /Fl ID ".utf8) + compressed + Data("\nEI\n".utf8) }
        XCTAssertThrowsError(try reserve(pagePDF(resources: "<< >>", content: repeated)))
    }

    func testFaxGeometryHiddenCodecsCyclicResourcesAndStreamLengthAccounting() throws {
        let smallImage = stream(Data([0, 0, 0]), dictionary: "/Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceRGB")
        let cyclic = pagePDF(resources: "5 0 R", extra: [Data("<< /Cycle 5 0 R /XObject << /A 6 0 R /B 6 0 R >> >>".utf8), smallImage])
        let cyclicWS = ImageDecodeWorkingSet()
        try reserve(cyclic, workingSet: cyclicWS)
        XCTAssertEqual(cyclicWS.bytes, 8 + cyclic.count * 7)

        let data256 = try imagePDF(width: 256, height: 256)
        let measurement = ImageDecodeWorkingSet()
        try reserve(data256, workingSet: measurement)
        let budget = ImageDecodeOutputBudget(maximumBytes: measurement.bytes * 2 - 1)
        var first: ImageDecodeWorkingSet? = ImageDecodeWorkingSet(budget: budget)
        try reserve(data256, workingSet: XCTUnwrap(first))
        XCTAssertThrowsError(try reserve(data256, workingSet: ImageDecodeWorkingSet(budget: budget))) {
            guard case ImageDecodeWorkingSet.Failure.busy = $0 else { return XCTFail("Expected busy") }
        }
        first = nil
        XCTAssertNoThrow(try reserve(data256, workingSet: ImageDecodeWorkingSet(budget: budget)))

        for params in ["", "/DecodeParms << /Columns 65536 /Rows 65536 >>", "/DecodeParms << /Columns 64 /Rows 0 >>", "/DecodeParms << /Columns 64 /Rows 64 >>", "/DecodeParms << /Columns 64 /Rows 64 /EndOfBlock true >>"] {
            let fax = stream(Data([0]), dictionary: "/Subtype /Image /Width 64 /Height 64 /BitsPerComponent 1 /ColorSpace /DeviceGray /Filter /CCITTFaxDecode \(params)")
            XCTAssertThrowsError(try reserve(pagePDF(resources: "<< /XObject << /Im 5 0 R >> >>", extra: [fax])), params)
        }
        for filter in ["DCTDecode", "JPXDecode"] {
            XCTAssertThrowsError(try reserve(pagePDF(resources: "<< /Stored 5 0 R >>", extra: [stream(Data([0]), dictionary: "/Filter /\(filter)")])), filter)
        }

        let compressed = try compressedPixels(count: 65536)
        let repairedObj = Data("<< /Length 1 /Filter /FlateDecode >>\nstream\n".utf8) + compressed + Data("\nendstream".utf8)
        let repairedPDF = pagePDF(resources: "<< /Stored 5 0 R >>", extra: [repairedObj])
        let repairedWS = ImageDecodeWorkingSet()
        try reserve(repairedPDF, workingSet: repairedWS)
        XCTAssertGreaterThanOrEqual(repairedWS.bytes, repairedPDF.count * 1032 * 2)

        let flate = stream(compressed, dictionary: "/Filter /FlateDecode")
        let plain = pagePDF(resources: "<< /Stored 5 0 R >>", extra: [flate])
        let exact = ImageDecodeWorkingSet()
        try reserve(plain, workingSet: exact)
        XCTAssertLessThan(exact.bytes, plain.count * 1032)
        XCTAssertGreaterThanOrEqual(exact.bytes, compressed.count * 1032 * 2)
        let objStm = pagePDF(resources: "<< /Stored 5 0 R /Marker 6 0 R >>", extra: [flate, Data("<< /Type /ObjStm >>".utf8)])
        let conservative = ImageDecodeWorkingSet()
        try reserve(objStm, workingSet: conservative)
        XCTAssertGreaterThanOrEqual(conservative.bytes, objStm.count * 1032 * 2)
    }

    func testPDFPaddingUncompressedResourcesJPEGHeadersVectorTextAndBombRejection() throws {
        let original = try imagePDF(width: 256, height: 256)
        for size in [original.count, 240 * 1024, 256 * 1024, 4 * 1024 * 1024] {
            var data = original
            if size > original.count { data.append(Data(repeating: 32, count: size - original.count)) }
            let output = try XCTUnwrap(ImageDecodeEngine.decode(data, options: ImageDecodeOptions(maxPixelSize: 64)), "PDF size: \(size)")
            let image = try XCTUnwrap(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: output.2)?.image)
            XCTAssertEqual(image.width, 64); XCTAssertEqual(image.height, 64)
            XCTAssertEqual(Array((try XCTUnwrap(image.dataProvider?.data) as Data).prefix(4)), [0, 0, 0, 255])
        }

        let stored = stream(Data(repeating: 32, count: 256 * 1024))
        let flateImg = stream(try compressedPixels(count: 256 * 256 * 3), dictionary: "/Type /XObject /Subtype /Image /Width 256 /Height 256 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode")
        let withStored = pagePDF(resources: "<< /Stored 5 0 R /XObject << /Im 6 0 R >> >>", content: Data("q 64 0 0 64 0 0 cm /Im Do Q".utf8), extra: [stored, flateImg])
        let storedOut = try XCTUnwrap(ImageDecodeEngine.decode(withStored, options: ImageDecodeOptions(maxPixelSize: 64)))
        XCTAssertEqual(Array((try XCTUnwrap(ImageDecodeResult(surface: storedOut.0, pixels: storedOut.1, metadata: storedOut.2)?.image?.dataProvider?.data) as Data).prefix(4)), [0, 0, 0, 255])

        let encodedJPEG = try makeEncodedImage("public.jpeg", width: 256, height: 256, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue, red: 0.8, green: 0.2, blue: 0.1)
        for dimension in [16, 256] {
            let image = stream(encodedJPEG, dictionary: "/Subtype /Image /Width \(dimension) /Height \(dimension) /BitsPerComponent 8 /ColorSpace /DeviceRGB /Filter /DCTDecode")
            let data = pagePDF(resources: "<< /XObject << /Im 5 0 R >> >>", content: Data("q 64 0 0 64 0 0 cm /Im Do Q".utf8), extra: [image])
            let ws = ImageDecodeWorkingSet()
            try reserve(data, workingSet: ws)
            XCTAssertGreaterThanOrEqual(ws.bytes, 256 * 256 * 8)
            XCTAssertNotNil(ImageDecodeEngine.decode(data, options: ImageDecodeOptions(maxPixelSize: 64)))
        }

        let vector = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 120, height: 48)
        let context = try XCTUnwrap(CGContext(consumer: XCTUnwrap(CGDataConsumer(data: vector)), mediaBox: &box, nil))
        context.beginPDFPage(nil)
        context.textPosition = CGPoint(x: 4, y: 16)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "PDF text", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 18, nil)])), context)
        context.endPDFPage(); context.closePDF()
        let vecOut = try XCTUnwrap(ImageDecodeEngine.decode(vector as Data, options: ImageDecodeOptions(maxPixelSize: 128)))
        let vecImg = try XCTUnwrap(ImageDecodeResult(surface: vecOut.0, pixels: vecOut.1, metadata: vecOut.2)?.image)
        let vecPixels = try XCTUnwrap(vecImg.dataProvider?.data) as Data
        XCTAssertEqual(vecImg.width, 120)
        XCTAssertTrue(stride(from: 3, to: vecPixels.count, by: 4).contains { vecPixels[$0] != 0 })

        let bomb = try imagePDF(width: 8192, height: 8192)
        XCTAssertLessThan(bomb.count, 256 * 1024)
        let bombDoc = try XCTUnwrap(CGPDFDocument(try XCTUnwrap(CGDataProvider(data: bomb as CFData))))
        XCTAssertEqual(bombDoc.page(at: 1)?.getBoxRect(.mediaBox), CGRect(x: 0, y: 0, width: 64, height: 64))
        XCTAssertNil(ImageDecodeEngine.decode(bomb, options: ImageDecodeOptions(maxPixelSize: 64)))
    }
}
