import AppKit
import LoomCore
import LoomUI
import XCTest
@testable import ChatUI

final class ChatLoomLiveRowsMacTests: XCTestCase {
    private func motions(_ view: LoomView) -> [String] {
        var found: [String] = []
        func visit(_ layer: CALayer) {
            for key in layer.animationKeys() ?? [] {
                found.append("\(type(of: layer)).\(key).\((layer.animation(forKey: key) as? CAPropertyAnimation)?.keyPath ?? "transition")")
            }
            layer.sublayers?.forEach(visit)
        }
        view.layer.map(visit)
        return found
    }

    private func radials(_ view: LoomView) -> [Int: CALayer] { ChatLiveRowsScene.circles(view).compactMapValues { $0.renderObject as? CALayer } }

    func testAStateFadesOnlyInRowsThatWereShown() throws {
        let view = try ChatLiveRowsScene.open([3, 4, 5]), status = ChatLiveRowsScene.status
        XCTAssertTrue(motions(view).isEmpty && radials(view).isEmpty)

        var live = ["3": status(3, "remote", "download", 1), "4": status(4, "remote", "download", 1)]
        ChatLiveRowsScene.publish(live, on: view)
        XCTAssertTrue(Set(radials(view).keys) == [3, 4] && motions(view).isEmpty && view.structuralAnimation == 0.2)

        live["4"] = status(4, "fetching", "text", 1)
        live["5"] = status(5, "remote", "download", 1)
        ChatLiveRowsScene.publish(live, on: view)
        let circles = radials(view)
        XCTAssertEqual(Set(circles.keys), [3, 4, 5])
        let circle5 = try XCTUnwrap(circles[5])
        XCTAssertTrue(circle5.animation(forKey: "appear") == nil && circle5.opacity == 1)
        let fades = motions(view).filter { $0.hasSuffix(".opacity") }
        XCTAssertTrue(fades.count == 2 && fades.contains { $0.hasSuffix(".appear.opacity") } && fades.contains { $0.hasSuffix(".retire.opacity") })
    }
}
