import AppKit
@testable import LoomUI
@testable import ChatUI

extension LoomRustPage {
    func advanceMotion(by delta: TimeInterval) {
        let sample = (clock?() ?? Date().timeIntervalSince1970) + delta
        clock = { sample }; sync(.motion); flushPendingSync()
    }
}

final class ChatLoomLiveRowsMacTests: XCTestCase {
    func testAStateFadesOnlyInRowsThatWereShown() throws {
        let view = try ChatLiveRowsScene.open([3, 4, 5]), status = ChatLiveRowsScene.status
        let page = try XCTUnwrap(view.rustPage), root = try XCTUnwrap(view.layer)
        func layers(_ l: CALayer) -> [CALayer] { [l] + (l.sublayers ?? []).flatMap(layers) }
        func fading() -> [CALayer] { layers(root).filter { $0.opacity > 0 && $0.opacity < 1 } }
        func still() -> Bool { fading().isEmpty && layers(root).allSatisfy { ($0.animationKeys() ?? []).isEmpty } }
        func radials() -> [Int: [CALayer]] { ChatLiveRowsScene.circles(view).compactMapValues { view.captureLayers(of: $0) }.filter { !$0.value.isEmpty } }
        page.advanceMotion(by: 0)
        XCTAssertTrue(still() && radials().isEmpty)
        var live = ["3": status(3, "remote", "download", 1), "4": status(4, "remote", "download", 1)]
        ChatLiveRowsScene.publish(live, on: view)
        XCTAssertTrue(Set(radials().keys) == [3, 4] && still() && view.structuralAnimation == 0.2)
        page.advanceMotion(by: 0.1); XCTAssertTrue(still())
        live["4"] = status(4, "fetching", "text", 1)
        live["5"] = status(5, "remote", "download", 1)
        ChatLiveRowsScene.publish(live, on: view)
        let circles = radials()
        XCTAssertEqual(Set(circles.keys), [3, 4, 5])
        let circle5 = try XCTUnwrap(circles[5])
        XCTAssertTrue(circle5.allSatisfy { $0.animation(forKey: "appear") == nil && $0.opacity == 1 })
        page.advanceMotion(by: 0.05)
        let fades = fading().map { ($0, $0.opacity) }
        page.advanceMotion(by: 0.05)
        XCTAssertTrue(fades.count == 2 && fading().count == 2 && fades.contains { $0.opacity > $1 } && fades.contains { $0.opacity < $1 })
        XCTAssertTrue(circle5.allSatisfy { $0.opacity == 1 }); page.advanceMotion(by: 0.11); XCTAssertTrue(still())
    }
}
