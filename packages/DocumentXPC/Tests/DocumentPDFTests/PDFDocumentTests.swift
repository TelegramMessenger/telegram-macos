import DocumentPDF
import Foundation
import XCTest

final class PDFDocumentTests: XCTestCase {
    func testPagesHaveTheirSizeAndAreTurned() throws {
        let content = "1 0 0 rg 0 0 10 5 re f"
        try PDFSample.check(PDFSample.file(content), [(5, 17, PDFSample.red), (5, 12, PDFSample.white), (20, 17, PDFSample.white)])
        let turned = PDFSample.file(content, page: "/Rotate 90"), document = try XCTUnwrap(PDFSample.open(turned))
        XCTAssertEqual(document.pageCount, 1)
        XCTAssertEqual(document.size(ofPage: 0), CGSize(width: 20, height: 40))
        XCTAssertNil(document.size(ofPage: 1))
        XCTAssertNil(document.pixels(ofPage: 1, width: 10, height: 10))
        XCTAssertNil(document.pixels(ofPage: 0, width: 0, height: 10))
        XCTAssertNil(document.pixels(ofPage: 0, width: 1 << 20, height: 1 << 20))
        try PDFSample.check(turned, [(2, 5, PDFSample.red), (8, 5, PDFSample.white), (2, 20, PDFSample.white)])
        try PDFSample.check(PDFSample.file(content, page: "/Rotate 180"), [(35, 2, PDFSample.red), (5, 17, PDFSample.white)])
        try PDFSample.check(PDFSample.file(content, page: "/Rotate -90"), [(17, 35, PDFSample.red), (2, 5, PDFSample.white)])
        try PDFSample.check(PDFSample.file(content, page: "/CropBox[5 0 40 20]"), [(2, 17, PDFSample.red), (7, 17, PDFSample.white)])
        let large = PDFSample.file(content, page: "/UserUnit 2")
        XCTAssertEqual(PDFSample.open(large)?.size(ofPage: 0), CGSize(width: 80, height: 40))
        try PDFSample.check(large, [(18, 32, PDFSample.red), (18, 28, PDFSample.white), (22, 32, PDFSample.white)])
    }

    func testPathsAreFilledStrokedDashedAndClipped() throws {
        try PDFSample.check(PDFSample.file("0 0 1 RG 4 w 0 10 m 40 10 l S"), [(20, 10, PDFSample.blue), (20, 6, PDFSample.white)])
        try PDFSample.check(PDFSample.file("0 0 1 RG 4 w [10 10] 0 d 0 10 m 40 10 l S"), [(5, 10, PDFSample.blue), (15, 10, PDFSample.white), (25, 10, PDFSample.blue)])
        try PDFSample.check(PDFSample.file("q 0 0 10 20 re W n 1 0 0 rg 0 0 40 20 re f Q 0 1 0 rg 30 0 10 20 re f"), [(5, 10, PDFSample.red), (15, 10, PDFSample.white), (35, 10, PDFSample.green)])
        try PDFSample.check(PDFSample.file("0 0 40 20 re 10 5 20 10 re f*"), [(2, 2, PDFSample.black), (20, 10, PDFSample.white)])
        try PDFSample.check(PDFSample.file("1 0 0 rg 0 10.2 40 0 re f"), [(20, 9, PDFSample.red), (20, 11, PDFSample.white)])
        try PDFSample.check(PDFSample.file("0 1 1 0 k 0 0 20 20 re f .5 g 20 0 20 20 re f"), [(5, 5, [237, 28, 36, 255]), (30, 5, [128, 128, 128, 255])])
    }

    func testImagesUseTheirColorsMasksAndFilters() throws {
        func check(_ objects: [(String, [UInt8]?)], _ points: [(Int, Int, [UInt8])], tolerance: Int = 3, line: UInt = #line) throws { try PDFSample.check(PDFSample.file("1 0 0 rg 40 0 0 20 0 0 cm /I Do", resources: "/XObject<</I 5 0 R>>", objects), points, tolerance: tolerance, line: line) }
        try check([("<</Type/XObject/Subtype/Image/Width 2/Height 1/ColorSpace/DeviceRGB/BitsPerComponent 8>>", [0, 0, 255, 0, 255, 0])], [(5, 10, PDFSample.blue), (35, 10, PDFSample.green)])
        try check([("<</Subtype/Image/Width 2/Height 1/ColorSpace/DeviceRGB/BitsPerComponent 16/Decode[0 257 0 257 0 257]>>", [0, 0, 0, 0, 0, 0, 0, 255, 0, 255, 0, 255])], [(5, 10, PDFSample.black), (35, 10, PDFSample.white)])
        try check([("<</Subtype/Image/Width 1/Height 1/ColorSpace/DeviceCMYK/BitsPerComponent 16>>", Array(repeating: 255, count: 8))], [(20, 10, [7, 7, 7, 255])])
        try check([("<</Subtype/Image/Width 4/Height 1/ColorSpace[/Indexed/DeviceRGB 1<FF00000000FF>]/BitsPerComponent 1>>", [0x50])], [(5, 10, PDFSample.red), (15, 10, PDFSample.blue), (25, 10, PDFSample.red), (35, 10, PDFSample.blue)])
        try check([("<</Subtype/Image/ImageMask true/Width 4/Height 1/BitsPerComponent 1>>", [0x50])], [(5, 10, PDFSample.red), (15, 10, PDFSample.white)])
        try check([("<</Subtype/Image/Width 1/Height 1/ColorSpace/DeviceGray/BitsPerComponent 8/SMask 6 0 R>>", [0]), ("<</Subtype/Image/Width 2/Height 1/ColorSpace/DeviceGray/BitsPerComponent 8>>", [255, 0])], [(5, 10, PDFSample.black), (35, 10, PDFSample.white)])
        try check([("<</Subtype/Image/Width 1/Height 1/ColorSpace/DeviceRGB/BitsPerComponent 8/SMask 6 0 R>>", [128, 0, 0]), ("<</Subtype/Image/Width 1/Height 1/ColorSpace/DeviceGray/BitsPerComponent 8/Matte[0 0 0]>>", [128])], [(20, 10, [255, 127, 127, 255])])
        try check([("<</Subtype/Image/Width 2/Height 1/ColorSpace/DeviceGray/BitsPerComponent 8/Mask[0 10]>>", [0, 128])], [(5, 10, PDFSample.white), (35, 10, [128, 128, 128, 255])])
        try check([("<</Subtype/Image/Width 2/Height 2/ColorSpace/DeviceGray/BitsPerComponent 8/Filter[/ASCIIHexDecode/RunLengthDecode]>>", Array("FF00 FFFF 80>".utf8))], [(5, 5, PDFSample.black), (35, 15, PDFSample.white)])
        try check([("<</Subtype/Image/Width 16/Height 4/ColorSpace/DeviceGray/BitsPerComponent 1/Filter/CCITTFaxDecode/DecodeParms<</K -1/Columns 16/Rows 4/BlackIs1 true>>>>", [0x26, 0xA2, 0xFF, 0xE0, 0x02, 0x00, 0x20])], [(5, 10, PDFSample.white), (35, 10, PDFSample.black)])
        try check([("<</Subtype/Image/Width 16/Height 16/ColorSpace/DeviceRGB/BitsPerComponent 8/Filter/DCTDecode>>", Array(try XCTUnwrap(Data(base64Encoded: "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAA0JCgsKCA0LCgsODg0PEyAVExISEyccHhcgLikxMC4pLSwzOko+MzZGNywtQFdBRkxOUlNSMj5aYVpQYEpRUk//2wBDAQ4ODhMREyYVFSZPNS01T09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT0//wgARCAAQABADASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAT/xAAVAQEBAAAAAAAAAAAAAAAAAAAEBf/aAAwDAQACEAMQAAABiB6//8QAFBABAAAAAAAAAAAAAAAAAAAAIP/aAAgBAQABBQIf/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAgBAwEBPwF//8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAgBAgEBPwF//8QAFBABAAAAAAAAAAAAAAAAAAAAIP/aAAgBAQAGPwIf/8QAFBABAAAAAAAAAAAAAAAAAAAAIP/aAAgBAQABPyEf/9oADAMBAAIAAwAAABD7/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAgBAwEBPxB//8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAgBAgEBPxB//8QAFBABAAAAAAAAAAAAAAAAAAAAIP/aAAgBAQABPxAf/9k="))))], [(20, 10, [200, 40, 40, 255])], tolerance: 6)
        try PDFSample.check(PDFSample.file("40 0 0 20 0 0 cm BI /W 2 /H 1 /CS /G /BPC 8 /F /AHx ID 00FF> EI"), [(5, 10, PDFSample.black), (35, 10, PDFSample.white)])
    }

    func testBilevelScansAreDrawn() throws {
        let arithmetic = "000000003000010000001300000008000000080000000000000000000000000000012600010000002400000008000000080000000000000000000003fffdff02fefefefec7f7a752fcc993ffac"
        let words = "000000003000010000001300000008000000080000000000000000000000000000010000010000001800010000000200000002e9c5f800f88888e88888888f008000000002062001010000002e00000008000000080000000000000000000011000000000002010000000000000000000000000000000000000340"
        let pictures = [(arithmetic, "######## ##...... ##...... ######.. ##...... ##...... ##...... ........"), (words, "#####... #...#... #...#... ###.#... #...#... #...#... #...#... #...####")]
        for (scan, picture) in pictures {
            let points = picture.split(separator: " ").enumerated().flatMap { y, row in row.enumerated().map { ($0.offset, y, $0.element == "#" ? PDFSample.black : PDFSample.white) } }
            let image = [("<</Subtype/Image/Width 8/Height 8/ColorSpace/DeviceGray/BitsPerComponent 1/Filter/JBIG2Decode>>", PDFSample.bytes(scan) as [UInt8]?)]
            try PDFSample.check(PDFSample.file("8 0 0 8 0 0 cm /I Do", resources: "/XObject<</I 5 0 R>>", image, width: 8, height: 8), points)
        }
    }

    func testBlendModesPreserveRGBWithHalfOpacity() throws {
        let content = ".2 .4 .8 rg 0 0 40 20 re f /G gs 1 .5 0 rg 0 0 20 20 re f"
        let cases: [(String, [UInt8])] = [
            ("Hue", [105, 93, 105, 255]), ("Saturation", [40, 103, 230, 255]),
            ("Color", [108, 92, 102, 255]), ("Luminosity", [79, 129, 230, 255]),
            ("SoftLight", [83, 102, 184, 255]), ("ColorDodge", [153, 153, 204, 255]), ("ColorBurn", [51, 51, 102, 255])
        ]
        for (name, pixel) in cases {
            let file = PDFSample.file(content, resources: "/ExtGState<</G<</ca .5/BM/\(name)>>>>")
            try PDFSample.check(file, [(5, 10, pixel), (30, 10, [51, 102, 204, 255])], tolerance: 0)
        }
    }

    func testGradientsPatternsFormsAndTransparency() throws {
        let line = "/Shading<</S<</ShadingType 2/ColorSpace/DeviceRGB/Coords[0 0 40 0]/Function<</FunctionType 2/Domain[0 1]/C0[1 0 0]/C1[0 0 1]/N 1>>>>>>"
        try PDFSample.check(PDFSample.file("/S sh", resources: line), [(0, 10, PDFSample.red), (20, 10, [127, 0, 128, 255]), (39, 10, PDFSample.blue)], tolerance: 6)
        let rings = "/Pattern<</P<</PatternType 2/Shading<</ShadingType 3/ColorSpace/DeviceGray/Coords[20 10 0 20 10 8]/Function<</FunctionType 2/Domain[0 1]/C0[0]/C1[0]/N 1>>>>>>>>"
        try PDFSample.check(PDFSample.file("/Pattern cs /P scn 0 0 40 20 re f", resources: rings), [(20, 10, PDFSample.black), (2, 10, PDFSample.white)])
        let tiles = [("<</PatternType 1/PaintType 1/TilingType 1/BBox[0 0 10 10]/XStep 20/YStep 20/Resources<<>>>>", Array("0 1 0 rg 0 0 10 10 re f".utf8) as [UInt8]?)]
        try PDFSample.check(PDFSample.file("/Pattern cs /P scn 0 0 40 20 re f", resources: "/Pattern<</P 5 0 R>>", tiles), [(5, 15, PDFSample.green), (15, 15, PDFSample.white), (25, 15, PDFSample.green), (5, 5, PDFSample.white)])
        let form = [("<</Subtype/Form/BBox[0 0 10 10]/Matrix[1 0 0 1 20 0]/Group<</S/Transparency>>>>", Array("1 0 0 rg 0 0 40 20 re f 0 0 40 20 re f".utf8) as [UInt8]?)]
        try PDFSample.check(PDFSample.file("/G gs /F Do", resources: "/XObject<</F 5 0 R>>/ExtGState<</G<</ca .5>>>>", form), [(25, 15, [255, 127, 127, 255]), (25, 5, PDFSample.white), (5, 15, PDFSample.white)])
        try PDFSample.check(PDFSample.file("1 1 0 rg 0 0 40 20 re f /G gs 0 1 1 rg 0 0 20 20 re f", resources: "/ExtGState<</G<</BM/Multiply>>>>"), [(5, 5, PDFSample.green), (30, 5, [255, 255, 0, 255])])
        let mask = [("<</Subtype/Form/BBox[0 0 40 20]/Group<</S/Transparency/CS/DeviceGray>>>>", Array("1 g 0 0 20 20 re f".utf8) as [UInt8]?)]
        try PDFSample.check(PDFSample.file("/G gs 1 0 0 rg 0 0 40 20 re f", resources: "/ExtGState<</G<</SMask<</S/Luminosity/G 5 0 R>>>>>>", mask), [(5, 5, PDFSample.red), (30, 5, PDFSample.white)])
    }

    func testTextIsDrawnAndRead() throws {
        let fonts = "/Font<</F<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding/WinAnsiEncoding/FirstChar 65/Widths[1000 1000 1000]>>>>"
        let data = PDFSample.file("1 0 0 rg BT /F 10 Tf 0 10 Td (AB) Tj 0 -10 Td [(A) -1000 (C)] TJ ET", resources: fonts)
        try PDFSample.check(data, [(5, 5, PDFSample.red), (15, 5, PDFSample.red), (25, 5, PDFSample.white), (5, 15, PDFSample.red), (15, 15, PDFSample.white), (25, 15, PDFSample.red)])
        XCTAssertEqual(PDFSample.open(data)?.text(ofPage: 0), "AB\nA C")
        XCTAssertNil(PDFSample.open(data)?.text(ofPage: 1))
        let map = "/CIDInit /ProcSet findresource begin begincmap 1 begincodespacerange <0000> <FFFF> endcodespacerange 1 beginbfrange <0001> <0003> <0416> endbfrange endcmap"
        let wide = [("<</Type/Font/Subtype/Type0/BaseFont/A/Encoding/Identity-H/ToUnicode 6 0 R/DescendantFonts[<</Subtype/CIDFontType2/BaseFont/A/CIDSystemInfo<<>>/DW 1000>>]>>", nil), ("<<>>", Array(map.utf8))] as [(String, [UInt8]?)]
        let other = PDFSample.file("BT /F 10 Tf <000100020003> Tj ET", resources: "/Font<</F 5 0 R>>", wide)
        try PDFSample.check(other, [(5, 15, PDFSample.black), (25, 15, PDFSample.black), (35, 15, PDFSample.white)])
        XCTAssertEqual(PDFSample.open(other)?.text(ofPage: 0), "ЖЗИ")
        let drawn = "/Font<</F<</Type/Font/Subtype/Type3/FontBBox[0 0 1 1]/FontMatrix[1 0 0 1 0 0]/FirstChar 97/Widths[1]/Encoding<</Differences[97/box]>>/CharProcs<</box 5 0 R>>>>>>"
        try PDFSample.check(PDFSample.file("0 0 1 rg BT /F 10 Tf (a) Tj ET", resources: drawn, [("<<>>", Array("1 0 0 0 1 1 d1 1 0 0 rg 0 0 1 1 re f".utf8))]), [(5, 15, PDFSample.blue), (15, 15, PDFSample.white)])
    }

    func testNotesAndHiddenLayers() throws {
        let look = [("<</Subtype/Form/BBox[0 0 1 1]>>", Array("0 1 0 rg 0 0 1 1 re f".utf8) as [UInt8]?)]
        try PDFSample.check(PDFSample.file("", page: "/Annots[<</Subtype/Stamp/Rect[0 0 20 20]/AP<</N 5 0 R>>>><</Subtype/Stamp/F 2/Rect[20 0 40 20]/AP<</N 5 0 R>>>>]", look), [(10, 10, PDFSample.green), (30, 10, PDFSample.white)])
        try PDFSample.check(PDFSample.file("", page: "/Annots[<</Subtype/Highlight/C[1 1 0]/Rect[0 0 20 20]/QuadPoints[0 20 20 20 0 0 20 0]>>]"), [(10, 10, [255, 255, 0, 255]), (30, 10, PDFSample.white)])
        let layered = PDFSample.file("/OC /A BDC 1 0 0 rg 0 0 40 20 re f EMC", resources: "/Properties<</A 5 0 R>>", [("<</Type/OCG/Name(A)>>", nil)])
        try PDFSample.check(layered, [(10, 10, PDFSample.red)])
        let hidden = Data(String(decoding: layered, as: UTF8.self).replacingOccurrences(of: "<</Type/Catalog/Pages 2 0 R>>", with: "<</Type/Catalog/Pages 2 0 R/OCProperties<</OCGs[5 0 R]/D<</OFF[5 0 R]>>>>>>").utf8)
        try PDFSample.check(hidden, [(10, 10, PDFSample.white)])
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
        try PDFSample.check(data, [(10, 10, PDFSample.blue)])
    }

    func testPackedObjectsOfAFileWithPermissionsAreRead() throws {
        try PDFSample.check(try XCTUnwrap(Data(base64Encoded: Self.permissions)), [(200, 342, [26, 102, 230, 255]), (500, 342, PDFSample.white)])
    }

    func testFilesLockedWithoutAPasswordOpen() throws {
        for text in [Self.rc4, Self.aes] { try PDFSample.check(try XCTUnwrap(Data(base64Encoded: text)), [(10, 5, PDFSample.blue)]) }
    }

    func testDamagedFilesAreRepairedOrRefused() throws {
        let good = PDFSample.file("1 0 0 rg 0 0 40 20 re f"), text = String(decoding: good, as: UTF8.self)
        try PDFSample.check(Data(text.replacingOccurrences(of: "startxref\n", with: "startxref\n9").utf8), [(10, 10, PDFSample.red)])
        try PDFSample.check(Data(text.components(separatedBy: "xref\n0")[0].utf8), [(10, 10, PDFSample.red)])
        for bad in ["", "%PDF-1.4", "%PDF-1.4\nnot a page\n%%EOF", "GIF89a"] { XCTAssertNil(PDFSample.open(Data(bad.utf8))) }
        let loops = [("<</Subtype/Form/BBox[0 0 40 20]/Resources<</XObject<</F 5 0 R>>>>>>", Array("/F Do /F Do 0 1 0 rg 0 0 40 20 re f".utf8) as [UInt8]?)]
        try PDFSample.check(PDFSample.file("/F Do", resources: "/XObject<</F 5 0 R>>", loops), [(10, 10, PDFSample.green)])
        let objects = [("<</Subtype/Form/BBox[0 0 40 20]/Group<</S/Transparency>>>>", Array("0 1 0 rg 0 0 40 20 re f".utf8) as [UInt8]?)]
        let rich = PDFSample.file("q /G gs /F Do Q BT /T 9 Tf (AB) Tj ET 2 w [3 1] 0 d 0 0 m 9 9 30 9 40 0 c S", resources: "/XObject<</F 5 0 R>>/ExtGState<</G<</ca .5/BM/Hue>>>>/Font<</T<</Subtype/Type1/BaseFont/Times>>>>", objects)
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
                var looks = 0
                let document = PDFSample.open(Data(bytes)) {
                    looks += 1
                    return looks > 3
                }
                _ = document?.pixels(ofPage: 0, width: 20, height: 10)
                _ = document?.text(ofPage: 0)
            }
        }
    }

    private static let permissions = "JVBERi0xLjYKJb/3ov4KMSAwIG9iago8PCAvTWV0YWRhdGEgMTAgMCBSIC9QYWdlcyA0IDAgUiAvVHlwZSAvQ2F0YWxvZyA+PgplbmRvYmoKMiAwIG9iago8PCAvVHlwZSAvT2JqU3RtIC9MZW5ndGggMzA0IC9GaWx0ZXIgL0ZsYXRlRGVjb2RlIC9OIDcgL0ZpcnN0IDQwID4+CnN0cmVhbQrnyGEEa5HsQopeTYSWTgogGilXdKMV4PhlU1HycL742spUvJp3n0umuoQKagU70dgMdACoPkwceTtauTJ9/80a0W2EJm1zn/o5z/6Y3n6nOFA3TouEFD2e9V7O6vDWPg0zKhrQBoLNSkTV0RQrlndigl4pUcvOzQiv6GWj1a7jgnkDr27GoPuzlSgHEU5y+hrd6tv8bZsfYJKS2ukadAY2e04l442TZIgPfBo9COKDWeRmPiI/Ro4M73CKV/FTauMaf/5mcGp40CF8As9eiDkuo8milSwwTTz+XHQPLvdE/XjyLG5xu2EfTJO4ifUEx1d6p1Pl5I8IvLEYAKmTqKUP/c6D2wcPUhJcllrdecPt/JXyX5enpxmLm4wLngY8WCT0YTRvdjxwIsZEAougVqdHZW5kc3RyZWFtCmVuZG9iagoxMCAwIG9iago8PCAvU3VidHlwZSAvWE1MIC9UeXBlIC9NZXRhZGF0YSAvTGVuZ3RoIDU2MCAvRmlsdGVyIC9GbGF0ZURlY29kZSA+PgpzdHJlYW0Kk32YWdNuYOc0e17aIoxb3LWidVdH4J3BuisyAqKf6Usw2TnD7B/aYX8jrzou9d42krCnwBmejmdOKZplaDXN4s6n1quBy2Su88H9caMX3dm2oD4LuViXb0W4OE8wmNu+tUnnE6dn3VecwrQpBs73yoWa67HZIJFNFRYu2A1Tz/uC187NDw21rLoxblNzKTdA9RTKLjnZO4S6VO5X945PET4VtPPgoTv1ArVyVq4ZN/SR9xRVmyV0o8WtFNA5MTTzolIPQwcJpQd6/i8GI6J5wM6eLkvSYlJ2Eb/2Yc7QbTIzCx/yIygDsPGNUHoYBeHClcUcBcWX9DK3PZnUDaZM6lsLmww5YqMsd31IHnh5e5rFaYMCppHVM54QS8TzXG5zb175D8K24hb5mwEV5H1B5TILrJAtSMBlYFXVsU13LzvaI6ARejFA2e65+91gWscfnTgJY7vh88oEEFJ30yf5Zq9N/O9+BOJ1gcNBl9UQFdO4NDZW6hKtrtfuyO+j4qd6REp/0lxSIws4QWpaxiYBL+sUZy15QXBo3p0pXtRm+fJK8pMWfSr1AX/GLd9+86GP85J046H0boB8nJAnI7x4cCR6oOQnp22BJsfcYekuNKFCsVFSKBgGxkys0W6Qp/poVifnjKj5r01BhTlXqSygwX5j9NGVKYOAxej7EyPy9Volw6CeWwh0DfKinhfS3hXQb7uXCcp+Wc5uaBmEdAbzMMEpNpqhKK3gkqCmncar84plbmRzdHJlYW0KZW5kb2JqCjExIDAgb2JqCjw8IC9GaWx0ZXIgL0ZsYXRlRGVjb2RlIC9MZW5ndGggMTQ0ID4+CnN0cmVhbQpD92lHeJJUMicyiD1uBz7xGZbDwkRYcRqIs4p651eog/VewxAZihVh2MHcYkmOS7J1lq5AOXXlBw69vlYwcXwXkifv0jBsS7fK37LTqh46zrwB6iNfiE5LDOIge1s5mN2qe8u2xl0hmaT5wtBGNDSvRVML7GfLGV+UG21Hax2fRh1I0j8iut7gpa3T/+Oh1KdlbmRzdHJlYW0KZW5kb2JqCjEyIDAgb2JqCjw8IC9GaWx0ZXIgL0ZsYXRlRGVjb2RlIC9MZW5ndGggMTEyID4+CnN0cmVhbQrb/RBof75DwgHvfp7jgWlnxMYD8DyuMEAa9SbdReg9A1rEsjqAqKijqVCYXiBXQ7HOnwrVjerje/LBhBneL3jZylOpg/WRzxrL+UnTm24YrGQVJaP2q0oWVzTxr1RyGUNNnzLMEn2Xz5bBJHH4AeVNZW5kc3RyZWFtCmVuZG9iagoxMyAwIG9iago8PCAvQ0YgPDwgL1N0ZENGIDw8IC9BdXRoRXZlbnQgL0RvY09wZW4gL0NGTSAvQUVTVjIgL0xlbmd0aCAxNiA+PiA+PiAvRmlsdGVyIC9TdGFuZGFyZCAvTGVuZ3RoIDEyOCAvTyA8NTY2ZmE4NzNlZTMzYzc5N2NkM2I5MDRmZGFkZjgxNGFmYTM0ZGY5YTM4ZjZlZDQxYjk4NGUyYzZkYTJhYTZmNT4gL1AgLTIwNTYgL1IgNCAvU3RtRiAvU3RkQ0YgL1N0ckYgL1N0ZENGIC9VIDw2MDA3YTFkYjA1MTM4NzMwNDMzN2I2MWEyMzNmYWY0MTAxMjI0NTZhOTFiYWU1MTM0MjczYTZkYjEzNGM4N2M0PiAvViA0ID4+CmVuZG9iagoxNCAwIG9iago8PCAvVHlwZSAvWFJlZiAvTGVuZ3RoIDQ4IC9GaWx0ZXIgL0ZsYXRlRGVjb2RlIC9EZWNvZGVQYXJtcyA8PCAvQ29sdW1ucyA0IC9QcmVkaWN0b3IgMTIgPj4gL1cgWyAxIDIgMSBdIC9JbmZvIDMgMCBSIC9Sb290IDEgMCBSIC9TaXplIDE1IC9JRCBbPDdmYmM1NTFkN2FhYTBmZjVmODAzMDIwMTIxNmZlZTMzPjwwNzlkYTFjODMxOWRmYWE2YmMzYmE3ZmZmOTYxZmU2MD5dIC9FbmNyeXB0IDEzIDAgUiA+PgpzdHJlYW0KeJxjYgACJkYGfgYmBgYnEGsjiMXAiJv4z/j4FxMD8zSgOsYbIGIHiNBnAACbgQZhCmVuZHN0cmVhbQplbmRvYmoKc3RhcnR4cmVmCjE4NTAKJSVFT0YK"
    private static let rc4 = "JVBERi0xLjcKJcK1wrYKJSBXcml0dGVuIGJ5IE11UERGIDEuMjguNwoKMSAwIG9iago8PC9UeXBlL0NhdGFsb2cvUGFnZXMgMiAwIFIvSW5mbzw8L1Byb2R1Y2VyPEQ1QUYzQkI3MUE5RTY5OEQzMEU5RTM4OT4+Pj4+CmVuZG9iagoKMiAwIG9iago8PC9UeXBlL1BhZ2VzL0NvdW50IDEvS2lkc1s0IDAgUl0+PgplbmRvYmoKCjMgMCBvYmoKPDw+PgplbmRvYmoKCjQgMCBvYmoKPDwvVHlwZS9QYWdlL01lZGlhQm94WzAgMCAyMCAxMF0vUm90YXRlIDAvUmVzb3VyY2VzIDMgMCBSL1BhcmVudCAyIDAgUi9Db250ZW50c1s1IDAgUl0+PgplbmRvYmoKCjUgMCBvYmoKPDwvTGVuZ3RoIDMxPj4Kc3RyZWFtCqBa9Y1Ids15UnurqW0O6dJQQTNYV7K4TOT8DbUG+eAKZW5kc3RyZWFtCmVuZG9iagoKeHJlZgowIDYKMDAwMDAwMDAwMCA2NTUzNSBmIAowMDAwMDAwMDQyIDAwMDAwIG4gCjAwMDAwMDAxMzIgMDAwMDAgbiAKMDAwMDAwMDE4NCAwMDAwMCBuIAowMDAwMDAwMjA1IDAwMDAwIG4gCjAwMDAwMDAzMTAgMDAwMDAgbiAKCnRyYWlsZXIKPDwvU2l6ZSA2L1Jvb3QgMSAwIFIvSURbPDE3M0MxOEMzOEZDMjg0QzI4M0MyODUzRkMzODIyMkMyPjxDNkQ4MDAzQ0ExMTQ0QUFERTk4NTgwRkQzMzlGODNFRj5dL0VuY3J5cHQ8PC9GaWx0ZXIvU3RhbmRhcmQvUiAzL1YgMi9MZW5ndGggMTI4L1AgLTQvRW5jcnlwdE1ldGFkYXRhIHRydWUvTzw1NjZGQTg3M0VFMzNDNzk3Q0QzQjkwNEZEQURGODE0QUZBMzRERjlBMzhGNkVENDFCOTg0RTJDNkRBMkFBNkY1Pi9VPERBMTQwQTk1RjUwNjZGOTRGMDVGRTMwNDlCMzNBQ0I4MjhCRjRFNUU0RTc1OEE0MTY0MDA0RTU2RkZGQTAxMDg+Pj4+PgpzdGFydHhyZWYKMzkwCiUlRU9GCg=="
    private static let aes = "JVBERi0xLjcKJcK1wrYKJSBXcml0dGVuIGJ5IE11UERGIDEuMjguNwoKMSAwIG9iago8PC9UeXBlL0NhdGFsb2cvUGFnZXMgMiAwIFIvSW5mbzw8L1Byb2R1Y2VyPEY1RjdBODU2NUUwNzA4ODIzRDJCMjA4MUQ0RDM2NEIyNTU0QTY3NTcwNzYwQkMyMzQ3QTk2OUQyRTZFNkI3OEY+Pj4+PgplbmRvYmoKCjIgMCBvYmoKPDwvVHlwZS9QYWdlcy9Db3VudCAxL0tpZHNbNCAwIFJdPj4KZW5kb2JqCgozIDAgb2JqCjw8Pj4KZW5kb2JqCgo0IDAgb2JqCjw8L1R5cGUvUGFnZS9NZWRpYUJveFswIDAgMjAgMTBdL1JvdGF0ZSAwL1Jlc291cmNlcyAzIDAgUi9QYXJlbnQgMiAwIFIvQ29udGVudHNbNSAwIFJdPj4KZW5kb2JqCgo1IDAgb2JqCjw8L0xlbmd0aCA0OD4+CnN0cmVhbQp/BRpJsibxAHF+HL5nxtfatcaFAoDDRmf9pPu8ZVcflA3N2sea9jwVGO7MFJJb6gIKZW5kc3RyZWFtCmVuZG9iagoKeHJlZgowIDYKMDAwMDAwMDAwMCA2NTUzNSBmIAowMDAwMDAwMDQyIDAwMDAwIG4gCjAwMDAwMDAxNzIgMDAwMDAgbiAKMDAwMDAwMDIyNCAwMDAwMCBuIAowMDAwMDAwMjQ1IDAwMDAwIG4gCjAwMDAwMDAzNTAgMDAwMDAgbiAKCnRyYWlsZXIKPDwvU2l6ZSA2L1Jvb3QgMSAwIFIvSURbPDBEQzM4MUMzOEZDMkEzQzNBRjNDQzNCN0MzOUFDMzk1PjxCNjc3Q0Q5RDk5QTFBQzgxNEM4RjVBRTEzRDlCRTJEQT5dL0VuY3J5cHQ8PC9GaWx0ZXIvU3RhbmRhcmQvUiA2L1YgNS9MZW5ndGggMjU2L1AgLTQvRW5jcnlwdE1ldGFkYXRhIHRydWUvU3RtRi9TdGRDRi9TdHJGL1N0ZENGL0NGPDwvU3RkQ0Y8PC9BdXRoRXZlbnQvRG9jT3Blbi9DRk0vQUVTVjMvTGVuZ3RoIDMyPj4+Pi9PPDAzNzhBNzIzMDUxRjA5MTIzMEVDOUE5REQ1QzFDNjA5NjJCMDQ1NzQ3REUxMjQ1OEI4NUZDMUQ3MDc0NEU2OTdGNDk2OTBGQzQ5MTBFRkIxOUQ3RkE2RUVDOERFNjc3MT4vVTxBRThGRURGQkM1QjM0MzE1NENCMTREMkMyQ0M5MEE3NEUzMEREQTA2QjQ3NjJCMzFEMDU2MjRENjlGOTI3NjA5RkY3MUE1QTEyNTE1MzNGQjU3NDFFQTRDMTk2QkE1MDU+L09FPDg2NTg0MTk1RkQ3RkU0NkY4MUUyMjEwMUVFRjA0QjNGRTY2QUQ5OEM2OUJBMTY4MzFCOEM4NjgyOEI2QzE5Mjc+L1VFPENGQTU0MTRFOURBOTk1N0U4MEQ3OUJBNUZCRDgzNDNDMDFGODk3MTNGMUQ0MzkxQkQzOEQ4QzE4NDQwQjY0ODA+L1Blcm1zPDAxRDBDMkMwMDQzNzkxMUQzOTQyRjY4ODY0Q0RCOUVFPj4+Pj4Kc3RhcnR4cmVmCjQ0NwolJUVPRgo="
}
