import Foundation
import XCTest
@testable import LoomCore
@testable import LoomUI

final class ModalChromeTests: WindowTestCase {
    private func absolute(_ e: Element) -> CGRect { e.layoutFrameInRoot }

    private func texts(_ view: any LoomPageView) -> [String: Element] {
        Dictionary(view.elements(where: { $0.kind == .text }).map { ($0.style.text, $0) }, uniquingKeysWith: { _, last in last })
    }

    private func page(_ args: String, height: Int = 276) -> String {
        "state active = false\nModalPage(height: \(height), title: \"Title\", \(args)) { VStack(spacing: 0) { Rect().frame(height: \(height)).fillWidth().onTap { emit(\"content\") }.id(\"content\") } }.frame(width: 360, height: \(height))"
    }

    private func hitEvent(_ view: any LoomPageView, at p: CGPoint) -> String? {
        var emitted: [String] = []
        view.onEmit = { name, _ in emitted.append(name) }
        guard view.interactiveRegion(at: p) != nil else { return nil }
        sendClick(view, p)
        return emitted.last ?? ""
    }

    func testButtonsEmitTheirEvents() throws {
        let view = try makeButtonTestView(page("accept: \"OK\", cancel: \"Cancel\", buttons: \"glass\", rightText: \"Edit\", glass: false"), size: CGSize(width: 360, height: 276))
        XCTAssertEqual(hitEvent(view, at: CGPoint(x: 28, y: 28)), "close")
        XCTAssertEqual(hitEvent(view, at: CGPoint(x: 330, y: 28)), "right")
        XCTAssertEqual(hitEvent(view, at: CGPoint(x: 60, y: 246)), "cancel")
        XCTAssertEqual(hitEvent(view, at: CGPoint(x: 300, y: 246)), "done")
        XCTAssertEqual(hitEvent(view, at: CGPoint(x: 180, y: 140)), "content")
        let extra = try makeButtonTestView(page("accept: \"OK\", extraImage: \"x\", glass: false"), size: CGSize(width: 360, height: 276))
        XCTAssertEqual(hitEvent(extra, at: CGPoint(x: 320, y: 236)), "extra")
        XCTAssertEqual(hitEvent(extra, at: CGPoint(x: 100, y: 236)), "done")
    }

    func testBarsSwallowClicksUnlessEventless() throws {
        let view = try makeButtonTestView(page("accept: \"OK\", glass: false"), size: CGSize(width: 360, height: 276))
        XCTAssertEqual(hitEvent(view, at: CGPoint(x: 180, y: 50)), "")
        XCTAssertEqual(hitEvent(view, at: CGPoint(x: 180, y: 270)), "")
        let eventless = try makeButtonTestView(page("accept: \"OK\", glass: false, eventless: true"), size: CGSize(width: 360, height: 276))
        XCTAssertEqual(hitEvent(eventless, at: CGPoint(x: 180, y: 50)), "content")
        XCTAssertEqual(hitEvent(eventless, at: CGPoint(x: 180, y: 270)), "content")
    }

    func testAcceptStates() throws {
        let loading = try makeButtonTestView(page("accept: \"OK\", glass: false, loading: true"), size: CGSize(width: 360, height: 276))
        let spinners = loading.elements(where: { $0.kind == .infiniteProgress }).count
        XCTAssertEqual(spinners, 1)
        XCTAssertEqual(hitEvent(loading, at: CGPoint(x: 180, y: 236)), "")
        let hidden = try makeButtonTestView(page("accept: \"OK\", glass: false, acceptHidden: true"), size: CGSize(width: 360, height: 276))
        XCTAssertNil(texts(hidden)["OK"])
        let left = try makeButtonTestView(page("accept: \"OK\", cancel: \"No\", buttons: \"plain\", cancelLeft: true, glass: false"), size: CGSize(width: 360, height: 276))
        XCTAssertEqual(absolute(try XCTUnwrap(texts(left)["No"])).minX, 20, accuracy: 0.5)
    }
}
