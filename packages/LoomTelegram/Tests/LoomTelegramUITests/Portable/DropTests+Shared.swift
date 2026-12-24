import XCTest
@testable import LoomCore
@testable import LoomUI
import LoomCompiler
import LoomTelegram

final class DropTests: WindowTestCase {
    func makeView(_ source: String, size: CGSize = CGSize(width: 300, height: 200), trust: LoomTrust = .app) throws -> LoomView {
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: CGRect(origin: .zero, size: size), trust: trust)
        return mountTestView(view, windows: &windows)
    }

    let zones = """
    state dragging = false
    state over = -1
    state outer = 0
    state card = 0
    state gotKinds = []
    state gotFiles = []
    state dropped = -1
    state droppedFiles = []
    state board = ""
    ZStack(alignment: .topLeading) {
        if dragging {
            DropZones {
                DropCard(title: "Drop files here", desc: "to send them without compression", targeted: over == 0).onDropHover { card += 1; if hovering { over = 0 } else { if over == 0 { over = -1 } } }.onDrop { dropped = 0; droppedFiles = files; board = pasteboard }
                DropCard(title: "Drop files here", desc: "to send them in a quick way", targeted: over == 1).onDropHover { card += 1; if hovering { over = 1 } else { if over == 1 { over = -1 } } }.onDrop { dropped = 1; droppedFiles = files; board = pasteboard }
            }
        }
    }.frame(width: 300, height: 200).dropKinds("files,image").onDropHover { outer += 1; dragging = hovering; gotKinds = kinds; gotFiles = files }
    """

    let top = CGPoint(x: 150, y: 40)
    let bottom = CGPoint(x: 150, y: 160)
    let margin = CGPoint(x: 3, y: 100)

    func testDropPropsSurviveTheBinaryRoundTrip() throws {
        let doc = try LoomCompiler.compile("Rect().dropKinds(\"text\").onDropHover { emit(\"h\", hovering, kinds, files, text) }.onDrop { emit(\"d\", kinds, files, text, pasteboard) }")
        let decoded = try Document(data: doc.encoded())
        let keys = Set(decoded.nodes.flatMap { $0.props.map(\.key) })
        XCTAssertTrue(keys.isSuperset(of: [.dropKinds, .onDropHover, .onDrop]))
    }

    func testDropKindsParse() {
        XCTAssertEqual(DropKinds.parse(.string("files,image")), DropKinds.files | DropKinds.image)
        XCTAssertEqual(DropKinds.parse(.list([.string("text")])), DropKinds.text)
        XCTAssertEqual(DropKinds.parse(.string("nonsense")), DropKinds.all)
        XCTAssertEqual(DropKinds.list(DropKinds.files | DropKinds.text), .list([.string("files"), .string("text")]))
    }

    func testCeilSharesGivesEveryFlexibleChildTheRoundedUpShare() throws {
        let view = try makeView("VStack(spacing: 8) { Rect().grow(); Rect().grow(); Rect().grow() }.ceilShares().frame(width: 100, height: 285)", size: CGSize(width: 100, height: 285))
        var rects: [Element] = []
        view.runtime.root.forEachDescendant { if $0.kind == .rect { rects.append($0) } }
        XCTAssertEqual(rects.map(\.frame.height), [90, 90, 90])
        XCTAssertEqual(rects.map(\.frame.minY), [0, 98, 196])
        let plain = try makeView("VStack(spacing: 8) { Rect().grow(); Rect().grow(); Rect().grow() }.frame(width: 100, height: 285)", size: CGSize(width: 100, height: 285))
        var floors: [Element] = []
        plain.runtime.root.forEachDescendant { if $0.kind == .rect { floors.append($0) } }
        XCTAssertEqual(floors.map(\.frame.height), [89, 90, 90])
    }
}
