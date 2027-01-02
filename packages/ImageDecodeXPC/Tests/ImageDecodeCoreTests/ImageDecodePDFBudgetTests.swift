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

    private func image(_ width: Int, _ height: Int) -> Body {
        Body([("Subtype", .name("Image")), ("Width", .integer(width)), ("Height", .integer(height))])
    }

    func testBridgeForwardsSlicesHiddenFiltersAndStreams() throws {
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
        try ImageDecodeWorkingSet().reserve(structuresOf: Data(text.utf8)) { encoded, _ in
            XCTAssertEqual(Data(text.utf8)[encoded], Data("abc\n".utf8))
            return (100, 3, true)
        }
        let form = Body([("Subtype", .name("Form"))]), pattern = Body([("PatternType", .integer(1))]), glyph = Body([]), mask = Body([]), picture = image(1, 1)
        let page = Node([("Contents", .array(List(values: [.stream(form), .stream(picture)]))), ("P", .stream(pattern)), ("F", .stream(form)), ("CharProcs", .dictionary(Node([("a", .stream(glyph))]))), ("Mask", .dictionary(Node([("S", .name("Alpha")), ("G", .stream(mask))]))), ("Other", .stream(Body([])))])
        let reader = Tree(), workingSet = ImageDecodeWorkingSet(), budget = ImageDecodePDFBudget(reader: reader, workingSet: workingSet, inputBytes: 1000)
        try budget.reserve(page: page, encodedStreams: [:])
        XCTAssertEqual(budget.contentStreams.map(ObjectIdentifier.init), [form, picture, pattern, glyph, mask].map(ObjectIdentifier.init))
        XCTAssertEqual([budget.glyphs, budget.groups], [[reader.identity(glyph)], [reader.identity(mask)]])
        let before = workingSet.bytes, inline = Body([("W", .integer(2)), ("H", .integer(2)), ("F", .name("RL"))])
        for _ in 0 ..< 2 { try budget.reserve(inlineImage: inline, contentBytes: 7) }
        XCTAssertEqual(workingSet.bytes - before, 2 * (2 * 2 * 8 + 7 * 128 * 2))
        XCTAssertThrowsError(try budget.reserve(inlineImage: Body([]), contentBytes: 7))
    }

    func testBridgeReportsBusyWorkingSet() {
        let workingSet = ImageDecodeWorkingSet(budget: ImageDecodeOutputBudget(maximumBytes: 10))
        XCTAssertThrowsError(try ImageDecodePDFBudget(reader: Tree(), workingSet: workingSet, inputBytes: 1000).reserve(page: Node([("X", .stream(Body([])))]), encodedStreams: [:])) {
            guard case ImageDecodeWorkingSet.Failure.busy = $0 else { return XCTFail("\($0)") }
        }
    }
}
