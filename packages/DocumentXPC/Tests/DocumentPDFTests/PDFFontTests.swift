import DocumentPDF
import Foundation
import XCTest

final class PDFFontTests: XCTestCase {
    private func check(_ font: String, file: String, text: String, subset: String = "", _ more: [(String, [UInt8]?)] = [], line: UInt = #line) throws {
        let resources = "/Font<</F<</Type/Font/BaseFont/T/FontDescriptor<</Type/FontDescriptor/FontName/T/Flags 32/FontFile\(file) 5 0 R>>\(font)>>>>"
        let wide = "/Font<</F<</Type/Font/Subtype/Type0/BaseFont/T/Encoding/Identity-H/DescendantFonts[<</Type/Font/BaseFont/T/CIDSystemInfo<<>>/DW 1000/FontDescriptor<</FontName/T/FontFile\(file) 5 0 R>>\(font)>>]>>>>"
        let program = try XCTUnwrap(Data(base64Encoded: subset), line: line), objects: [(String, [UInt8]?)] = [("<<\(file == "3" ? "/Subtype\(font.contains("CID") ? "/CIDFontType0C" : "/Type1C")" : "")>>", Array(program))]
        let data = PDFSample.file("BT /F 20 Tf \(text) Tj ET", resources: text.hasPrefix("<") ? wide : resources, objects + more)
        try PDFSample.check(data, [(4, 10, PDFSample.black), (15, 10, PDFSample.white), (24, 10, PDFSample.black), (35, 10, PDFSample.white)], line: line)
    }

    private let simple = "/Encoding/WinAnsiEncoding/FirstChar 65/LastChar 65/Widths[1000]"

    func testTypeOneFontIsDrawn() throws { try check("/Subtype/Type1" + simple, file: "", text: "(AA)", subset: Self.typeOne) }

    func testCompactFontIsDrawn() throws { try check("/Subtype/Type1" + simple, file: "3", text: "(AA)", subset: Self.compact) }

    func testCompactFontClipsTheLastCharStringToTheFile() throws {
        var program = try XCTUnwrap(Data(base64Encoded: Self.compact))
        program[57] = 255 // The last CharStrings INDEX offset extends past the file, but the glyph is complete.
        try check("/Subtype/Type1" + simple, file: "3", text: "(AA)", subset: program.base64EncodedString())
    }

    func testCompactFontWithKeysIsDrawn() throws { try check("/Subtype/CIDFontType0", file: "3", text: "<00050005>", subset: Self.keyed) }

    func testTrueTypeFontIsDrawn() throws { try check("/Subtype/TrueType" + simple, file: "2", text: "(AA)", subset: Self.trueType) }

    func testTrueTypeFontWithKeysIsDrawn() throws {
        try check("/Subtype/CIDFontType2/CIDToGIDMap/Identity", file: "2", text: "<00010001>", subset: Self.trueType)
        try check("/Subtype/CIDFontType2/CIDToGIDMap 6 0 R", file: "2", text: "<00050005>", subset: Self.trueType, [("<<>>", [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1])])
    }

    func testDamagedFontsAreReplaced() throws {
        for (kind, key, program) in [("Type1", "", Self.typeOne), ("Type1", "3", Self.compact), ("TrueType", "2", Self.trueType)] {
            let whole = Array(try XCTUnwrap(Data(base64Encoded: program)))
            for count in stride(from: 0, to: whole.count, by: 7) {
                let font = "/Font<</F<</Subtype/\(kind)/BaseFont/T/FontDescriptor<</FontFile\(key) 5 0 R>>\(simple)>>>>"
                let data = PDFSample.file("BT /F 20 Tf (A) Tj ET 1 0 0 rg 30 0 10 20 re f", resources: font, [("<</Subtype/Type1C>>", Array(whole.prefix(count)))])
                try PDFSample.check(data, [(35, 10, PDFSample.red)])
            }
        }
    }

    func testLengthsOfTypeOneFontsAreChecked() throws {
        var key: UInt16 = 55665
        let secret = "xxxx/CharStrings 1 dict /A 9223372036854775806 RD abc ND".utf8.map { byte -> UInt8 in
            let code = byte ^ UInt8(key >> 8)
            key = (key &+ UInt16(code)) &* 52845 &+ 22719
            return code
        }
        let font = "/Font<</F<</Subtype/Type1/BaseFont/T/FontDescriptor<</FontFile 5 0 R>>\(simple)>>>>"
        let data = PDFSample.file("BT /F 20 Tf (A) Tj ET", resources: font, [("<<>>", Array("%!PS\n/Encoding StandardEncoding def eexec ".utf8) + secret)])
        try PDFSample.check(data, [(4, 10, PDFSample.black), (15, 10, PDFSample.black), (25, 10, PDFSample.white)])
    }

    private static let typeOne = "JSFQUy1BZG9iZUZvbnQtMS4wOiBUCjExIGRpY3QgYmVnaW4gL0ZvbnRJbmZvIDEgZGljdCBkdXAgYmVnaW4gZW5kIHJlYWRvbmx5IGRlZiAvRm9udE5hbWUgL1QgZGVmIC9QYWludFR5cGUgMCBkZWYgL0ZvbnRUeXBlIDEgZGVmIC9Gb250TWF0cml4IFswLjAwMSAwIDAgMC4wMDEgMCAwXSByZWFkb25seSBkZWYgL0VuY29kaW5nIFN0YW5kYXJkRW5jb2RpbmcgZGVmIC9Gb250QkJveCB7MCAwIDEwMDAgMTAwMH0gcmVhZG9ubHkgZGVmIGN1cnJlbnRkaWN0IGVuZApjdXJyZW50ZmlsZSBlZXhlYwrYBU2oFSPSMYhI6xPHNYz8DCAP96FKNm8LmeXgXMQWECa7XQVPdsbWJBFVn0z8J3JzhYWsdwQ1WMwcB6sBt7XdVeM1wp13x5+SOegbeS/cjpTQgcLypW1oh401uACUaq2D/8DiSB/3OB/wHV90j1tG0pv1r7C5zxi1o44iCkvsTPEBnLoMbjj75zRSFnxd/4wHa10iGElQ3lHwSL1ajGVcHvpx5ilIndrkyUkKOK+TZ3qhjhDqP+7wQ3E71FFdMdWCPfL/diKTEtDufxN/rbR1CGq7tIvBUpEosHZnULz52sBxR4aSCBTl2zKBHLArI+ySuu9dW6UylRPspiXMHN/TxS9yJnrZO+QCqooE2vxFSjA4Hgd5NVuvJ5spRQY9RT4cSrNEsYcO8Cjv49Svetp+TecN2F6/va2u47AeKBedgyIy2OB7aXTMGiiLRJQdeNJcSsl+lPggUQVWsU6mNLgGVOxCOKk5jeZd/uPNkywklgZA2BvIOaCLigo7EBrxYbSNPgQv"
    private static let compact = "AQAEAgABAgABAAJUAAECAAEAGB0AAAAuDx0AAAAxER0AAAAGHQAAAEUSAAAAAAAAIgACAgABAAIADA6LFviI+nz8iAYO+nwU+nwV"
    private static let keyed = "AQAEAgABAgABAAJUAAECAAEAKfgb+ByLDB4dAAAABgwiHQAAAFMPHQAAAFYRHQAAAHMMJB0AAABwDCUAAgIAAQAGAA5BZG9iZUlkZW50aXR5AAAAAAUAAgIAAQACAAwOixb4iPp8/IgGDvp8FPp8FQAAAAABAgABAAwdAAAABh0AAABqEg=="
    private static let trueType = "AAEAAAAHAEAAAgAwY21hcAAMAHQAAAB8AAAALGdseWYE6gTsAAAAqAAAACJoZWFkYQdEzQAAAMwAAAA2aGhlYQXdA+sAAAEEAAAAJGhtdHgH0AAAAAABKAAAAAhsb2NhABEAAAAAATAAAAAGbWF4cAAEAAYAAAE4AAAAIAAAAAEAAwABAAAADAAEACAAAAAEAAQAAQAAAEH//wAAAEH////AAAEAAAAAAAEAAAAAAfQD6AADAAABAQEBAAAAAAH0AAAAAAPoAAD8GAAAAAEAAAABAAAAAAAAXw889QAAA+gAAAAAAAAAAAAAAAAAAAAAAAAAAAH0A+gAAAAIAAIAAAAAAAAAAQAAA+gAAAAAA+gAAAAAAfQAAQAAAAAAAAAAAAAAAAAAAAID6AAAA+gAAAAAAAAAEQAAAAEAAAACAAQAAQAAAAAAAgAAAAAAAAAAAAAAAAAAAAA="
}
