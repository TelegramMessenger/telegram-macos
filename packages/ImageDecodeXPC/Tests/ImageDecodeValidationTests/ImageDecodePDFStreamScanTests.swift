import Foundation
import ImageDecodeValidation
import XCTest

final class ImageDecodePDFStreamScanTests: XCTestCase {
    private func streamObject(_ dictionary: String, body: String = "abc", lineEnding: String = "\n") -> Data {
        Data("1 0 obj\n<< \(dictionary) >>\nstream\(lineEnding)\(body)\nendstream\nendobj\n".utf8)
    }

    private func structure(_ dictionary: String, body: String = "abc", lineEnding: String = "\n", file: StaticString = #filePath, line: UInt = #line) throws -> ImageDecodePDFStreamScan.Structure {
        let scan = try XCTUnwrap(ImageDecodePDFStreamScan(streamObject(dictionary, body: body, lineEnding: lineEnding)), file: file, line: line)
        return try XCTUnwrap(scan.structures.first, file: file, line: line)
    }

    func testOrdinaryStreamLeavesBytesUnchanged() throws {
        let data = streamObject("/Length 3")
        let scan = try XCTUnwrap(ImageDecodePDFStreamScan(data))
        XCTAssertEqual(scan.hidden, data)
        XCTAssertTrue(scan.structures.isEmpty)
        XCTAssertFalse(ImageDecodePDFStreamScan.hidesFilter(in: scan.hidden))
        XCTAssertFalse(scan.hides(within: 0 ..< data.count))
    }

    func testDirectFlateNameIsHiddenInPlace() throws {
        let data = streamObject("/Length 3 /Filter /FlateDecode")
        let scan = try XCTUnwrap(ImageDecodePDFStreamScan(data))
        var expected = data
        let marker = try XCTUnwrap(data.range(of: Data("/Filter".utf8)))
        expected.replaceSubrange(marker, with: Data("/FilteX".utf8))
        XCTAssertEqual(scan.hidden, expected)
        XCTAssertFalse(ImageDecodePDFStreamScan.hidesFilter(in: data))
        XCTAssertTrue(ImageDecodePDFStreamScan.hidesFilter(in: scan.hidden))
        let nameStart = marker.lowerBound + 1
        XCTAssertTrue(scan.hides(within: nameStart ..< nameStart + 6))
        XCTAssertFalse(scan.hides(within: 0 ..< nameStart))
        XCTAssertFalse(scan.hides(within: nameStart + 6 ..< data.count))
    }

    func testObjectStreamStructureKeepsFilterKindLengthAndBodyStart() throws {
        for (lineEnding, width) in [("\n", 1), ("\r\n", 2), ("\r", 1)] {
            let dictionary = "/Type /ObjStm /Length 3 /Filter /FlateDecode"
            let data = streamObject(dictionary, lineEnding: lineEnding)
            let scan = try XCTUnwrap(ImageDecodePDFStreamScan(data), lineEnding)
            let structure = try XCTUnwrap(scan.structures.first, lineEnding)
            let keyword = try XCTUnwrap(data.range(of: Data("stream".utf8)))
            XCTAssertEqual(structure.start, keyword.upperBound + width, lineEnding)
            XCTAssertEqual(structure.filter, .flate, lineEnding)
            XCTAssertEqual(structure.length, 3, lineEnding)
            XCTAssertEqual(scan.hidden[keyword.upperBound + width], UInt8(ascii: "a"), lineEnding)
        }
    }

    func testFilterClassificationRejectsMultipleIndirectAndUnknownFilters() throws {
        let cases: [(String, ImageDecodePDFStreamScan.Filter)] = [
            ("", .none),
            ("/Filter /FlateDecode", .flate),
            ("/Filter /Fl", .flate),
            ("/Filter /DCTDecode", .other),
            ("/Filter [/FlateDecode]", .flate),
            ("/Filter [/FlateDecode /FlateDecode]", .other),
            ("/Filter [/FlateDecode /DCTDecode]", .other),
            ("/Filter 2 0 R", .other),
            ("/Filter 2 0 R /Filter /FlateDecode", .other),
        ]
        for (filter, expected) in cases {
            let value = try structure("/Type /XRef \(filter)")
            XCTAssertEqual(value.filter, expected, filter)
        }
    }

    func testEscapedAndNestedFilterNamesDoNotBecomeDirectFlate() throws {
        for dictionary in [
            "/Fi#6cter /FlateDecode",
            "/Filter << /FlateDecode >>",
            "/Filter /FlateDecode /DecodeParms 2 0 R",
            "/Filter /FlateDecode /DP << /Columns 513 >>",
        ] {
            let value = try structure("/Type /ObjStm \(dictionary)")
            XCTAssertEqual(value.filter, .other, dictionary)
        }
    }

    func testEscapedStructureNamesAreRecognized() throws {
        let value = try structure("/Type /Obj#53tm /Length 3")
        XCTAssertEqual(value.filter, .none)
        XCTAssertEqual(value.length, 3)
    }

    func testFilterTokensInsideStringsAndCommentsDoNotCount() throws {
        let value = try structure("/Type /ObjStm /Note ( /Filter /DCTDecode ) /Filter /FlateDecode % /Filter /DCTDecode\n")
        XCTAssertEqual(value.filter, .flate)
    }

    func testLengthsComeOnlyFromSingleDirectNumbers() throws {
        XCTAssertEqual(try structure("/Type /ObjStm /Length 12").length, 12)
        XCTAssertNil(try structure("/Type /ObjStm /Length 2 0 R").length)
        XCTAssertNil(try structure("/Type /ObjStm /Length /Unknown").length)
    }

    func testEncodedBytesUseDeclaredLengthAndStreamTerminator() throws {
        let data = streamObject("/Type /ObjStm /Length 2", body: "abcdef")
        let scan = try XCTUnwrap(ImageDecodePDFStreamScan(data))
        let structure = try XCTUnwrap(scan.structures.first)
        XCTAssertEqual(ImageDecodePDFStreamScan.encodedBytes(structure, in: data), 7)
        let unterminated = Data("1 0 obj\n<< /Type /ObjStm /Length 500 >>\nstream\nabc".utf8)
        let openScan = try XCTUnwrap(ImageDecodePDFStreamScan(unterminated))
        let openStructure = try XCTUnwrap(openScan.structures.first)
        XCTAssertEqual(ImageDecodePDFStreamScan.encodedBytes(openStructure, in: unterminated), unterminated.count - openStructure.start)
    }

    func testMalformedObjectsAreRejected() {
        for text in [
            "<< /Length 3 >>\nstream\nabc",
            "1 0 obj\n<< /Length 3 >>\nstream abc",
            "1 0 obj\n<< /Length 3 >>\nstream\tabc",
            "1 0 obj\n< /Length 3 >>\nstream\nabc",
            "1 0 obj\n<< /Length (abc >>\nstream\nabc",
        ] {
            XCTAssertNil(ImageDecodePDFStreamScan(Data(text.utf8)), text)
        }
    }

    func testBytesThatDoNotFormStreamSyntaxAreIgnored() throws {
        for text in [
            "1 0 obj\n<< /Length 3 >>\nstream",
            "1 0 obj\n<< /Length 3 >>\nstream\nabc",
            "1 0 obj\n<< /Length 3 >\nstream\nabc",
            "plain stream text",
        ] {
            let scan = try XCTUnwrap(ImageDecodePDFStreamScan(Data(text.utf8)), text)
            XCTAssertTrue(scan.structures.isEmpty)
        }
    }

    func testStreamTokensInsideBodiesDoNotStartDictionaries() throws {
        let first = streamObject("/Length 20 /Filter /FlateDecode", body: "abc stream xyz")
        let scan = try XCTUnwrap(ImageDecodePDFStreamScan(first))
        XCTAssertEqual(scan.hidden.range(of: Data("/FilteX".utf8)) != nil, true)
        XCTAssertTrue(scan.structures.isEmpty)
    }

    private func hidden(_ text: String) -> Data { Data(text.replacingOccurrences(of: "/Filter", with: "/FilteX").utf8) }

    func testStreamKeywordIsFoundAtEveryDistance() throws {
        for before in 0 ..< 13 {
            for after in 0 ..< 13 {
                let first = "1 0 obj\n<< /Filter /Fl >>" + String(repeating: " ", count: before) + "stream\n" + String(repeating: "x", count: after)
                let text = first + "\nendstream\nendobj\n2 0 obj\n<< /Filter /DCTDecode >>\nstream\nabc\nendstream\nendobj\n"
                let scan = try XCTUnwrap(ImageDecodePDFStreamScan(Data(text.utf8)), text)
                XCTAssertEqual(scan.hidden, hidden(text), text)
            }
        }
    }

    func testPartsOfTheKeywordBeforeItDoNotHideIt() throws {
        for part in ["s", "st", "str", "stre", "strea", "stream", "tream", "eam", "am", "m", "sst", "strstr", "streastrea", "ssssss", "mmmmmm", "Stream", "stxeam", "strexm", "xtream", "\u{e9}m"] {
            for space in 0 ..< 6 {
                let text = "1 0 obj\n<< /Filter /Fl >> %" + String(repeating: " ", count: space) + part + "\nstream\n\(part)\nendstream\nendobj\n"
                let scan = try XCTUnwrap(ImageDecodePDFStreamScan(Data(text.utf8)), text)
                XCTAssertEqual(scan.hidden, hidden(text), text)
            }
        }
    }

    func testWordsLikeTheKeywordDoNotStartStreams() throws {
        for word in ["xtream", "sxream", "stxeam", "strxam", "strexm", "streax", "Stream", "system", "stream"] {
            for space in 0 ..< 6 {
                let text = String(repeating: " ", count: space) + "1 0 obj\n<< /Filter /Fl >>\n\(word)\nabc\nendstream\nendobj\n"
                let scan = try XCTUnwrap(ImageDecodePDFStreamScan(Data(text.utf8)), text)
                XCTAssertEqual(scan.hidden, word == "stream" ? hidden(text) : Data(text.utf8), text)
            }
        }
    }

    func testEveryStreamOfADocumentIsRead() throws {
        var text = "%PDF-1.5\n", starts: [Int] = []
        for index in 1 ... 40 {
            let structure = index % 3 == 0
            text += "\(index) 0 obj\n<< " + (structure ? "/Type /ObjStm /Length \(index)" : "/Length \(index)") + " /Filter /FlateDecode >>\r\nstream\r\n"
            if structure { starts.append(text.utf8.count) }
            text += String(repeating: "stream ", count: index % 5) + "\r\nendstream\r\nendobj\r\n"
        }
        let scan = try XCTUnwrap(ImageDecodePDFStreamScan(Data(text.utf8)))
        XCTAssertEqual(scan.structures.map(\.start), starts)
        XCTAssertEqual(scan.structures.map(\.length), stride(from: 3, through: 39, by: 3).map { $0 })
        XCTAssertEqual(scan.structures.map(\.filter), starts.map { _ in .flate })
        XCTAssertEqual(scan.hidden.filter { $0 == UInt8(ascii: "X") }.count, 27)
        XCTAssertEqual(scan.hidden.count, text.utf8.count)
    }

    func testSliceOfALargerFileIsReadFromItsOwnStart() throws {
        let data = streamObject("/Type /ObjStm /Length 3 /Filter /Fl") + streamObject("/Filter /Fl")
        for extra in 1 ... 7 {
            let slice = (Data(repeating: UInt8(ascii: "s"), count: extra) + data + Data("tream".utf8)).dropFirst(extra).dropLast(5)
            XCTAssertEqual(slice.startIndex, extra)
            let scan = try XCTUnwrap(ImageDecodePDFStreamScan(slice)), whole = try XCTUnwrap(ImageDecodePDFStreamScan(data))
            XCTAssertEqual(scan.hidden, whole.hidden)
            XCTAssertEqual(scan.hidden.startIndex, 0)
            XCTAssertEqual(scan.structures, whole.structures)
        }
    }

    func testDataShorterThanTheKeywordHasNoStreams() throws {
        for text in ["", "m", "strea", "tream", "stream", "xstream"] {
            let scan = try XCTUnwrap(ImageDecodePDFStreamScan(Data(text.utf8)), text)
            XCTAssertEqual(scan.hidden, Data(text.utf8))
            XCTAssertTrue(scan.structures.isEmpty)
        }
    }
}
