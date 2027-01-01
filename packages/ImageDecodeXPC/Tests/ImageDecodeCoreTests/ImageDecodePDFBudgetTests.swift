import Foundation
import ImageDecodeCore
import ImageDecodeValidation
import XCTest

final class ImageDecodePDFBudgetTests: XCTestCase {
    private final class Node {
        var entries: [(String, Tree.Value?)]
        init(_ entries: [(String, Tree.Value?)] = []) { self.entries = entries }
    }

    private final class Body {
        let dictionary: Node, image: Data?
        init(_ entries: [(String, Tree.Value?)], image: Data? = nil) { dictionary = Node(entries); self.image = image }
    }

    private struct List { let values: [Tree.Value?] }

    private struct Tree: ImageDecodePDFReader {
        typealias Value = ImageDecodePDFValue<Node, List, Body, String>
        var inflated = (length: 100, consumed: 3, complete: true)

        func identity(_ dictionary: Node) -> UInt { UInt(bitPattern: ObjectIdentifier(dictionary).hashValue) }
        func identity(_ stream: Body) -> UInt { UInt(bitPattern: ObjectIdentifier(stream).hashValue) }
        func count(_ dictionary: Node) -> Int { dictionary.entries.count }
        func count(_ list: List) -> Int { list.values.count }
        func forEach(_ dictionary: Node, _ body: (String, Value?) -> Void) {
            for (key, value) in dictionary.entries {
                switch value {
                case .missing?, .unreadable?: body(key, .null)
                default: body(key, value)
                }
            }
        }
        func value(_ dictionary: Node, _ key: String) -> Value? { dictionary.entries.first { $0.0 == key }?.1 }
        func value(_ list: List, _ index: Int) -> Value? { list.values[index] }
        func bytes(_ text: String) -> Data? { Data(text.utf8) }
        func dictionary(_ stream: Body) -> Node? { stream.dictionary }
        func rawContent(_ stream: Body) -> (content: Data, count: Int)? { nil }
        func imageContent(_ stream: Body) -> Data? { stream.image }
        func measure(_ content: Data, offset: Int, limit: Int) -> (length: Int, consumed: Int, complete: Bool) { inflated }
        func integer(_ dictionary: Node, _ key: String) -> Int? {
            guard case let .integer(value)? = value(dictionary, key) else { return nil }
            return value
        }
    }

    private typealias Entries = [(String, Tree.Value?)]
    private let input = 1000

    private func names(_ names: String...) -> Tree.Value { .array(List(values: names.map { .name($0) })) }

    private func image(_ width: Int, _ height: Int, _ entries: Entries = [], header: Data? = nil) -> Body {
        Body([("Subtype", .name("Image")), ("Width", .integer(width)), ("Height", .integer(height))] + entries, image: header)
    }

    private func bytes(_ page: Node, encoded: [(Body, Data)] = [], reader: Tree = Tree()) throws -> Int {
        let workingSet = ImageDecodeWorkingSet(budget: ImageDecodeOutputBudget(maximumBytes: ImageDecodeWorkingSet.maximumBytes))
        let streams = Dictionary(uniqueKeysWithValues: encoded.map { (reader.identity($0.0), $0.1) })
        try ImageDecodePDFBudget(reader: reader, workingSet: workingSet, inputBytes: input).reserve(page: page, encodedStreams: streams)
        return workingSet.bytes
    }

    private func bytes(_ stream: Body, encoded: Data? = nil, reader: Tree = Tree()) throws -> Int {
        try bytes(Node([("X", .stream(stream))]), encoded: encoded.map { [(stream, $0)] } ?? [], reader: reader)
    }

    private func assertLimit(_ message: String = "", line: UInt = #line, _ body: () throws -> Int) {
        XCTAssertThrowsError(try body(), message, line: line) { error in
            guard case ImageDecodeWorkingSet.Failure.limit = error else { return XCTFail("\(error)", line: line) }
        }
    }

    func testDepthAndObjectLimits() {
        func nested(_ depth: Int) -> Node { (0 ..< depth).reduce(Node()) { node, _ in Node([("N", .dictionary(node))]) } }
        XCTAssertEqual(try bytes(nested(64)), 0)
        assertLimit { try bytes(nested(65)) }
        func wide(_ count: Int) -> Node { Node([("L", .array(List(values: Array(repeating: .null, count: count))))]) }
        XCTAssertEqual(try bytes(wide(16383)), 0)
        assertLimit { try bytes(wide(16384)) }
        func lists(_ depth: Int) -> Node { Node([("L", (1 ..< depth).reduce(.array(List(values: []))) { list, _ in .array(List(values: [list])) })]) }
        XCTAssertEqual(try bytes(lists(64)), 0)
        assertLimit { try bytes(lists(65)) }
        func tail(_ count: Int) -> Node { Node([("L", .array(List(values: [.array(List(values: [.null, .null]))] + Array(repeating: .null, count: count))))]) }
        XCTAssertEqual(try bytes(tail(16380)), 0)
        assertLimit { try bytes(tail(16381)) }
        func entries(_ count: Int) -> Node { Node(Array(repeating: ("K", .integer(1)), count: count)) }
        XCTAssertEqual(try bytes(entries(16384)), 0)
        assertLimit { try bytes(entries(16385)) }
    }

    func testMissingObjectsRejectThePageUnlessAKeyMayBeNull() {
        assertLimit { try bytes(Node([("A", nil)])) }
        for value in [nil, Tree.Value.missing, .unreadable] { assertLimit { try bytes(Node([("A", .array(List(values: [.integer(1), value])))])) } }
        assertLimit { try bytes(Body([("Filter", .unreadable)])) }
        assertLimit { try bytes(Body([("F", .array(List(values: [.unreadable])))])) }
        for parameters in [Tree.Value.null, .missing] { XCTAssertEqual(try bytes(Body([("Filter", .name("RL")), ("DecodeParms", parameters)])), input * 128 * 2) }
        for key in ["DecodeParms", "DP"] { assertLimit(key) { try bytes(Body([("Filter", .name("RL")), (key, .unreadable)])) } }
        assertLimit { try bytes(Body([("Filter", .name("RL")), ("DecodeParms", .array(List(values: [.unreadable])))])) }
        XCTAssertEqual(try bytes(Node([("A", .string("a")), ("B", .name("b")), ("C", .real(1)), ("D", .boolean(true)), ("E", .null)])), 0)
    }

    func testCyclesEndAndSharedImagesAreChargedOnce() throws {
        let shared = image(4, 2), page = Node()
        page.entries = [("Self", .dictionary(page)), ("A", .stream(shared)), ("B", .array(List(values: [.stream(shared), .stream(image(4, 2))])))]
        defer { page.entries = [] }
        XCTAssertEqual(try bytes(page), 2 * (4 * 2 * 8 + input * 2))
    }

    func testResourcesOfEveryParentAreCharged() {
        let far = Node([("Resources", .dictionary(Node([("X", .stream(image(9, 9)))])))])
        let near = Node([("Resources", .dictionary(Node([("X", .stream(image(2, 2)))]))), ("Parent", .dictionary(far))])
        XCTAssertEqual(try bytes(Node([("Parent", .dictionary(Node([("Parent", .dictionary(near))])))])), (2 * 2 + 9 * 9) * 8 + input * 4)
        let loop = Node(), page = Node([("Parent", .dictionary(loop))])
        loop.entries = [("Parent", .dictionary(page))]
        defer { loop.entries = [] }
        XCTAssertEqual(try bytes(page), 0)
        func chain(_ count: Int) -> Node { (0 ..< count).reduce(Node()) { node, _ in Node([("Parent", .dictionary(node))]) } }
        XCTAssertEqual(try bytes(chain(63)), 0)
        assertLimit { try bytes(chain(64)) }
    }

    func testImageGeometryIsRequiredAndBounded() {
        XCTAssertEqual(try bytes(Body([("Subtype", .name("Image")), ("W", .integer(3)), ("H", .integer(5)), ("BPC", .integer(17))])), 3 * 5 * 24 + input * 2)
        assertLimit { try bytes(Body([("Subtype", .name("Image")), ("Height", .integer(5))])) }
        for (width, height) in [(0, 1), (1, 0), (65537, 1), (1, 65537), (8192, 8192)] { assertLimit("\(width) \(height)") { try bytes(image(width, height)) } }
        for depth in [0, 33] { assertLimit("\(depth)") { try bytes(image(1, 1, [("BitsPerComponent", .integer(depth))])) } }
        for bad in [Tree.Value.null, .string("1"), .real(1), .unreadable] {
            assertLimit("Width") { try bytes(Body([("Subtype", .name("Image")), ("Width", bad), ("W", .integer(3)), ("Height", .integer(5))])) }
            assertLimit("Height") { try bytes(Body([("Subtype", .name("Image")), ("Width", .integer(3)), ("Height", bad), ("H", .integer(5))])) }
            assertLimit("BitsPerComponent") { try bytes(image(1, 1, [("BitsPerComponent", bad), ("BPC", .integer(8))])) }
        }
    }

    func testFiltersMultiplyTheEncodedSize() {
        let cases: [(Entries, Int)] = [
            ([], 1), ([("Filter", .name("ASCIIHexDecode"))], 1), ([("Filter", .name("RL"))], 128), ([("F", .name("LZW"))], 4096),
            ([("Filter", .name("A85")), ("F", .name("LZW"))], 1), ([("Filter", names("LZW")), ("F", .name("A85"))], 4096), ([("Filter", names("AHx", "RunLengthDecode"))], 128), ([("F", names("LZWDecode"))], 4096), ([("Filter", names())], 1),
        ]
        for (index, (entries, factor)) in cases.enumerated() { XCTAssertEqual(try bytes(Body(entries)), input * factor * 2, "\(index)") }
        let rejected: [Tree.Value] = [.name("Crypt"), .name("DCTDecode"), .name("CCF"), .null, .string("Fl"), names("LZW", "LZW"), .array(List(values: [.integer(1)])), .array(List(values: Array(repeating: .name("AHx"), count: 9)))]
        for (index, filter) in rejected.enumerated() {
            assertLimit("\(index)") { try bytes(Body([("Filter", filter)])) }
            assertLimit("shadowed \(index)") { try bytes(Body([("Filter", filter), ("F", .name("AHx"))])) }
        }
    }

    func testKnownFlateStreamsAreChargedTheirMeasuredSize() {
        let flate = Body([("Filter", .name("FlateDecode"))]), data = Data("abcde".utf8)
        XCTAssertEqual(try bytes(flate), input * 1032 * 2)
        XCTAssertEqual(try bytes(flate, encoded: data), (100 + 2 * 1032) * 2)
        XCTAssertEqual(try bytes(flate, encoded: data, reader: Tree(inflated: (100, 3, false))), 5 * 1032 * 2)
        XCTAssertEqual(try bytes(flate, encoded: Data("FilteX".utf8)), 6 * 1032 * 2)
        XCTAssertEqual(try bytes(Body([("Filter", names("AHx", "Fl"))]), encoded: data), 5 * 1032 * 2)
        assertLimit { try bytes(flate, encoded: data, reader: Tree(inflated: (.max, 3, true))) }
    }

    func testPredictorRowsAreBounded() {
        func parameters(_ entries: Entries) -> Tree.Value { .dictionary(Node(entries)) }
        func stream(_ parameters: Tree.Value, filter: Tree.Value = .name("AHx")) -> Body { Body([("Filter", filter), ("DecodeParms", parameters)]) }
        let row = parameters([("Predictor", .integer(12)), ("Columns", .integer(100)), ("Colors", .integer(3))])
        XCTAssertEqual(try bytes(stream(row)), 300 * 4 + input * 2)
        XCTAssertEqual(try bytes(stream(.array(List(values: [.null, row])), filter: names("AHx", "A85"))), 300 * 4 + input * 2)
        XCTAssertEqual(try bytes(stream(parameters([("Columns", .integer(100))]))), input * 2)
        assertLimit { try bytes(stream(row, filter: names("AHx", "A85"))) }
        assertLimit { try bytes(stream(.array(List(values: [row])), filter: names("AHx", "A85"))) }
        for (key, value) in [("Predictor", 3), ("Columns", 65537), ("Colors", 33), ("BitsPerComponent", 3)] { assertLimit(key) { try bytes(stream(parameters([(key, .integer(value))]))) } }
    }

    func testFaxImagesNeedTheirSizeAndNoEndOfBlock() {
        func fax(_ entries: Entries) -> Body { image(64, 32, [("Filter", .name("CCITTFaxDecode")), ("DP", .dictionary(Node(entries)))]) }
        let size: Entries = [("Columns", .integer(64)), ("Rows", .integer(32))], raster = 64 * 32 * 8
        XCTAssertEqual(try bytes(fax(size + [("EndOfBlock", .boolean(false))])), raster + raster * 2)
        for entries in [size, size + [("EndOfBlock", .boolean(true))], [("Columns", .integer(65)), ("Rows", .integer(32)), ("EndOfBlock", .boolean(false))]] { assertLimit { try bytes(fax(entries)) } }
    }

    func testTheLargerSizeInAPictureHeaderCounts() {
        let header = Data([0xff, 0xd8, 0xff, 0xc0, 0, 11, 8, 1, 0, 1, 0, 1, 1, 0x11, 0, 0xff, 0xda])
        let jpeg: Entries = [("Filter", names("AHx", "DCTDecode"))]
        XCTAssertEqual(try bytes(image(16, 16, jpeg, header: header)), 256 * 256 * 8 + input * 2)
        XCTAssertEqual(try bytes(image(512, 256, jpeg, header: header)), 512 * 256 * 8 + input * 2)
        assertLimit { try bytes(image(16, 16, jpeg, header: Data([0xff]))) }
        assertLimit { try bytes(image(16, 16, [("Filter", names("DCTDecode", "AHx"))], header: header)) }
    }

    func testStructureStreamsAreChargedForTheirObjects() throws {
        func bytes(_ filter: String, _ reader: Tree = Tree(), next: String = "") throws -> Int {
            let data = Data("1 0 obj<</W 1/Length 3\(filter)>>stream\nabc\nendstream\(next)".utf8), workingSet = ImageDecodeWorkingSet()
            try ImageDecodePDFBudget(reader: reader, workingSet: workingSet, inputBytes: data.count).reserve(structuresOf: data)
            return workingSet.bytes
        }
        XCTAssertEqual(try bytes(""), 0)
        XCTAssertEqual(try bytes("/Filter/Fl"), 100 * 256 + 4096)
        XCTAssertEqual(try bytes("/Filter/Fl", Tree(inflated: (100, 3, false))), 4 * 1032 * 256 + 4096)
        assertLimit { try bytes("/Filter/LZW") }
        for name in ["/W 1", ""] {
            let next = " 2 0 obj<<\(name)/Filter/Fl>>stream\nabc\nendstream"
            XCTAssertEqual(try bytes("/Filter/Fl", next: next), (100 * 256 + 4096) * (name.isEmpty ? 1 : 2))
            assertLimit(name) { try bytes("/Filter/Fl", Tree(inflated: (100, 60, true)), next: next) }
        }
        assertLimit { try bytes("/Filter/Fl", Tree(inflated: (3 * 1024 * 1024, 3, true))) }
        let largest = ImageDecodeWorkingSet.maximumBytes / 256 - 16
        XCTAssertEqual(try bytes("/Filter/Fl", Tree(inflated: (largest, 3, true))), ImageDecodeWorkingSet.maximumBytes)
        assertLimit { try bytes("/Filter/Fl", Tree(inflated: (largest + 1, 3, true))) }
    }

    func testASliceOfALargerFileIsReadFromItsOwnStart() throws {
        let text = "1 0 obj<</W 1/Length 3/Filter/Fl>>stream\nabc\nendstream 2 0 obj<</Filter/Fl>>stream\nabc\nendstream"
        for extra in 0 ... 7 {
            let slice = Data((String(repeating: "s", count: extra) + text + "tream").utf8).dropFirst(extra).dropLast(5), workingSet = ImageDecodeWorkingSet()
            let budget = ImageDecodePDFBudget(reader: Tree(), workingSet: workingSet, inputBytes: slice.count)
            try budget.reserve(structuresOf: slice)
            let hidden = try XCTUnwrap(budget.hidden(slice))
            XCTAssertEqual(workingSet.bytes, 100 * 256 + 4096)
            XCTAssertEqual(hidden, Data(text.replacingOccurrences(of: "<</Filter", with: "<</FilteX").utf8))
            XCTAssertEqual(hidden.startIndex, 0)
            XCTAssertTrue(ImageDecodePDFStreamScan.hidesFilter(in: hidden))
            XCTAssertFalse(ImageDecodePDFStreamScan.hidesFilter(in: slice))
        }
    }

    func testContentStreamsAreListedOnceAndInlineImagesUseTheirSize() throws {
        let form = Body([("Subtype", .name("Form"))]), pattern = Body([("PatternType", .integer(1))]), glyph = Body([]), mask = Body([]), picture = image(1, 1)
        let page = Node([("Contents", .array(List(values: [.stream(form), .stream(picture)]))), ("P", .stream(pattern)), ("F", .stream(form)), ("CharProcs", .dictionary(Node([("a", .stream(glyph))]))), ("Mask", .dictionary(Node([("S", .name("Alpha")), ("G", .stream(mask))]))), ("Other", .stream(Body([])))])
        let workingSet = ImageDecodeWorkingSet(), budget = ImageDecodePDFBudget(reader: Tree(), workingSet: workingSet, inputBytes: input)
        try budget.reserve(page: page, encodedStreams: [:])
        XCTAssertEqual(budget.contentStreams.map(ObjectIdentifier.init), [form, picture, pattern, glyph, mask].map(ObjectIdentifier.init))
        let before = workingSet.bytes, inline = Body([("W", .integer(2)), ("H", .integer(2)), ("F", .name("RL"))])
        for _ in 0 ..< 2 { try budget.reserve(inlineImage: inline, contentBytes: 7) }
        XCTAssertEqual(workingSet.bytes - before, 2 * (2 * 2 * 8 + 7 * 128 * 2))
        XCTAssertThrowsError(try budget.reserve(inlineImage: Body([]), contentBytes: 7))
    }

    func testAFullSharedBudgetIsReportedAsBusy() {
        let workingSet = ImageDecodeWorkingSet(budget: ImageDecodeOutputBudget(maximumBytes: 10))
        XCTAssertThrowsError(try ImageDecodePDFBudget(reader: Tree(), workingSet: workingSet, inputBytes: input).reserve(page: Node([("X", .stream(Body([])))]), encodedStreams: [:])) {
            guard case ImageDecodeWorkingSet.Failure.busy = $0 else { return XCTFail("\($0)") }
        }
    }
}
