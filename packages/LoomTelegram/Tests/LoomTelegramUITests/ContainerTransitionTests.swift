import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class ContainerTransitionTests: XCTestCase {
    func testABranchSwapInAContainerWithContentTransitionAddsAPushInsteadOfFadingTheOldBranch() throws {
        let doc = try LoomCompiler.compile("state page = 0\nVStack { ZStack(alignment: .topLeading) { if page == 0 { Rect().background(.accent).frame(width: 40, height: 20) } else { Rect().background(.red).frame(width: 40, height: 20).id(\"b\") } }.frame(width: 40, height: 20).contentTransition(\"pushFromRight\") }", prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        view.updateNow()
        var host: Element?
        view.runtime.root.forEachDescendant { e in if e.style.contentTransition == "pushFromRight" { host = e } }
        let layer = try XCTUnwrap(try XCTUnwrap(host).renderObject as? LoomLayer)
        XCTAssertNil(layer.animation(forKey: kCATransition))
        view.runtime.set("page", .int(1))
        view.updateNow()
        let t = try XCTUnwrap(layer.animation(forKey: kCATransition) as? CATransition)
        XCTAssertEqual(t.type, .push)
        XCTAssertEqual(t.subtype, .fromRight)
        XCTAssertEqual(t.duration, 0.18, accuracy: 0.001)
        XCTAssertEqual(layer.sublayers?.filter { $0.animation(forKey: "retire") != nil }.count ?? 0, 0)
    }
}
