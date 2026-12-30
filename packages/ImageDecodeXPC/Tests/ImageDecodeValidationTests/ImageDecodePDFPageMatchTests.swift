import Foundation
import ImageDecodeValidation
import XCTest

final class ImageDecodePDFPageMatchTests: XCTestCase {
    private final class Node {
        var entries: [(String, Tree.Value?)]
        init(_ entries: [(String, Tree.Value?)] = []) { self.entries = entries }
    }

    private final class Body {
        let dictionary: Node, bytes: Data?
        init(_ dictionary: Node, bytes: Data? = Data("abc".utf8)) { self.dictionary = dictionary; self.bytes = bytes }
    }

    private struct Tree: ImageDecodePDFReader {
        typealias Value = ImageDecodePDFValue<Node, [Value0], Body, Data>
        struct Value0 { let value: () -> Value? }

        func identity(_ dictionary: Node) -> UInt { UInt(bitPattern: ObjectIdentifier(dictionary).hashValue) }
        func identity(_ stream: Body) -> UInt { UInt(bitPattern: ObjectIdentifier(stream).hashValue) }
        func count(_ dictionary: Node) -> Int { dictionary.entries.count }
        func count(_ list: [Value0]) -> Int { list.count }
        func forEach(_ dictionary: Node, _ body: (String, Value?) -> Void) { dictionary.entries.forEach { body($0.0, $0.1) } }
        func value(_ dictionary: Node, _ key: String) -> Value? { dictionary.entries.first { $0.0 == key }?.1 }
        func value(_ list: [Value0], _ index: Int) -> Value? { list[index].value() }
        func bytes(_ text: Data) -> Data? { text }
        func dictionary(_ stream: Body) -> Node? { stream.dictionary }
        func rawContent(_ stream: Body) -> (content: Data, count: Int)? { stream.bytes.map { ($0, $0.count) } }
        func imageContent(_ stream: Body) -> Data? { nil }
        func measure(_ content: Data, offset: Int, limit: Int) -> (length: Int, consumed: Int, complete: Bool) { (0, 0, false) }
        func integer(_ dictionary: Node, _ key: String) -> Int? {
            guard case let .integer(value)? = value(dictionary, key) else { return nil }
            return value
        }
    }

    private func list(_ values: [Tree.Value]) -> Tree.Value { .array(values.map { value in Tree.Value0 { value } }) }

    private func match(_ page: Node, _ other: Node, inputBytes: Int = 1024) -> [Data]? {
        ImageDecodePDFPageMatch(reader: Tree(), inputBytes: inputBytes).streams(page: page, other: other).map { Array($0.values) }
    }

    private func image(filter: String, length: Int = 3, bytes: Data? = Data("abc".utf8)) -> Body {
        Body(Node([("Length", .integer(length)), (filter, .name(Data("FlateDecode".utf8)))]), bytes: bytes)
    }

    func testEqualValuesOfEveryKindMatch() {
        func page() -> Node {
            Node([("A", .name(Data("x".utf8))), ("B", .string(Data([0, 1]))), ("C", .integer(4)), ("D", .real(0.5)), ("E", .boolean(true)), ("F", .null),
                  ("G", list([.integer(1), list([.null])])), ("H", .dictionary(Node([("I", .integer(2))])))])
        }
        XCTAssertEqual(match(page(), page()), [])
    }

    func testAnyDifferenceRejectsThePage() {
        let values: [Tree.Value] = [.name(Data("x".utf8)), .name(Data("y".utf8)), .string(Data("x".utf8)), .integer(1), .integer(2), .real(1), .boolean(true), .boolean(false), .null,
                                    list([.integer(1)]), list([.integer(2)]), list([]), .dictionary(Node()), .dictionary(Node([("K", .null)]))]
        for (index, value) in values.enumerated() {
            for (otherIndex, other) in values.enumerated() {
                XCTAssertEqual(match(Node([("V", value)]), Node([("V", other)])) != nil, index == otherIndex, "\(index) \(otherIndex)")
            }
        }
        XCTAssertNil(match(Node([("V", .null)]), Node([("W", .null)])))
        XCTAssertNil(match(Node([("V", nil)]), Node([("V", nil)])))
    }

    func testHiddenFilterReturnsTheEncodedBytes() {
        let page = Node([("X", .stream(image(filter: "Filter")))])
        XCTAssertEqual(match(page, Node([("X", .stream(image(filter: ImageDecodePDFStreamScan.hiddenFilter)))])), [Data("abc".utf8)])
        XCTAssertEqual(match(page, Node([("X", .stream(image(filter: "Filter")))])), [])
        XCTAssertNil(match(page, Node([("X", .stream(image(filter: "Other")))])))
        XCTAssertNil(match(page, Node([("X", .stream(image(filter: ImageDecodePDFStreamScan.hiddenFilter, bytes: nil)))])))
    }

    func testStreamsWithAWrongLengthAreLeftOut() {
        let hidden = ImageDecodePDFStreamScan.hiddenFilter
        XCTAssertEqual(match(Node([("X", .stream(image(filter: "Filter", length: 9)))]), Node([("X", .stream(image(filter: hidden, length: 9)))])), [])
    }

    func testPageTextLimitIncludesNamesAndStrings() {
        let text = Data(count: 2 * 1024 * 1024)
        let page = Node([("A", .string(text)), ("B", .string(text))])
        XCTAssertNotNil(match(page, Node(page.entries)))
        page.entries.append(("C", .name(Data([65]))))
        XCTAssertNil(match(page, Node(page.entries)))
    }

    func testCopiedBytesStayWithinTheInput() {
        let hidden = ImageDecodePDFStreamScan.hiddenFilter
        let page = Node([("X", .stream(image(filter: "Filter"))), ("Y", .stream(image(filter: "Filter")))])
        let other = Node([("X", .stream(image(filter: hidden))), ("Y", .stream(image(filter: hidden)))])
        XCTAssertEqual(match(page, other, inputBytes: 6)?.count, 2)
        XCTAssertNil(match(page, other, inputBytes: 5))
    }

    func testSharedObjectsMustBeSharedInBothCopies() {
        let shared = Node(), otherShared = Node()
        let page = Node([("A", .dictionary(shared)), ("B", .dictionary(shared))])
        XCTAssertNotNil(match(page, Node([("A", .dictionary(otherShared)), ("B", .dictionary(otherShared))])))
        XCTAssertNil(match(page, Node([("A", .dictionary(Node())), ("B", .dictionary(Node()))])))
        XCTAssertNil(match(Node([("A", .dictionary(Node())), ("B", .dictionary(Node()))]), Node([("A", .dictionary(otherShared)), ("B", .dictionary(otherShared))])))
    }

    func testCyclesEnd() {
        func page() -> Node {
            let node = Node()
            node.entries = [("Self", .dictionary(node)), ("Resources", .dictionary(node))]
            return node
        }
        let first = page(), second = page()
        XCTAssertNotNil(match(first, second))
        first.entries = []; second.entries = []
    }

    func testDepthAndObjectLimits() {
        typealias Match = ImageDecodePDFPageMatch<Tree>
        func nested(_ depth: Int) -> Node { (0 ..< depth).reduce(Node()) { node, _ in Node([("N", .dictionary(node))]) } }
        XCTAssertNotNil(match(nested(Match.maximumDepth), nested(Match.maximumDepth)))
        XCTAssertNil(match(nested(Match.maximumDepth + 1), nested(Match.maximumDepth + 1)))
        func wide(_ count: Int) -> Node { Node([("L", list(Array(repeating: .null, count: count)))]) }
        XCTAssertNotNil(match(wide(Match.maximumObjects - 1), wide(Match.maximumObjects - 1)))
        XCTAssertNil(match(wide(Match.maximumObjects), wide(Match.maximumObjects)))
    }

    func testInheritedResourcesAreFoundThroughTheParents() {
        func page(_ filter: String, parents: Int = 2) -> Node {
            let top = Node([("Resources", .dictionary(Node([("X", .stream(image(filter: filter)))])))])
            return (0 ..< parents).reduce(top) { node, _ in Node([("Parent", .dictionary(node))]) }
        }
        let hidden = ImageDecodePDFStreamScan.hiddenFilter
        XCTAssertEqual(match(page("Filter"), page(hidden)), [Data("abc".utf8)])
        XCTAssertNil(match(page("Filter"), page(hidden, parents: 1)))
        func nested(_ filter: String) -> Node { Node([("Resources", .dictionary(Node())), ("Parent", .dictionary(page(filter)))]) }
        XCTAssertEqual(match(nested("Filter"), nested(hidden)), [Data("abc".utf8)])
        XCTAssertNil(match(page("Filter", parents: 64), page(hidden, parents: 64)))
        XCTAssertNotNil(match(page("Filter", parents: 63), page(hidden, parents: 63)))
    }
}
