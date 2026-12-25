import DocumentPDF
import Foundation
import Svg
import XCTest

final class PDFDocumentTests: XCTestCase {
    private struct Blocks: SvgFont {
        let isItalic = false, ascent: Float = 1, descent: Float = 0, xHeight: Float = 0.5
        func glyph(for scalar: Unicode.Scalar) -> Int? { scalar == " " ? nil : Int(scalar.value) }
        func advance(of _: Int) -> Float { 1 }
        func kerning(_: Int, _: Int) -> Float { 0 }
        func outline(of _: Int) -> [[SIMD2<Float>]] { [[SIMD2(0, 0), SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(1, 1), SIMD2(1, 1), SIMD2(0, 1), SIMD2(0, 1)]] }
    }

    private static let white: [UInt8] = [255, 255, 255, 255], red: [UInt8] = [255, 0, 0, 255], green: [UInt8] = [0, 255, 0, 255], blue: [UInt8] = [0, 0, 255, 255], black: [UInt8] = [0, 0, 0, 255]

    private func file(_ content: String, resources: String = "", page: String = "", _ objects: [(String, [UInt8]?)] = [], width: Int = 40, height: Int = 20) -> Data {
        var data = Data("%PDF-1.7\n".utf8), places: [Int] = []
        func add(_ text: String, _ stream: [UInt8]? = nil) {
            places.append(data.count)
            data += Data("\(places.count) 0 obj\n\(stream.map { text.dropLast(2) + "/Length \($0.count)>>" } ?? text)\n".utf8)
            if let stream { data += Data("stream\n".utf8) + Data(stream) + Data("\nendstream\n".utf8) }
            data += Data("endobj\n".utf8)
        }
        add("<</Type/Catalog/Pages 2 0 R>>")
        add("<</Type/Pages/Kids[3 0 R]/Count 1/MediaBox[0 0 \(width) \(height)]>>")
        add("<</Type/Page/Parent 2 0 R/Contents 4 0 R/Resources<<\(resources)>>\(page)>>")
        add("<<>>", Array(content.utf8))
        for (text, stream) in objects { add(text, stream) }
        let start = data.count
        data += Data("xref\n0 \(places.count + 1)\n0000000000 65535 f \n".utf8)
        for place in places { data += Data((String(repeating: "0", count: 10 - String(place).count) + "\(place) 00000 n \n").utf8) }
        return data + Data("trailer\n<</Size \(places.count + 1)/Root 1 0 R>>\nstartxref\n\(start)\n%%EOF\n".utf8)
    }

    private func open(_ data: Data) -> PDFDocument? { PDFDocument(data) { _ in [Blocks()] } }

    private func check(_ data: Data, _ points: [(Int, Int, [UInt8])], tolerance: Int = 3, line: UInt = #line) throws {
        let document = try XCTUnwrap(open(data), line: line), size = try XCTUnwrap(document.size(ofPage: 0), line: line), width = Int(size.width)
        let pixels = try XCTUnwrap(document.pixels(ofPage: 0, width: width, height: Int(size.height)), line: line)
        XCTAssertEqual(pixels.count, width * Int(size.height) * 4, line: line)
        for (x, y, expected) in points {
            let color = Array(pixels[(y * width + x) * 4 ..< (y * width + x) * 4 + 4])
            XCTAssertTrue(zip(color, expected).allSatisfy { abs(Int($0) - Int($1)) <= tolerance }, "\(x), \(y): \(color), not \(expected)", line: line)
        }
    }

    func testPagesHaveTheirSizeAndAreTurned() throws {
        let content = "1 0 0 rg 0 0 10 5 re f"
        try check(file(content), [(5, 17, Self.red), (5, 12, Self.white), (20, 17, Self.white)])
        let turned = file(content, page: "/Rotate 90"), document = try XCTUnwrap(open(turned))
        XCTAssertEqual(document.pageCount, 1)
        XCTAssertEqual(document.size(ofPage: 0), CGSize(width: 20, height: 40))
        XCTAssertNil(document.size(ofPage: 1))
        XCTAssertNil(document.pixels(ofPage: 1, width: 10, height: 10))
        XCTAssertNil(document.pixels(ofPage: 0, width: 0, height: 10))
        XCTAssertNil(document.pixels(ofPage: 0, width: 1 << 20, height: 1 << 20))
        try check(turned, [(2, 5, Self.red), (8, 5, Self.white), (2, 20, Self.white)])
        try check(file(content, page: "/Rotate 180"), [(35, 2, Self.red), (5, 17, Self.white)])
        try check(file(content, page: "/Rotate -90"), [(17, 35, Self.red), (2, 5, Self.white)])
        try check(file(content, page: "/CropBox[5 0 40 20]"), [(2, 17, Self.red), (7, 17, Self.white)])
        let large = file(content, page: "/UserUnit 2")
        XCTAssertEqual(open(large)?.size(ofPage: 0), CGSize(width: 80, height: 40))
        try check(large, [(18, 32, Self.red), (18, 28, Self.white), (22, 32, Self.white)])
    }

    func testPathsAreFilledStrokedDashedAndClipped() throws {
        try check(file("0 0 1 RG 4 w 0 10 m 40 10 l S"), [(20, 10, Self.blue), (20, 6, Self.white)])
        try check(file("0 0 1 RG 4 w [10 10] 0 d 0 10 m 40 10 l S"), [(5, 10, Self.blue), (15, 10, Self.white), (25, 10, Self.blue)])
        try check(file("q 0 0 10 20 re W n 1 0 0 rg 0 0 40 20 re f Q 0 1 0 rg 30 0 10 20 re f"), [(5, 10, Self.red), (15, 10, Self.white), (35, 10, Self.green)])
        try check(file("0 0 40 20 re 10 5 20 10 re f*"), [(2, 2, Self.black), (20, 10, Self.white)])
        try check(file("1 0 0 rg 0 10.2 40 0 re f"), [(20, 9, Self.red), (20, 11, Self.white)])
        try check(file("0 1 1 0 k 0 0 20 20 re f .5 g 20 0 20 20 re f"), [(5, 5, [237, 28, 36, 255]), (30, 5, [128, 128, 128, 255])])
    }

    func testImagesUseTheirColorsMasksAndFilters() throws {
        let image = "/XObject<</I 5 0 R>>", draw = "1 0 0 rg 40 0 0 20 0 0 cm /I Do"
        try check(file(draw, resources: image, [("<</Type/XObject/Subtype/Image/Width 2/Height 1/ColorSpace/DeviceRGB/BitsPerComponent 8>>", [0, 0, 255, 0, 255, 0])]), [(5, 10, Self.blue), (35, 10, Self.green)])
        try check(file(draw, resources: image, [("<</Subtype/Image/Width 4/Height 1/ColorSpace[/Indexed/DeviceRGB 1<FF00000000FF>]/BitsPerComponent 1>>", [0x50])]), [(5, 10, Self.red), (15, 10, Self.blue), (25, 10, Self.red), (35, 10, Self.blue)])
        try check(file(draw, resources: image, [("<</Subtype/Image/ImageMask true/Width 4/Height 1/BitsPerComponent 1>>", [0x50])]), [(5, 10, Self.red), (15, 10, Self.white)])
        try check(file(draw, resources: image, [("<</Subtype/Image/Width 1/Height 1/ColorSpace/DeviceGray/BitsPerComponent 8/SMask 6 0 R>>", [0]), ("<</Subtype/Image/Width 2/Height 1/ColorSpace/DeviceGray/BitsPerComponent 8>>", [255, 0])]), [(5, 10, Self.black), (35, 10, Self.white)])
        try check(file(draw, resources: image, [("<</Subtype/Image/Width 1/Height 1/ColorSpace/DeviceRGB/BitsPerComponent 8/SMask 6 0 R>>", [128, 0, 0]), ("<</Subtype/Image/Width 1/Height 1/ColorSpace/DeviceGray/BitsPerComponent 8/Matte[0 0 0]>>", [128])]), [(20, 10, [255, 127, 127, 255])])
        try check(file(draw, resources: image, [("<</Subtype/Image/Width 2/Height 1/ColorSpace/DeviceGray/BitsPerComponent 8/Mask[0 10]>>", [0, 128])]), [(5, 10, Self.white), (35, 10, [128, 128, 128, 255])])
        try check(file(draw, resources: image, [("<</Subtype/Image/Width 2/Height 2/ColorSpace/DeviceGray/BitsPerComponent 8/Filter[/ASCIIHexDecode/RunLengthDecode]>>", Array("FF00 FFFF 80>".utf8))]), [(5, 5, Self.black), (35, 15, Self.white)])
        let fax: [UInt8] = [0x26, 0xA2, 0xFF, 0xE0, 0x02, 0x00, 0x20]
        try check(file(draw, resources: image, [("<</Subtype/Image/Width 16/Height 4/ColorSpace/DeviceGray/BitsPerComponent 1/Filter/CCITTFaxDecode/DecodeParms<</K -1/Columns 16/Rows 4/BlackIs1 true>>>>", fax)]), [(5, 10, Self.white), (35, 10, Self.black)])
        let photo = Array(try XCTUnwrap(Data(base64Encoded: "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAA0JCgsKCA0LCgsODg0PEyAVExISEyccHhcgLikxMC4pLSwzOko+MzZGNywtQFdBRkxOUlNSMj5aYVpQYEpRUk//2wBDAQ4ODhMREyYVFSZPNS01T09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT0//wgARCAAQABADASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAT/xAAVAQEBAAAAAAAAAAAAAAAAAAAEBf/aAAwDAQACEAMQAAABiB6//8QAFBABAAAAAAAAAAAAAAAAAAAAIP/aAAgBAQABBQIf/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAgBAwEBPwF//8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAgBAgEBPwF//8QAFBABAAAAAAAAAAAAAAAAAAAAIP/aAAgBAQAGPwIf/8QAFBABAAAAAAAAAAAAAAAAAAAAIP/aAAgBAQABPyEf/9oADAMBAAIAAwAAABD7/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAgBAwEBPxB//8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAgBAgEBPxB//8QAFBABAAAAAAAAAAAAAAAAAAAAIP/aAAgBAQABPxAf/9k=")))
        try check(file(draw, resources: image, [("<</Subtype/Image/Width 16/Height 16/ColorSpace/DeviceRGB/BitsPerComponent 8/Filter/DCTDecode>>", photo)]), [(20, 10, [200, 40, 40, 255])], tolerance: 6)
        try check(file("40 0 0 20 0 0 cm BI /W 2 /H 1 /CS /G /BPC 8 /F /AHx ID 00FF> EI"), [(5, 10, Self.black), (35, 10, Self.white)])
    }

    func testBilevelScansAreRead() throws {
        let scan = "00000000300001000000130000000800000008000000000000000000000000000001270001000000120000000800000008000000000000000000010000000000"
        let bytes = stride(from: 0, to: scan.count, by: 2).compactMap { UInt8(scan.dropFirst($0).prefix(2), radix: 16) }
        XCTAssertNotNil(open(file("40 0 0 20 0 0 cm /I Do", resources: "/XObject<</I 5 0 R>>", [("<</Subtype/Image/Width 8/Height 8/ColorSpace/DeviceGray/BitsPerComponent 1/Filter/JBIG2Decode>>", bytes)]))?.pixels(ofPage: 0, width: 40, height: 20))
    }

    func testGradientsPatternsFormsAndTransparency() throws {
        let line = "/Shading<</S<</ShadingType 2/ColorSpace/DeviceRGB/Coords[0 0 40 0]/Function<</FunctionType 2/Domain[0 1]/C0[1 0 0]/C1[0 0 1]/N 1>>>>>>"
        try check(file("/S sh", resources: line), [(0, 10, Self.red), (20, 10, [127, 0, 128, 255]), (39, 10, Self.blue)], tolerance: 6)
        let rings = "/Pattern<</P<</PatternType 2/Shading<</ShadingType 3/ColorSpace/DeviceGray/Coords[20 10 0 20 10 8]/Function<</FunctionType 2/Domain[0 1]/C0[0]/C1[0]/N 1>>>>>>>>"
        try check(file("/Pattern cs /P scn 0 0 40 20 re f", resources: rings), [(20, 10, Self.black), (2, 10, Self.white)])
        let tiles = [("<</PatternType 1/PaintType 1/TilingType 1/BBox[0 0 10 10]/XStep 20/YStep 20/Resources<<>>>>", Array("0 1 0 rg 0 0 10 10 re f".utf8) as [UInt8]?)]
        try check(file("/Pattern cs /P scn 0 0 40 20 re f", resources: "/Pattern<</P 5 0 R>>", tiles), [(5, 15, Self.green), (15, 15, Self.white), (25, 15, Self.green), (5, 5, Self.white)])
        let form = [("<</Subtype/Form/BBox[0 0 10 10]/Matrix[1 0 0 1 20 0]/Group<</S/Transparency>>>>", Array("1 0 0 rg 0 0 40 20 re f 0 0 40 20 re f".utf8) as [UInt8]?)]
        try check(file("/G gs /F Do", resources: "/XObject<</F 5 0 R>>/ExtGState<</G<</ca .5>>>>", form), [(25, 15, [255, 127, 127, 255]), (25, 5, Self.white), (5, 15, Self.white)])
        try check(file("1 1 0 rg 0 0 40 20 re f /G gs 0 1 1 rg 0 0 20 20 re f", resources: "/ExtGState<</G<</BM/Multiply>>>>"), [(5, 5, Self.green), (30, 5, [255, 255, 0, 255])])
        let mask = [("<</Subtype/Form/BBox[0 0 40 20]/Group<</S/Transparency/CS/DeviceGray>>>>", Array("1 g 0 0 20 20 re f".utf8) as [UInt8]?)]
        try check(file("/G gs 1 0 0 rg 0 0 40 20 re f", resources: "/ExtGState<</G<</SMask<</S/Luminosity/G 5 0 R>>>>>>", mask), [(5, 5, Self.red), (30, 5, Self.white)])
    }

    func testTextIsDrawnAndRead() throws {
        let fonts = "/Font<</F<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding/WinAnsiEncoding/FirstChar 65/Widths[1000 1000 1000]>>>>"
        let data = file("1 0 0 rg BT /F 10 Tf 0 10 Td (AB) Tj 0 -10 Td [(A) -1000 (C)] TJ ET", resources: fonts)
        try check(data, [(5, 5, Self.red), (15, 5, Self.red), (25, 5, Self.white), (5, 15, Self.red), (15, 15, Self.white), (25, 15, Self.red)])
        XCTAssertEqual(open(data)?.text(ofPage: 0), "AB\nA C")
        XCTAssertNil(open(data)?.text(ofPage: 1))
        let map = "/CIDInit /ProcSet findresource begin begincmap 1 begincodespacerange <0000> <FFFF> endcodespacerange 1 beginbfrange <0001> <0003> <0416> endbfrange endcmap"
        let wide = [("<</Type/Font/Subtype/Type0/BaseFont/A/Encoding/Identity-H/ToUnicode 6 0 R/DescendantFonts[<</Subtype/CIDFontType2/BaseFont/A/CIDSystemInfo<<>>/DW 1000>>]>>", nil), ("<<>>", Array(map.utf8))] as [(String, [UInt8]?)]
        let other = file("BT /F 10 Tf <000100020003> Tj ET", resources: "/Font<</F 5 0 R>>", wide)
        try check(other, [(5, 15, Self.black), (25, 15, Self.black), (35, 15, Self.white)])
        XCTAssertEqual(open(other)?.text(ofPage: 0), "ЖЗИ")
        let drawn = "/Font<</F<</Type/Font/Subtype/Type3/FontBBox[0 0 1 1]/FontMatrix[1 0 0 1 0 0]/FirstChar 97/Widths[1]/Encoding<</Differences[97/box]>>/CharProcs<</box 5 0 R>>>>>>"
        try check(file("0 0 1 rg BT /F 10 Tf (a) Tj ET", resources: drawn, [("<<>>", Array("1 0 0 0 1 1 d1 1 0 0 rg 0 0 1 1 re f".utf8))]), [(5, 15, Self.blue), (15, 15, Self.white)])
    }

    func testNotesAndHiddenLayers() throws {
        let look = [("<</Subtype/Form/BBox[0 0 1 1]>>", Array("0 1 0 rg 0 0 1 1 re f".utf8) as [UInt8]?)]
        try check(file("", page: "/Annots[<</Subtype/Stamp/Rect[0 0 20 20]/AP<</N 5 0 R>>>><</Subtype/Stamp/F 2/Rect[20 0 40 20]/AP<</N 5 0 R>>>>]", look), [(10, 10, Self.green), (30, 10, Self.white)])
        try check(file("", page: "/Annots[<</Subtype/Highlight/C[1 1 0]/Rect[0 0 20 20]/QuadPoints[0 20 20 20 0 0 20 0]>>]"), [(10, 10, [255, 255, 0, 255]), (30, 10, Self.white)])
        let layered = file("/OC /A BDC 1 0 0 rg 0 0 40 20 re f EMC", resources: "/Properties<</A 5 0 R>>", [("<</Type/OCG/Name(A)>>", nil)])
        try check(layered, [(10, 10, Self.red)])
        let hidden = Data(String(decoding: layered, as: UTF8.self).replacingOccurrences(of: "<</Type/Catalog/Pages 2 0 R>>", with: "<</Type/Catalog/Pages 2 0 R/OCProperties<</OCGs[5 0 R]/D<</OFF[5 0 R]>>>>>>").utf8)
        try check(hidden, [(10, 10, Self.white)])
    }

    func testPackedObjectsAreRead() throws {
        var data = Data("%PDF-1.5\n".utf8)
        let inner = ["<</Type/Catalog/Pages 2 0 R>>", "<</Type/Pages/Kids[3 0 R]/Count 1>>", "<</Type/Page/MediaBox[0 0 40 20]/Parent 2 0 R/Contents 4 0 R>>"]
        var places: [Int] = [], header = "", body = ""
        for (index, text) in inner.enumerated() {
            header += "\(index + 1) \(body.utf8.count) "
            body += text + " "
        }
        for text in ["4 0 obj<</Length 24>>stream\n0 0 1 rg 0 0 40 20 re f \nendstream endobj\n", "5 0 obj<</Type/ObjStm/N 3/First \(header.utf8.count)/Length \(header.utf8.count + body.utf8.count)>>stream\n\(header)\(body)\nendstream endobj\n"] {
            places.append(data.count)
            data += Data(text.utf8)
        }
        let start = data.count
        var table: [UInt8] = [0, 0, 0, 0]
        for index in 0 ..< 3 { table += [2, 0, 5, UInt8(index)] }
        for place in places + [start] { table += [1, UInt8(place >> 8), UInt8(place & 255), 0] }
        data += Data("6 0 obj<</Type/XRef/Size 7/W[1 2 1]/Root 1 0 R/Length \(table.count)>>stream\n".utf8) + Data(table) + Data("\nendstream endobj\nstartxref\n\(start)\n%%EOF".utf8)
        try check(data, [(10, 10, Self.blue)])
    }

    func testFilesLockedWithoutAPasswordOpen() throws {
        for text in [Self.rc4, Self.aes] { try check(try XCTUnwrap(Data(base64Encoded: text)), [(10, 5, Self.blue)]) }
    }

    func testDamagedFilesAreRepairedOrRefused() throws {
        let content = "1 0 0 rg 0 0 40 20 re f"
        let good = file(content), text = String(decoding: good, as: UTF8.self)
        try check(Data(text.replacingOccurrences(of: "startxref\n", with: "startxref\n9").utf8), [(10, 10, Self.red)])
        try check(Data(text.components(separatedBy: "xref\n0")[0].utf8), [(10, 10, Self.red)])
        for bad in ["", "%PDF-1.4", "%PDF-1.4\nnot a page\n%%EOF", "GIF89a"] { XCTAssertNil(open(Data(bad.utf8))) }
        let loops = [("<</Subtype/Form/BBox[0 0 40 20]/Resources<</XObject<</F 5 0 R>>>>>>", Array("/F Do /F Do 0 1 0 rg 0 0 40 20 re f".utf8) as [UInt8]?)]
        try check(file("/F Do", resources: "/XObject<</F 5 0 R>>", loops), [(10, 10, Self.green)])
        let objects = [("<</Subtype/Form/BBox[0 0 40 20]/Group<</S/Transparency>>>>", Array("0 1 0 rg 0 0 40 20 re f".utf8) as [UInt8]?)]
        let rich = file("q /G gs /F Do Q BT /T 9 Tf (AB) Tj ET 2 w [3 1] 0 d 0 0 m 9 9 30 9 40 0 c S", resources: "/XObject<</F 5 0 R>>/ExtGState<</G<</ca .5/BM/Hue>>>>/Font<</T<</Subtype/Type1/BaseFont/Times>>>>", objects)
        var seed: UInt64 = 7
        func next(_ limit: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(seed >> 33) % limit
        }
        for (source, count) in [(good, 80), (rich, 80), (try XCTUnwrap(Data(base64Encoded: Self.rc4)), 20)] {
            for _ in 0 ..< count {
                var bytes = [UInt8](source)
                for _ in 0 ... next(4) { bytes[next(bytes.count)] = UInt8(next(256)) }
                if next(5) == 0 { bytes.removeLast(next(bytes.count)) }
                let document = open(Data(bytes))
                _ = document?.pixels(ofPage: 0, width: 20, height: 10)
                _ = document?.text(ofPage: 0)
            }
        }
    }

    private static let rc4 = "JVBERi0xLjcKJcK1wrYKJSBXcml0dGVuIGJ5IE11UERGIDEuMjguNwoKMSAwIG9iago8PC9UeXBlL0NhdGFsb2cvUGFnZXMgMiAwIFIvSW5mbzw8L1Byb2R1Y2VyPEQ1QUYzQkI3MUE5RTY5OEQzMEU5RTM4OT4+Pj4+CmVuZG9iagoKMiAwIG9iago8PC9UeXBlL1BhZ2VzL0NvdW50IDEvS2lkc1s0IDAgUl0+PgplbmRvYmoKCjMgMCBvYmoKPDw+PgplbmRvYmoKCjQgMCBvYmoKPDwvVHlwZS9QYWdlL01lZGlhQm94WzAgMCAyMCAxMF0vUm90YXRlIDAvUmVzb3VyY2VzIDMgMCBSL1BhcmVudCAyIDAgUi9Db250ZW50c1s1IDAgUl0+PgplbmRvYmoKCjUgMCBvYmoKPDwvTGVuZ3RoIDMxPj4Kc3RyZWFtCqBa9Y1Ids15UnurqW0O6dJQQTNYV7K4TOT8DbUG+eAKZW5kc3RyZWFtCmVuZG9iagoKeHJlZgowIDYKMDAwMDAwMDAwMCA2NTUzNSBmIAowMDAwMDAwMDQyIDAwMDAwIG4gCjAwMDAwMDAxMzIgMDAwMDAgbiAKMDAwMDAwMDE4NCAwMDAwMCBuIAowMDAwMDAwMjA1IDAwMDAwIG4gCjAwMDAwMDAzMTAgMDAwMDAgbiAKCnRyYWlsZXIKPDwvU2l6ZSA2L1Jvb3QgMSAwIFIvSURbPDE3M0MxOEMzOEZDMjg0QzI4M0MyODUzRkMzODIyMkMyPjxDNkQ4MDAzQ0ExMTQ0QUFERTk4NTgwRkQzMzlGODNFRj5dL0VuY3J5cHQ8PC9GaWx0ZXIvU3RhbmRhcmQvUiAzL1YgMi9MZW5ndGggMTI4L1AgLTQvRW5jcnlwdE1ldGFkYXRhIHRydWUvTzw1NjZGQTg3M0VFMzNDNzk3Q0QzQjkwNEZEQURGODE0QUZBMzRERjlBMzhGNkVENDFCOTg0RTJDNkRBMkFBNkY1Pi9VPERBMTQwQTk1RjUwNjZGOTRGMDVGRTMwNDlCMzNBQ0I4MjhCRjRFNUU0RTc1OEE0MTY0MDA0RTU2RkZGQTAxMDg+Pj4+PgpzdGFydHhyZWYKMzkwCiUlRU9GCg=="
    private static let aes = "JVBERi0xLjcKJcK1wrYKJSBXcml0dGVuIGJ5IE11UERGIDEuMjguNwoKMSAwIG9iago8PC9UeXBlL0NhdGFsb2cvUGFnZXMgMiAwIFIvSW5mbzw8L1Byb2R1Y2VyPEY1RjdBODU2NUUwNzA4ODIzRDJCMjA4MUQ0RDM2NEIyNTU0QTY3NTcwNzYwQkMyMzQ3QTk2OUQyRTZFNkI3OEY+Pj4+PgplbmRvYmoKCjIgMCBvYmoKPDwvVHlwZS9QYWdlcy9Db3VudCAxL0tpZHNbNCAwIFJdPj4KZW5kb2JqCgozIDAgb2JqCjw8Pj4KZW5kb2JqCgo0IDAgb2JqCjw8L1R5cGUvUGFnZS9NZWRpYUJveFswIDAgMjAgMTBdL1JvdGF0ZSAwL1Jlc291cmNlcyAzIDAgUi9QYXJlbnQgMiAwIFIvQ29udGVudHNbNSAwIFJdPj4KZW5kb2JqCgo1IDAgb2JqCjw8L0xlbmd0aCA0OD4+CnN0cmVhbQp/BRpJsibxAHF+HL5nxtfatcaFAoDDRmf9pPu8ZVcflA3N2sea9jwVGO7MFJJb6gIKZW5kc3RyZWFtCmVuZG9iagoKeHJlZgowIDYKMDAwMDAwMDAwMCA2NTUzNSBmIAowMDAwMDAwMDQyIDAwMDAwIG4gCjAwMDAwMDAxNzIgMDAwMDAgbiAKMDAwMDAwMDIyNCAwMDAwMCBuIAowMDAwMDAwMjQ1IDAwMDAwIG4gCjAwMDAwMDAzNTAgMDAwMDAgbiAKCnRyYWlsZXIKPDwvU2l6ZSA2L1Jvb3QgMSAwIFIvSURbPDBEQzM4MUMzOEZDMkEzQzNBRjNDQzNCN0MzOUFDMzk1PjxCNjc3Q0Q5RDk5QTFBQzgxNEM4RjVBRTEzRDlCRTJEQT5dL0VuY3J5cHQ8PC9GaWx0ZXIvU3RhbmRhcmQvUiA2L1YgNS9MZW5ndGggMjU2L1AgLTQvRW5jcnlwdE1ldGFkYXRhIHRydWUvU3RtRi9TdGRDRi9TdHJGL1N0ZENGL0NGPDwvU3RkQ0Y8PC9BdXRoRXZlbnQvRG9jT3Blbi9DRk0vQUVTVjMvTGVuZ3RoIDMyPj4+Pi9PPDAzNzhBNzIzMDUxRjA5MTIzMEVDOUE5REQ1QzFDNjA5NjJCMDQ1NzQ3REUxMjQ1OEI4NUZDMUQ3MDc0NEU2OTdGNDk2OTBGQzQ5MTBFRkIxOUQ3RkE2RUVDOERFNjc3MT4vVTxBRThGRURGQkM1QjM0MzE1NENCMTREMkMyQ0M5MEE3NEUzMEREQTA2QjQ3NjJCMzFEMDU2MjRENjlGOTI3NjA5RkY3MUE1QTEyNTE1MzNGQjU3NDFFQTRDMTk2QkE1MDU+L09FPDg2NTg0MTk1RkQ3RkU0NkY4MUUyMjEwMUVFRjA0QjNGRTY2QUQ5OEM2OUJBMTY4MzFCOEM4NjgyOEI2QzE5Mjc+L1VFPENGQTU0MTRFOURBOTk1N0U4MEQ3OUJBNUZCRDgzNDNDMDFGODk3MTNGMUQ0MzkxQkQzOEQ4QzE4NDQwQjY0ODA+L1Blcm1zPDAxRDBDMkMwMDQzNzkxMUQzOTQyRjY4ODY0Q0RCOUVFPj4+Pj4Kc3RhcnR4cmVmCjQ0NwolJUVPRgo="
}
