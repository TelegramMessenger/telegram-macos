@testable import DocumentPDF
import Foundation
import XCTest

final class PDFLimitTests: XCTestCase {
    private let rest = " 1 0 0 rg 30 0 10 20 re f", image = "/XObject<</I 5 0 R>>", draw = "q 20 0 0 20 0 0 cm /I Do Q"
    private let shading = "/Shading<</S<</ShadingType 2/ColorSpace/DeviceGray/Coords[0 0 40 0]/Function 5 0 R>>>>"
    private let type0Font = "/Font<</F<</Subtype/Type0/BaseFont/T/Encoding 5 0 R/DescendantFonts[<</Subtype/CIDFontType2/BaseFont/T>>]>>>>"
    private let program = Array("{ \(String(repeating: "2 copy mul sin exch cos add dup ", count: 700)) pop pop 0.5 }".utf8)

    private func checkRest(_ data: Data, line: UInt = #line) throws { try PDFSample.check(data, [(35, 10, PDFSample.red)], line: line) }

    private func checkWork(_ data: Data, looks: Int = 3, line: UInt = #line) throws {
        var isDrawing = false, count = 0
        let document = try XCTUnwrap(PDFSample.open(data) {
            count += isDrawing ? 1 : 0
            return count >= looks
        }, line: line)
        isDrawing = true
        XCTAssertNil(document.pixels(ofPage: 0, width: 40, height: 20), line: line)
        XCTAssertEqual(count, looks, line: line)
    }

    private func big(_ value: Int) -> [UInt8] { (0 ..< 4).map { UInt8(truncatingIfNeeded: value >> (24 - $0 * 8)) } }

    private func scan(_ parts: [(kind: UInt8, body: [UInt8])]) -> (String, [UInt8]?) {
        var bytes: [UInt8] = []
        for (index, part) in parts.enumerated() {
            bytes += big(index)
            bytes += [part.kind, 0, 1]
            bytes += big(part.body.count)
            bytes += part.body
        }
        return ("<</Subtype/Image/Width 64/Height 64/ColorSpace/DeviceGray/BitsPerComponent 1/Filter/JBIG2Decode>>", bytes)
    }

    private func sheet(_ side: Int) -> (kind: UInt8, body: [UInt8]) { (48, big(side) + big(side) + zeros(11)) }

    private func zeros(_ count: Int) -> [UInt8] { [UInt8](repeating: 0, count: count) }

    func testLargeNumbersInColorsAndPictures() throws {
        let indexed = "/ColorSpace<</C[/Indexed/DeviceRGB 1<000000FFFFFF>]>>"
        for index in ["1000000000000000000000", "-1000000000000000000000", "9223372036854775807"] { try checkRest(PDFSample.file("/C cs \(index) sc 0 0 20 20 re f" + rest, resources: indexed)) }
        let flat = [("<</Subtype/Image/Width 1/Height 16/ColorSpace/DeviceGray/BitsPerComponent 8>>", [UInt8](repeating: 9, count: 16) as [UInt8]?)]
        try checkRest(PDFSample.file("q 40 0 0 .00000000000000001 0 9.5 cm /I Do Q" + rest, resources: image, flat))
        for size in ["/Width 9223372036854775807/Height 9223372036854775807", "/Width 4294967296/Height 4294967296", "/Width -5/Height 5", "/Width 0/Height 1"] {
            try checkRest(PDFSample.file(draw + rest, resources: image, [("<</Subtype/Image\(size)/ColorSpace/DeviceGray/BitsPerComponent 8>>", [0])]))
        }
    }

    func testLargeNumbersInPatternsAndFunctions() throws {
        for (step, matrix) in [("9", "[.1 0 0 .1 1\(String(repeating: "0", count: 308)) 0]"), (".\(String(repeating: "0", count: 299))1", "[1 0 0 1 0 0]")] {
            let tile = [("<</PatternType 1/PaintType 1/TilingType 1/BBox[0 0 9 9]/XStep \(step)/YStep \(step)/Resources<<>>/Matrix\(matrix)>>", Array("0 0 1 1 re f".utf8) as [UInt8]?)]
            try checkRest(PDFSample.file("/Pattern cs /P scn 0 0 20 20 re f /DeviceRGB cs" + rest, resources: "/Pattern<</P 5 0 R>>", tile))
        }
        let sampled = "<</FunctionType 0/Domain[0 1 0 1 0 1 0 1 0 1]/Range[0 1]/BitsPerSample 1/Size[65536 65536 65536 65536 65536]>>"
        try checkRest(PDFSample.file("/S sh" + rest, resources: shading, [(sampled, [0, 0, 0, 0])]))
    }

    func testLargeNumbersInFonts() throws {
        let text = "BT /F 20 Tf (A) Tj ET" + rest, widths = String(repeating: "5 ", count: 300), large = ["9223372036854774784", "9223372036854775807", "-9223372036854775808"]
        for number in large {
            try checkRest(PDFSample.file(text, resources: "/Font<</F<</Subtype/Type1/BaseFont/T/FirstChar \(number)/Widths[\(widths)]>>>>"))
            for (keys, encoding, map) in [("/W[\(number)[\(widths)]]", "/Identity-H", ""), ("/W[0 \(number) 5]/W2[\(number)[5 5 5]]", "/Identity-V", ""), ("", "/Identity-H", "1 beginbfrange \(number) 9000000000000000000 [<0041>] endbfrange"), ("", "5 0 R", "1 begincodespacerange <0000> <FFFF> endcodespacerange 1 begincidrange <0000> <FFFF> \(number) endcidrange")] {
                let font = "/Font<</F<</Subtype/Type0/BaseFont/T/Encoding\(encoding)/ToUnicode 5 0 R/DescendantFonts[<</Subtype/CIDFontType2/BaseFont/T\(keys)>>]>>>>"
                let data = PDFSample.file(text, resources: font.replacingOccurrences(of: "Encoding5", with: "Encoding 5"), [("<<>>", Array(map.utf8))])
                try checkRest(data)
                XCTAssertNotNil(PDFSample.open(data)?.text(ofPage: 0))
            }
        }
    }

    func testLargeNumbersInTheTableOfObjects() throws {
        for number in ["9223372036854774784", "9223372036854775807", "-9223372036854775808"] {
            try checkRest(Data(repeating: 32, count: 200) + PDFSample.file(rest, trailer: "/Prev \(number)"))
            try checkRest(Data(repeating: 32, count: 200) + PDFSample.file(rest, trailer: "/XRefStm \(number)"))
            let text = String(decoding: PDFSample.file(rest), as: UTF8.self).components(separatedBy: "startxref")[0]
            try checkRest(Data(repeating: 32, count: 200) + Data("\(text)startxref\n\(number)\n%%EOF".utf8))
        }
    }

    func testLargeNumbersInScans() throws {
        let symbols = PDFSample.bytes("00010000000800000008fffffffda7dffffff6bf7fffffdafdffffff6bf7fffffdafdffffff6bf7fffffdafdffffff6bf7fffffdafe00200")
        let table = PDFSample.bytes("0e0000000000000042010100c08050301c10090502c180d0703c20110904c28150b05c30190d06c381d0f07c40211108c48251309c5029150ac582d170bc6031190cc68351b0dc70391d0ec783d1f0fc7e3f1f8fcfc0")
        for part in [(kind: UInt8(0), body: symbols), (kind: 53, body: table), sheet(0xffff_ffff)] {
            try checkRest(PDFSample.file(draw + rest, resources: image, [scan([sheet(64), part])]))
        }
    }

    func testPagesAndFunctionsThatHoldThemselves() throws {
        let pages = String(decoding: PDFSample.file(rest, [("[<</Kids 5 0 R>><</Kids 5 0 R>>3 0 R]", nil)]), as: UTF8.self).replacingOccurrences(of: "/Kids[3 0 R]", with: "/Kids 5 0 R ")
        XCTAssertNotNil(PDFSample.open(Data(pages.utf8)))
        let joined = "<</FunctionType 3/Domain[0 1]/Bounds[]/Encode[0 1]/Functions[\(String(repeating: "5 0 R ", count: 60))]>>"
        try checkRest(PDFSample.file("/S sh" + rest, resources: shading, [(joined, nil)]))
    }

    func testStreamsWhoseLengthIsInTheNextStream() throws {
        let chain = (5 ..< 20000).map { ("<</Length \($0 + 1) 0 R>>\nstream\nx\nendstream", nil as [UInt8]?) }
        try checkRest(PDFSample.file("/I Do" + rest, resources: image, chain))
    }

    func testRepairIsNotQuadratic() throws {
        let page = String(decoding: PDFSample.file(rest), as: UTF8.self).components(separatedBy: "xref\n0")[0]
        try checkRest(Data((page + String(repeating: "9 0 obj <</Length 5>>\nstream\n", count: 30000)).utf8))
        XCTAssertNil(PDFSample.open(Data(("%PDF-1.7\n" + String(repeating: "trailer<<", count: 100_000)).utf8)))
        XCTAssertNil(PDFSample.open(Data(("%PDF-1.7\n" + String(repeating: "1 %", count: 300_000)).utf8)))
    }

    func testStreamsWithoutAnEndAreCounted() {
        var looks = 0
        let objects = (1 ... 30000).map { "\($0) 0 obj<<>>stream\nx endobj\n" }.joined()
        XCTAssertNil(PDFSample.open(Data(("%PDF-1.7\n" + objects).utf8)) {
            looks += 1
            return looks >= 20
        })
        XCTAssertEqual(looks, 20)
    }

    func testLongNamesAndListsAreCut() throws {
        let name = "/" + String(repeating: "a", count: 1 << 20)
        try checkRest(PDFSample.file(String(repeating: "/F 1 Tf ", count: 300) + rest, resources: "/Font<</F<</Subtype/Type1/BaseFont 5 0 R>>>>", [(name, nil)]))
        let glyphs = "/Font<</F<</Subtype/Type3/FontMatrix[1 0 0 1 0 0]/CharProcs<</b 4 0 R>>/Encoding<</Differences[65 5 0 R]>>>>>>"
        try checkRest(PDFSample.file("BT /F 1 Tf (\(String(repeating: "A", count: 30000))) Tj ET" + rest, resources: glyphs, [(name, nil)]))
        let filters = [("<</Subtype/Form/BBox[0 0 9 9]/Filter 6 0 R>>", [0] as [UInt8]?), ("[\(String(repeating: "/ ", count: 1 << 19))]", nil)]
        try checkRest(PDFSample.file(String(repeating: "/I Do ", count: 3000) + rest, resources: image, filters))
        let shades = "/Shading<</S<</ShadingType 2/ColorSpace/DeviceGray/Coords[0 0 1 1]/Function 6 0 R>>>>", part = "<</FunctionType 3/Domain[0 1]/Encode 5 0 R/Bounds"
        let parts = [("[\(String(repeating: "0 ", count: 1 << 19))]", nil as [UInt8]?), ("\(part)[\(String(repeating: "0 ", count: 399))]/Functions[\(String(repeating: "7 0 R ", count: 400))]>>", nil), ("\(part)[]/Functions[8 0 R]>>", nil), ("<</FunctionType 2/Domain[0 1]/N 1>>", nil)]
        try checkRest(PDFSample.file("/S sh" + rest, resources: shades, parts))
        let head = String(repeating: "a", count: 127)
        for (body, expected) in [("\(head)#42#43\(name.dropFirst())", head + "B"), ("\(head)x#42rest", head + "x"), ("\(head)#C3#A9", head + "\u{FFFD}")] {
            var lexer = PDFLexer(Array("/\(body) 1".utf8))
            XCTAssertEqual(lexer.next()?.name, expected)
            XCTAssertEqual(lexer.next()?.integer, 1)
        }
    }

    func testFormsThatDrawThemselvesAreDrawnOnce() throws {
        let twice = [("<</Subtype/Form/BBox[0 0 40 20]/Resources<</XObject<</I 5 0 R>>>>>>", Array("/I Do /I Do 0 1 0 rg 0 0 20 20 re f".utf8) as [UInt8]?)]
        try PDFSample.check(PDFSample.file("/I Do" + rest, resources: image, twice), [(10, 10, PDFSample.green), (35, 10, PDFSample.red)])
    }

    func testNegativeCharacters() throws {
        let map = "1 begincodespacerange <00> <FF> endcodespacerange 1 begincidchar <41> -5 endcidchar"
        let data = PDFSample.file("BT /F 20 Tf (A) Tj ET" + rest, resources: type0Font, [("<</UseCMap/GBK-EUC-H>>", Array(map.utf8))])
        try checkRest(data)
        XCTAssertNotNil(PDFSample.open(data)?.text(ofPage: 0))
    }

    func testCodesWithoutBytes() throws {
        for range in ["<> <>", "<00> <>", "<> <FFFF>", "<0000000000> <FFFFFFFFFF>"] {
            try checkRest(PDFSample.file("BT /F 20 Tf (AB) Tj ET" + rest, resources: type0Font, [("<<>>", Array("1 begincodespacerange \(range) endcodespacerange".utf8))]))
        }
    }

    func testFunctionsAreCounted() throws {
        let function = [("<</FunctionType 4/Domain[0 1 0 1]/Range[0 1]>>", program as [UInt8]?)]
        try checkWork(PDFSample.file(String(repeating: "/S sh ", count: 20000), resources: "/Shading<</S<</ShadingType 1/ColorSpace/DeviceGray/Function 5 0 R>>>>", function))
        try checkWork(PDFSample.file("/C cs " + String(repeating: ".3 .4 scn .1 .7 scn ", count: 20000), resources: "/ColorSpace<</C[/DeviceN[/A/B]/DeviceGray 5 0 R]>>", function))
    }

    func testStreamsWithoutFiltersAreCounted() throws {
        try checkWork(PDFSample.file(String(repeating: "/I Do ", count: 2000), resources: image, [("<</Subtype/Form/BBox[0 0 9 9]>>", [UInt8](repeating: 32, count: 1 << 20))]))
    }

    func testExtraScansOfPhotosAreCounted() throws {
        var photo: [UInt8] = [0xff, 0xd8, 0xff, 0xdb, 0, 67, 0]
        photo += [UInt8](repeating: 1, count: 64)
        photo += [0xff, 0xc2, 0, 11, 8, 8, 0, 8, 0, 1, 1, 0x11, 0, 0xff, 0xc4, 0, 20, 0, 1]
        photo += zeros(15) + [0]
        for _ in 0 ..< 2000 { photo += [0xff, 0xda, 0, 8, 1, 1, 0, 0, 0, 0] }
        photo += [0xff, 0xd9]
        try checkWork(PDFSample.file(draw, resources: image, [("<</Subtype/Image/Width 2048/Height 2048/ColorSpace/DeviceGray/BitsPerComponent 8/Filter/DCTDecode>>", photo)]))
    }

    func testMasksDoNotMakePicturesLarger() throws {
        let objects = ["/Width 60000/Height 1/SMask 6 0 R", "/Width 1/Height 60000"].map { ("<</Subtype/Image\($0)/ColorSpace/DeviceGray/BitsPerComponent 8>>", zeros(60000) as [UInt8]?) }
        try checkRest(PDFSample.file(draw + rest, resources: image, objects))
    }

    func testPicturesWithoutDataAreCounted() throws {
        let objects = [("<</Subtype/Image/Width 16000/Height 16000/ColorSpace/DeviceCMYK/BitsPerComponent 16>>", [] as [UInt8]?)]
        try checkRest(PDFSample.file(draw + rest, resources: image, objects))
    }

    func testRegionsOfScansAreCounted() throws {
        var region = big(4000) + big(4000) + zeros(10)
        region += [3, 0xff, 0xfd, 0xff, 2, 0xfe, 0xfe, 0xfe]
        region += zeros(9)
        let regions = Array(repeating: (kind: UInt8(38), body: region), count: 2000), sheets = Array(repeating: sheet(8000), count: 2000)
        for parts in [[sheet(4000)] + regions, sheets] { try checkWork(PDFSample.file(draw, resources: image, [scan(parts)])) }
    }

    func testLongPathsAndTextsAreCounted() throws {
        try checkWork(PDFSample.file("0 0 m " + String(repeating: "0 300000 40 -300000 40 0 c 0 300000 40 -300000 0 0 c ", count: 20000) + "S"))
        try checkWork(PDFSample.file("BT /F 1 Tf (\(String(repeating: "A", count: 1 << 21))) Tj ET", resources: "/Font<</F<</Subtype/Type1/BaseFont/T>>>>"))
    }

    func testCancelledFilesStop() throws {
        XCTAssertNil(PDFSample.open(PDFSample.file(rest)) { true })
        var isCancelled = false
        let document = try XCTUnwrap(PDFSample.open(PDFSample.file(rest)) { isCancelled })
        XCTAssertNotNil(document.pixels(ofPage: 0, width: 40, height: 20))
        isCancelled = true
        XCTAssertNil(PDFSample.open(PDFSample.file(rest)) { isCancelled })
    }

    func testASCII85Limit() {
        let budget = PDFBudget(1 << 20) { false }
        let cases: [(String, Int, [UInt8]?)] = [
            ("z", 3, nil), ("!!!!!", 3, nil), ("z", 4, [0, 0, 0, 0]),
            ("!!", 0, nil), ("!!", 1, [0]), ("", -1, nil), ("z!!!!", 6, nil), ("z!!", 4, nil),
            ("9jqo^", 4, Array("Man ".utf8)), ("9jqo^", 3, nil)]
        for (input, limit, expected) in cases {
            XCTAssertEqual(PDFFilters.unpack("ASCII85Decode", Array(input.utf8), [:], budget, limit), expected, "\(input) @ \(limit)")
        }
    }
}
