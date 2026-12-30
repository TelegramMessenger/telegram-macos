import CoreGraphics
import CoreText
import Foundation
import XCTest
import zlib
import ImageDecodeCore
import PlatformImageMac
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

    private func document(objects: [Data], lastObjectAliases: Int = 0) -> Data {
        var data = Data("%PDF-1.4\n".utf8), offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(data.count)
            data.append(Data("\(index + 1) 0 obj\n".utf8) + object + Data("\nendobj\n".utf8))
        }
        if let last = offsets.last { offsets += Array(repeating: last, count: lastObjectAliases) }
        let xref = data.count
        data.append(Data("xref\n0 \(offsets.count + 1)\n0000000000 65535 f \n".utf8))
        for offset in offsets { data.append(Data(String(format: "%010d 00000 n \n", offset).utf8)) }
        data.append(Data("trailer\n<< /Size \(offsets.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n".utf8))
        return data
    }

    private func stream(_ data: Data, dictionary: String = "") -> Data {
        Data("<< /Length \(data.count) \(dictionary) >>\nstream\n".utf8) + data + Data("\nendstream".utf8)
    }

    private func pagePDF(resources: String, content: Data = Data(), extra: [Data] = [], pageEntries: String = "", contentEntries: String = "", contents: String = "4 0 R", pagesEntries: String = "") -> Data {
        document(objects: [
            Data("<< /Type /Catalog /Pages 2 0 R >>".utf8),
            Data("<< /Type /Pages /Kids [3 0 R] /Count 1 \(pagesEntries) >>".utf8),
            Data("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 64 64] /Resources \(resources) /Contents \(contents) \(pageEntries) >>".utf8),
            stream(content, dictionary: contentEntries)
        ] + extra)
    }

    private func imagePDF(width: Int, height: Int) throws -> Data {
        pagePDF(resources: "<< /XObject << /Im 5 0 R >> >>", content: Data("q 64 0 0 64 0 0 cm /Im Do Q".utf8), extra: [
            stream(try compressedPixels(count: width * height * 3), dictionary: "/Type /XObject /Subtype /Image /Width \(width) /Height \(height) /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode")
        ])
    }

    @discardableResult private func reserve(_ data: Data, workingSet: ImageDecodeWorkingSet = ImageDecodeWorkingSet()) throws -> Int {
        let pdf = try XCTUnwrap(CGPDFDocument(try XCTUnwrap(CGDataProvider(data: data as CFData))))
        try ImageDecodePDFResources(data: data, workingSet: workingSet).reserve(page: XCTUnwrap(pdf.page(at: 1)))
        return workingSet.bytes
    }

    func testNativePDFNameHelpersStayInsideTheirObjects() throws {
        let data = pagePDF(resources: "<< /Kind /Ima#20ge /Filters [/FlateDecode /DCTDecode] /Label (ab) /Empty () /Count 3 >>")
        let document = try XCTUnwrap(CGPDFDocument(try XCTUnwrap(CGDataProvider(data: data as CFData))))
        defer { withExtendedLifetime(document) {} }
        var resources: CGPDFDictionaryRef?
        XCTAssertTrue(CGPDFDictionaryGetDictionary(try XCTUnwrap(document.page(at: 1)?.dictionary), "Resources", &resources))
        let dictionary = try XCTUnwrap(resources)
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

    func testImageHeaderTextLimitsArrayNesting() throws {
        let data = pagePDF(resources: "<< >>", pageEntries: "/Within [[[[/RGB]]]] /Beyond [[[[[/RGB]]]]]")
        let pdf = try XCTUnwrap(CGPDFDocument(try XCTUnwrap(CGDataProvider(data: data as CFData))))
        let page = try XCTUnwrap(pdf.page(at: 1)?.dictionary)
        let resources = try ImageDecodePDFResources(data: data, workingSet: ImageDecodeWorkingSet())
        let reader = ImageDecodePDFPageReader()
        try withExtendedLifetime(pdf) {
            XCTAssertEqual(try resources.text(reader.value(page, "Within")), ["/RGB"])
            XCTAssertThrowsError(try resources.text(reader.value(page, "Beyond"))) {
                guard case ImageDecodeWorkingSet.Failure.limit = $0 else { return XCTFail("Expected the depth limit") }
            }
        }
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

        let picture = "BI /W 1 /H 1 /CS /G /BPC 8 ID a EI", small = Data(picture.utf8), box = "/BBox [0 0 64 64]"
        let marked = "/Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceGray"
        let executed: [(Data) -> Data] = [
            { self.pagePDF(resources: "<< >>", content: $0, contentEntries: marked) },
            { self.pagePDF(resources: "<< /Pattern << /P 5 0 R >> >>", extra: [self.stream($0, dictionary: "\(marked) /PatternType 1 \(box)")]) },
            { self.pagePDF(resources: "<< /Font << /F << /Subtype /Type3 /CharProcs << /a 5 0 R >> >> >> >>", extra: [self.stream($0, dictionary: marked)]) },
            { self.pagePDF(resources: "<< /ExtGState << /E << /SMask << /S /Luminosity /G 5 0 R >> >> >> >>", extra: [self.stream($0, dictionary: box)]) },
            { self.pagePDF(resources: "<< /ExtGState << /E << /SMask << /S /Alpha /G 5 0 R >> >> >> >>", extra: [self.stream($0, dictionary: "\(marked) \(box)")]) }
        ]
        for (index, page) in executed.enumerated() {
            XCTAssertNoThrow(try reserve(page(small)), "\(index)")
            XCTAssertThrowsError(try reserve(page(bareInline)), "\(index)")
        }
        let spaces = "<< /ColorSpace << /X /DeviceGray >> >>", named = "BI /W 20 /H 1 /CS /X /BPC 8 ID 01234567890123456789 EI", large = String(decoding: bareInline, as: UTF8.self)
        XCTAssertThrowsError(try reserve(pagePDF(resources: spaces, content: Data("\(named) \(large)".utf8))))
        for (entries, after, fits) in [("/Resources \(spaces)", picture, true), ("/Resources \(spaces)", large, false), ("", picture, false)] {
            let form = stream(Data("\(named) \(after)".utf8), dictionary: "/Subtype /Form \(box) \(entries)")
            XCTAssertEqual((try? reserve(pagePDF(resources: "<< /XObject << /F 5 0 R >> >>", extra: [form]))) != nil, fits, entries)
        }
        let glyph = "/Font << /F << /Subtype /Type3 /CharProcs << /a 4 0 R /b 5 0 R >> >> >>", group = "/ExtGState << /E << /SMask << /S /Alpha /G 4 0 R >> >> >>", own = "/Resources \(spaces)"
        for (resources, pageStream, other, fits) in [("", "", "", true), ("", own, "", true), (glyph, "", "", false), (group, "", own, false), ("", "/Subtype /Form \(box)", "", false), ("", "/PatternType 1 \(box)", "", false)] {
            let page = pagePDF(resources: "<< /ColorSpace << /X /DeviceGray >> \(resources) >>", content: Data("\(named) \(picture)".utf8), extra: [stream(Data(), dictionary: other)], contentEntries: pageStream)
            XCTAssertEqual((try? reserve(page)) != nil, fits, resources + pageStream)
        }
        for (space, fits) in [("/CS /X", false), ("/CS /G", true), ("/CS /G#201", false), ("/CS /I", false), ("/ColorSpace /I /CS /G", false), ("/CS [/I /X 1 <0001>]", false), ("/CS [/I /RGB 1 <000000ffffff>]", true)] {
            let content = Data("BI /W 1 /H 1 \(space) /BPC 8 ID a EI".utf8)
            XCTAssertEqual((try? reserve(pagePDF(resources: "<< \(glyph) >>", extra: [stream(content, dictionary: own)]))) != nil, fits, space)
        }
        for (pages, fits) in [(picture, true), (large, false)] {
            let form = stream(Data(pages.utf8), dictionary: "/Subtype /Form \(box)")
            for resources in ["<< >>", "<< /XObject << /Other 4 0 R >> >>"] {
                XCTAssertEqual((try? reserve(pagePDF(resources: resources, content: Data("/F Do".utf8), extra: [form], pagesEntries: "/Resources << /XObject << /F 5 0 R >> >>"))) != nil, fits, resources)
            }
        }
        XCTAssertNoThrow(try reserve(pagePDF(resources: "<< >>", content: Data("\(named) \(picture)".utf8), pagesEntries: own)))
        let wide = "BI /W 60 /H 1 /CS /G /BPC 8 ID \(String(repeating: "a", count: 60)) EI", padding = String(repeating: " ", count: 200)
        let shifted = ["\(picture) BI /W 60 /H 1 /CS /RGB /BPC 8", "\(wide) \(wide) \(padding) BI /W 60 /H 1 /CS /G /BPC 8", "BI /W 60 /H 1 /CS /RGB /BPC 8 ID \(String(repeating: "b", count: 60)) EI \(wide) \(padding)"]
        XCTAssertThrowsError(try reserve(pagePDF(resources: "<< >>", extra: shifted.map { stream(Data($0.utf8)) }, contents: "[5 0 R 6 0 R 7 0 R]")))
        for (first, second, fits) in [("1 0 0", "rg \(picture)", true), (picture, "q \(picture) Q", true), ("BI /W 2 /H 1 /CS /G /BPC 8", picture, false), ("BI /F /Fl", picture, false), ("\(named) \(picture)", "\(named) \(picture)", true), ("\(named) \(large)", picture, false)] {
            let page = pagePDF(resources: spaces, extra: [first, second].map { stream(Data($0.utf8)) }, contents: "[5 0 R 6 0 R]")
            XCTAssertEqual((try? reserve(page)) != nil, fits, first)
        }
        XCTAssertNoThrow(try reserve(pagePDF(resources: "<< /XObject << /S 5 0 R /G 5 0 R >> >>", extra: [stream(bareInline, dictionary: marked)])))

        let compressed = try compressedPixels(count: 4096 * 4096 * 3)
        var repeated = Data()
        for _ in 0 ..< 4 { repeated += Data("BI /W 4096 /H 4096 /CS /RGB /BPC 8 /F /Fl ID ".utf8) + compressed + Data("\nEI\n".utf8) }
        XCTAssertThrowsError(try reserve(pagePDF(resources: "<< >>", content: repeated)))
    }

    func testFaxGeometryHiddenCodecsCyclicResourcesAndStreamLengthAccounting() throws {
        let smallImage = stream(Data([0, 0, 0]), dictionary: "/Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceRGB")
        let cyclic = pagePDF(resources: "5 0 R", extra: [Data("<< /Cycle 5 0 R /XObject << /A 6 0 R /B 6 0 R >> >>".utf8), smallImage])
        XCTAssertEqual(try reserve(cyclic), 8 + cyclic.count * 3 + 3 * 2)

        let data256 = try imagePDF(width: 256, height: 256)
        let budget = try ImageDecodeOutputBudget(maximumBytes: reserve(data256) * 2 - 1)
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

        XCTAssertThrowsError(try reserve(pagePDF(resources: "<< /Stored 5 0 R >>", extra: [stream(Data([0]), dictionary: "/Filter 9 0 R")])))
        XCTAssertNoThrow(try reserve(pagePDF(resources: "<< /Stored 5 0 R >>", extra: [stream(Data([0]), dictionary: "/DecodeParms 9 0 R /Filter /ASCIIHexDecode")])))

        let compressed = try compressedPixels(count: 65536)
        let repairedObj = Data("<< /Length 1 /Filter /FlateDecode >>\nstream\n".utf8) + compressed + Data("\nendstream".utf8)
        let repairedPDF = pagePDF(resources: "<< /Stored 5 0 R >>", extra: [repairedObj])
        XCTAssertGreaterThanOrEqual(try reserve(repairedPDF), repairedPDF.count * 1032 * 2)

        let flate = stream(compressed, dictionary: "/Filter /FlateDecode")
        let plain = pagePDF(resources: "<< /Stored 5 0 R >>", extra: [flate])
        XCTAssertEqual(try reserve(plain), plain.count * 3 + 65536 * 2)
        let marked = pagePDF(resources: "<< /Stored 5 0 R /Marker 6 0 R >>", extra: [flate, Data("<< /Type /ObjStm >>".utf8)])
        XCTAssertEqual(try reserve(marked), marked.count * 3 + 65536 * 2)

        let trailing = pagePDF(resources: "<< /Stored 5 0 R >>", extra: [stream(compressed + Data(repeating: 0, count: 10), dictionary: "/Filter /FlateDecode")])
        XCTAssertEqual(try reserve(trailing), trailing.count * 3 + (65536 + 10 * 1032) * 2)

        let hiddenHeader = pagePDF(resources: "<< /Stored 5 0 R >>", extra: [Data("<< /Length \(compressed.count) /Filter /FlateDecode >>\nstream%c\n".utf8) + compressed + Data("\nendstream".utf8)])
        XCTAssertThrowsError(try reserve(hiddenHeader))
    }

    func testPDFPaddingUncompressedResourcesJPEGHeadersVectorTextAndBombRejection() throws {
        let original = try imagePDF(width: 256, height: 256)
        for size in [original.count, 240 * 1024, 256 * 1024, 4 * 1024 * 1024] {
            var data = original
            if size > original.count { data.append(Data(repeating: 32, count: size - original.count)) }
            let output = try XCTUnwrap(ImageDecodeEngine.reply(data, options: ImageDecodeOptions(maxPixelSize: 64)), "PDF size: \(size)")
            let image = try XCTUnwrap(ImageDecodeResult(output)?.image)
            XCTAssertEqual(image.width, 64); XCTAssertEqual(image.height, 64)
            XCTAssertEqual(Array((try XCTUnwrap(image.dataProvider?.data) as Data).prefix(4)), [0, 0, 0, 255])
        }

        let stored = stream(Data(repeating: 32, count: 256 * 1024))
        let flateImg = stream(try compressedPixels(count: 256 * 256 * 3), dictionary: "/Type /XObject /Subtype /Image /Width 256 /Height 256 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode")
        let withStored = pagePDF(resources: "<< /Stored 5 0 R /XObject << /Im 6 0 R >> >>", content: Data("q 64 0 0 64 0 0 cm /Im Do Q".utf8), extra: [stored, flateImg])
        let storedOut = try XCTUnwrap(ImageDecodeEngine.reply(withStored, options: ImageDecodeOptions(maxPixelSize: 64)))
        XCTAssertEqual(Array((try XCTUnwrap(ImageDecodeResult(storedOut)?.image?.dataProvider?.data) as Data).prefix(4)), [0, 0, 0, 255])

        let encodedJPEG = try makeEncodedImage("public.jpeg", width: 256, height: 256, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue, red: 0.8, green: 0.2, blue: 0.1)
        for dimension in [16, 256] {
            let image = stream(encodedJPEG, dictionary: "/Subtype /Image /Width \(dimension) /Height \(dimension) /BitsPerComponent 8 /ColorSpace /DeviceRGB /Filter /DCTDecode")
            let data = pagePDF(resources: "<< /XObject << /Im 5 0 R >> >>", content: Data("q 64 0 0 64 0 0 cm /Im Do Q".utf8), extra: [image])
            XCTAssertGreaterThanOrEqual(try reserve(data), 256 * 256 * 8)
            XCTAssertNotNil(ImageDecodeEngine.reply(data, options: ImageDecodeOptions(maxPixelSize: 64)))
        }

        let vector = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 120, height: 48)
        let context = try XCTUnwrap(CGContext(consumer: XCTUnwrap(CGDataConsumer(data: vector)), mediaBox: &box, nil))
        context.beginPDFPage(nil)
        context.textPosition = CGPoint(x: 4, y: 16)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "PDF text", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 18, nil)])), context)
        context.endPDFPage(); context.closePDF()
        let vecOut = try XCTUnwrap(ImageDecodeEngine.reply(vector as Data, options: ImageDecodeOptions(maxPixelSize: 128)))
        let vecImg = try XCTUnwrap(ImageDecodeResult(vecOut)?.image)
        let vecPixels = try XCTUnwrap(vecImg.dataProvider?.data) as Data
        XCTAssertEqual(vecImg.width, 120)
        XCTAssertTrue(stride(from: 3, to: vecPixels.count, by: 4).contains { vecPixels[$0] != 0 })

        let bomb = try imagePDF(width: 8192, height: 8192)
        XCTAssertLessThan(bomb.count, 256 * 1024)
        let bombDoc = try XCTUnwrap(CGPDFDocument(try XCTUnwrap(CGDataProvider(data: bomb as CFData))))
        XCTAssertEqual(bombDoc.page(at: 1)?.getBoxRect(.mediaBox), CGRect(x: 0, y: 0, width: 64, height: 64))
        XCTAssertNil(ImageDecodeEngine.reply(bomb, options: ImageDecodeOptions(maxPixelSize: 64)))
    }

    private func noise(_ count: Int, seed: UInt32) -> Data {
        var state = seed
        return Data((0 ..< count).map { _ in
            state = state &* 1664525 &+ 1013904223
            return UInt8(truncatingIfNeeded: state >> 24)
        })
    }

    private func storedFlate(_ data: Data) -> Data {
        var output = [UInt8](repeating: 0, count: data.count + data.count / 1000 + 64), count = uLongf(output.count)
        XCTAssertEqual(compress2(&output, &count, [UInt8](data), uLong(data.count), 0), Z_OK)
        return Data(output.prefix(Int(count)))
    }

    private func prefixed(_ prefix: Data, _ compressed: Data) -> Data {
        Data([0x78, 0x01, 0, UInt8(prefix.count), 0, UInt8(255 - prefix.count), 255]) + prefix + compressed.dropFirst(2)
    }

    private func storedStreams(_ streams: [Data]) -> Data {
        pagePDF(resources: "<< " + streams.indices.map { "/S\($0) \($0 + 5) 0 R" }.joined(separator: " ") + " >>", extra: streams)
    }

    private func objectStreamPDF(pageStreams: [Data], objectStream: Data? = nil, dictionary: String = "/Filter /FlateDecode") -> Data {
        let page = "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 64 64] /Resources << " + pageStreams.indices.map { "/S\($0) \($0 + 5) 0 R" }.joined(separator: " ") + " >> >>"
        let packed = objectStream ?? storedFlate(Data("3 0 \(page)".utf8))
        let objects: [Data?] = [
            Data("<< /Type /Catalog /Pages 2 0 R >>".utf8),
            Data("<< /Type /Pages /Kids [3 0 R] /Count 1 >>".utf8),
            nil,
            stream(packed, dictionary: "/Type /ObjStm /N 1 /First 4 \(dictionary)")
        ] + pageStreams
        var data = Data("%PDF-1.5\n".utf8), entries: [[Int]] = [[0, 0, 0]]
        for (index, object) in objects.enumerated() {
            entries.append(object == nil ? [2, 4, 0] : [1, data.count, 0])
            if let object = object { data.append(Data("\(index + 1) 0 obj\n".utf8) + object + Data("\nendobj\n".utf8)) }
        }
        let start = data.count
        entries.append([1, start, 0])
        let table = Data(entries.flatMap { [$0[0], $0[1] >> 24, $0[1] >> 16, $0[1] >> 8, $0[1], $0[2]].map { UInt8(truncatingIfNeeded: $0) } })
        data.append(Data("\(entries.count - 1) 0 obj\n".utf8))
        data.append(stream(storedFlate(table), dictionary: "/Type /XRef /W [1 4 1] /Size \(entries.count) /Root 1 0 R /Filter /FlateDecode"))
        data.append(Data("\nendobj\nstartxref\n\(start)\n%%EOF\n".utf8))
        return data
    }

    func testOrdinaryDocumentsWithManyStreamsTokensInsideBodiesAndObjectStreamsAreAdmitted() throws {
        let filler = (0 ..< 10).map { stream(storedFlate(noise(40_000, seed: $0)), dictionary: "/Filter /FlateDecode") }
        for token in ["/~}", "/FilteX ", "/ObjStm ", "/XRef ", "/Encrypt ", "live stream ", "\nstream of text"] {
            let marked = stream(storedFlate(noise(500, seed: 99) + Data(token.utf8) + noise(500, seed: 98)), dictionary: "/Filter /FlateDecode")
            let data = storedStreams(filler + [marked])
            XCTAssertGreaterThan(data.count, 254 * 1024)
            XCTAssertNoThrow(try reserve(data), token)
            XCTAssertNotNil(ImageDecodeEngine.reply(data, options: ImageDecodeOptions(maxPixelSize: 64)), token)
        }
        let packed = objectStreamPDF(pageStreams: filler)
        XCTAssertGreaterThan(packed.count, 254 * 1024)
        XCTAssertNoThrow(try reserve(packed))
        XCTAssertNotNil(ImageDecodeEngine.reply(packed, options: ImageDecodeOptions(maxPixelSize: 64)))
        XCTAssertNoThrow(try reserve(storedStreams((0 ..< 6).map { stream(noise(60_000, seed: $0)) })))
    }

    func testObjectStreamBombsAreRejectedBeforeCoreGraphicsExpandsThem() throws {
        let page = Data("3 0 << /Type /Page /Parent 2 0 R /MediaBox [0 0 64 64] /Resources << >> >>".utf8)
        let small = objectStreamPDF(pageStreams: [], objectStream: prefixed(page, try compressedPixels(count: 1024)))
        XCTAssertNotNil(ImageDecodeEngine.reply(small, options: ImageDecodeOptions(maxPixelSize: 64)))
        var disguised = small
        disguised.replaceSubrange(try XCTUnwrap(small.range(of: Data("\nstream\n".utf8))), with: Data("stream(\n".utf8))
        XCTAssertNil(ImageDecodeEngine.reply(disguised, options: ImageDecodeOptions(maxPixelSize: 64)))
        let bomb = prefixed(page, try compressedPixels(count: 300 * 1024 * 1024))
        let documents = [
            objectStreamPDF(pageStreams: [], objectStream: bomb),
            objectStreamPDF(pageStreams: [], objectStream: bomb, dictionary: "/Fi#6cter /FlateDecode"),
            objectStreamPDF(pageStreams: [], objectStream: bomb, dictionary: "/Filter 2 0 R /Filter /FlateDecode"),
            objectStreamPDF(pageStreams: [], objectStream: Data([0x78, 0x9c, 7]) + bomb)
        ]
        for (index, data) in documents.enumerated() {
            let start = Date()
            XCTAssertNil(ImageDecodeEngine.reply(data, options: ImageDecodeOptions(maxPixelSize: 64)), "\(index)")
            XCTAssertLessThan(Date().timeIntervalSince(start), 5, "\(index)")
        }
    }

    func testObjectStreamsAreChargedForTheObjectsCoreGraphicsBuildsFromThem() throws {
        let page = "3 0 << /Type /Page /Parent 2 0 R /MediaBox [0 0 64 64] /Resources << >> /Text (\(String(repeating: "a", count: 3 * 1024 * 1024))) >>"
        let documents = [
            objectStreamPDF(pageStreams: [], objectStream: storedFlate(Data(page.utf8))),
            objectStreamPDF(pageStreams: [], dictionary: "/Filter /FlateDecode /DecodeParms << /Predictor 1 /Columns 2000000000 >>"),
            objectStreamPDF(pageStreams: [], dictionary: "/Filter /FlateDecode /DP << /Predictor 1 /Colu#6dns 2000000000 >>")
        ]
        for (index, data) in documents.enumerated() {
            XCTAssertNil(ImageDecodeEngine.reply(data, options: ImageDecodeOptions(maxPixelSize: 64)), "\(index)")
        }
        XCTAssertNotNil(ImageDecodeEngine.reply(objectStreamPDF(pageStreams: [], dictionary: "/Filter /FlateDecode /DecodeParms << /Predictor 1 /Columns 5 >>"), options: ImageDecodeOptions(maxPixelSize: 64)))
    }

    func testNestedObjectStreamsCannotInflateTheSameTailRepeatedly() throws {
        let tail = try compressedPixels(count: 200 * 1024 * 1024).dropFirst(2).dropLast(20) + Data(repeating: 255, count: 20)
        var nested = Data()
        for index in 0 ..< 200 {
            nested = Data(" endstream \(index) 0 obj<</W 1/Length 1/Filter/Fl>>stream\n".utf8) + Data([0x78, 0x01, 0, UInt8(nested.count & 255), UInt8(nested.count >> 8), UInt8(~nested.count & 255), UInt8((~nested.count >> 8) & 255)]) + nested
        }
        let start = Date()
        XCTAssertNil(ImageDecodeEngine.reply(pagePDF(resources: "<< >>", content: nested + tail), options: ImageDecodeOptions(maxPixelSize: 64)))
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
    }

    func testStreamBombsAreRejectedHoweverTheyAreSplitSharedChainedOrDisguised() throws {
        let flate = "/Filter /FlateDecode"
        let bomb = try compressedPixels(count: 300 * 1024 * 1024)
        let part = try compressedPixels(count: 40 * 1024 * 1024)
        let twice = storedFlate(bomb)
        let decoy = Data("\nendstream\nendobj\n90 0 obj\n<< /Filter /A >>\nstream\n".utf8)
        let disguised = prefixed(decoy, bomb)
        let sharedCount = 12
        let shared = document(objects: [
            Data("<< /Type /Catalog /Pages 2 0 R >>".utf8), Data("<< /Type /Pages /Kids [3 0 R] /Count 1 >>".utf8),
            Data(("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 64 64] /Resources << " + (0 ..< sharedCount).map { "/S\($0) \($0 + 4) 0 R" }.joined(separator: " ") + " >> >>").utf8),
            stream(part, dictionary: flate)
        ], lastObjectAliases: sharedCount - 1)
        let documents: [(String, Data)] = [
            ("single", storedStreams([stream(bomb, dictionary: flate)])),
            ("split", storedStreams((0 ..< 8).map { _ in stream(part, dictionary: flate) })),
            ("chained", storedStreams([stream(twice, dictionary: "/Filter [/FlateDecode /FlateDecode]")])),
            ("disguised", storedStreams([stream(disguised, dictionary: flate)])),
            ("shared", shared)
        ]
        for (label, data) in documents {
            let start = Date()
            XCTAssertThrowsError(try reserve(data), label)
            XCTAssertNil(ImageDecodeEngine.reply(data, options: ImageDecodeOptions(maxPixelSize: 64)), label)
            XCTAssertLessThan(Date().timeIntervalSince(start), 5, label)
        }
    }

    func testTruncatedAndCorruptDocumentsFinishQuickly() throws {
        let body = try compressedPixels(count: 200_000)
        let packed = objectStreamPDF(pageStreams: [stream(body, dictionary: "/Filter /FlateDecode")])
        let start = Date()
        for original in [packed, try imagePDF(width: 64, height: 64)] {
            for seed in 0 ..< 200 {
                var data = original
                for byte in noise(3, seed: UInt32(seed)).enumerated() {
                    data[(Int(byte.element) * 977 + seed * 131 + byte.offset * 53) % data.count] ^= UInt8(truncatingIfNeeded: seed + 1)
                }
                _ = ImageDecodeEngine.reply(data, options: ImageDecodeOptions(maxPixelSize: 64))
                _ = ImageDecodeEngine.reply(original.prefix(original.count * seed / 200), options: ImageDecodeOptions(maxPixelSize: 64))
            }
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 30)

        for unit in ["#41", " stream ", "\nstream ", "1 0 obj<</Filter/A>>stream\n", "1 0 obj<</W 1/Filter/Fl>>stream\n", "(", "["] {
            let repeated = String(repeating: unit, count: 3 * 1024 * 1024 / unit.utf8.count)
            let started = Date()
            _ = ImageDecodeEngine.reply(pagePDF(resources: "<< >>", content: Data("1 0 obj<</A\(repeated)>>stream\n".utf8)), options: ImageDecodeOptions(maxPixelSize: 64))
            XCTAssertLessThan(Date().timeIntervalSince(started), 5, unit)
        }
    }

    func testMeasuredInflateSizeCoversWhatCoreGraphicsDecodes() throws {
        let original = try compressedPixels(count: 200_000) + noise(64, seed: 7)
        for seed in 0 ..< 400 {
            var body = original
            if seed > 0 { body[(seed * 37) % body.count] ^= UInt8(truncatingIfNeeded: seed) }
            if seed % 3 == 0 { body = body.prefix(body.count - seed % body.count) }
            guard !body.isEmpty else { continue }
            let document = try XCTUnwrap(CGPDFDocument(try XCTUnwrap(CGDataProvider(data: pagePDF(resources: "<< /S 5 0 R >>", extra: [stream(body, dictionary: "/Filter /FlateDecode")]) as CFData))))
            var resources: CGPDFDictionaryRef?, value: CGPDFStreamRef?, format = CGPDFDataFormat.raw
            XCTAssertTrue(CGPDFDictionaryGetDictionary(try XCTUnwrap(document.page(at: 1)?.dictionary), "Resources", &resources))
            XCTAssertTrue(CGPDFDictionaryGetStream(try XCTUnwrap(resources), "S", &value))
            let decoded = CGPDFStreamCopyData(try XCTUnwrap(value), &format).map(CFDataGetLength) ?? 0
            var length = 0, consumed = 0
            let measured = ImageDecodeFlateMeasure(Data(body) as CFData, 0, 1 << 28, &length, &consumed)
            XCTAssertGreaterThanOrEqual(measured ? length : body.count * 1032, decoded, "\(seed)")
            XCTAssertLessThanOrEqual(consumed, body.count)
        }
        var length = 0, consumed = 0
        XCTAssertTrue(ImageDecodeFlateMeasure(try compressedPixels(count: 10_000_000) as CFData, 0, 1000, &length, &consumed))
        XCTAssertLessThanOrEqual(length, 1000 + 32768)
        XCTAssertFalse(ImageDecodeFlateMeasure(Data([1, 2]) as CFData, 3, 1000, &length, &consumed))
    }
}
