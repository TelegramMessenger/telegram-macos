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

    func testEveryValueOfAPageReachesTheRules() throws {
        let shared = image(4, 2), last = List(values: Array(repeating: .null, count: 300) + [.stream(shared), .stream(image(9, 9))])
        let far = Node([("Resources", .dictionary(Node([("X", .stream(image(3, 3)))])))])
        let near = Node([("Resources", .dictionary(Node([("X", .stream(shared)), ("Y", .stream(image(2, 2)))]))), ("Kids", .stream(image(7, 7))), ("Parent", .dictionary(far))])
        XCTAssertEqual(try bytes(Node([("L", .array(last)), ("B", .boolean(true)), ("S", .string("a")), ("R", .real(1)), ("N", .name("b")), ("Parent", .dictionary(near))])), (4 * 2 + 9 * 9 + 2 * 2 + 3 * 3) * 8 + input * 8)
        assertLimit { try bytes((0 ..< 64).reduce(Node()) { node, _ in Node([("Parent", .dictionary(node))]) }) }
        for value in [nil, Tree.Value.missing, .unreadable] { assertLimit { try bytes(Node([("A", .array(List(values: [value])))])) } }
        assertLimit { try bytes(Node([("A", .array(List(values: Array(repeating: .null, count: 16384))))])) }
        XCTAssertEqual(try bytes(Body([("Filter", .name("RL")), ("DecodeParms", .missing)])), input * 128 * 2)
        assertLimit { try bytes(Body([("Filter", .name("RL")), ("DecodeParms", .unreadable)])) }
        let deep = Data([0xff, 0xd8, 0xff, 0xc0, 0, 11, 12, 1, 0, 1, 0, 1, 1, 0x11, 0, 0xff, 0xda])
        XCTAssertEqual(try bytes(image(16, 16, [("Filter", .name("DCTDecode"))], header: deep)), 256 * 256 * 16 + input * 2)
        let glyph = Body([]), mask = Body([]), reader = Tree(), budget = ImageDecodePDFBudget(reader: reader, workingSet: ImageDecodeWorkingSet(), inputBytes: input)
        let group = Node([("S", .name("Alpha")), ("G", .stream(mask))]), glyphs = Node([("a", .stream(glyph))])
        try budget.reserve(page: Node([("CharProcs", .dictionary(glyphs)), ("Mask", .dictionary(group)), ("G", .stream(Body([])))]), encodedStreams: [:])
        XCTAssertEqual([budget.glyphs, budget.groups], [[reader.identity(glyph)], [reader.identity(mask)]])
    }

    func testEveryKeyOfAStreamReachesTheRules() {
        func fax(_ end: Bool, _ keys: [String]) -> Body {
            let parameters = Node([("Predictor", .integer(12)), ("Columns", .integer(64)), ("Colors", .integer(3)), ("BitsPerComponent", .integer(16)), ("Rows", .integer(32)), ("EndOfBlock", .boolean(end))])
            let values: [Tree.Value] = [.integer(64), .integer(32), .integer(17), names("AHx", "CCF"), .array(List(values: [.null, .dictionary(parameters)]))]
            return Body([("Subtype", .name("Image"))] + zip(keys, values).map { ($0, $1) })
        }
        for keys in [["Width", "Height", "BitsPerComponent", "Filter", "DecodeParms"], ["W", "H", "BPC", "F", "DP"]] {
            XCTAssertEqual(try bytes(fax(false, keys)), 64 * 32 * 24 * 3 + 64 * 3 * 2 * 4)
            assertLimit { try bytes(fax(true, keys)) }
        }
        let header = Data([0xff, 0xd8, 0xff, 0xc0, 0, 11, 8, 1, 0, 1, 0, 1, 1, 0x11, 0, 0xff, 0xda])
        for side in [16, 512] { XCTAssertEqual(try bytes(image(side, side, [("Filter", .name("DCTDecode"))], header: header)), max(side * side, 256 * 256) * 8 + input * 2) }
        assertLimit { try bytes(image(16, 16, [("Filter", .name("DCTDecode"))], header: Data([0xff]))) }
    }

    func testMeasuredSizesReachTheRules() throws {
        let flate = Body([("Filter", .name("Fl"))]), data = Data("abcde".utf8), structure = Data("1 0 obj<</W 1/Length 3/Filter/Fl>>stream\nabc\nendstream".utf8)
        func structures(_ length: Int, _ complete: Bool) throws -> Int {
            let workingSet = ImageDecodeWorkingSet()
            try ImageDecodePDFBudget(reader: Tree(inflated: (length, 3, complete)), workingSet: workingSet, inputBytes: structure.count).reserve(structuresOf: structure)
            return workingSet.bytes
        }
        XCTAssertEqual(try bytes(flate, encoded: data), (100 + 2 * 1032) * 2)
        XCTAssertEqual(try bytes(flate, encoded: data, reader: Tree(inflated: (100, 3, false))), 5 * 1032 * 2)
        XCTAssertEqual(try bytes(flate, encoded: Data("FilteX".utf8)), 6 * 1032 * 2)
        assertLimit { try bytes(flate, encoded: data, reader: Tree(inflated: (.max, 3, true))) }
        XCTAssertEqual(try structures(100, true), 100 * 256 + 4096)
        XCTAssertEqual(try structures(100, false), 4 * 1032 * 256 + 4096)
        assertLimit { try structures(3 * 1024 * 1024, true) }
        XCTAssertThrowsError(try ImageDecodePDFBudget(reader: Tree(), workingSet: ImageDecodeWorkingSet(), inputBytes: 9).reserve(structuresOf: Data("1 0 obj<</W 1/Length 3/Filter/LZW>>stream\nabc\nendstream".utf8)))
        try ImageDecodeWorkingSet().reserve(structuresOf: structure) { encoded, _ in
            XCTAssertEqual(structure[encoded], Data("abc\n".utf8))
            return (100, 3, true)
        }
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
