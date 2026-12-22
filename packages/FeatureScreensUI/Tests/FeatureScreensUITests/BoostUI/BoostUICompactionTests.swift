import LoomAppKit
import LoomCore
import LoomUI
import XCTest
@testable import FeatureScreensUI

final class BoostUICompactionTests: XCTestCase {
    override func setUp() { super.setUp(); FeatureScreensTestTheme.install() }

    func testSceneFactories() throws {
        func media(_ key: String) throws -> Element {
            let rt = LoomRuntime(document: Document(nodes: [Node(kind: .vstack, children: [1]), Node(kind: .media, props: [Prop(.image, .constant(.string(key)))])]))
            var found: Element?; rt.root.forEachDescendant { if $0.kind == .media { found = $0 } }
            let element = try XCTUnwrap(found); LayoutEngine(measurer: TextSystem(theme: .light)).place(element, CGRect(x: 0, y: -40, width: 340, height: 180)); return element
        }
        let gEl = try media("giveaway:scene"), lEl = try media("giftLink:scene")
        let giveaway = BoostPremiumScene.media("giveaway:scene", zPosition: 10), giftLink = BoostPremiumScene.media("giftLink:scene", masksToBounds: false)
        var frames: [CGRect] = []
        LoomNativeSlots.register("scene.premium.star") { (frame: CGRect) in
            frames.append(frame)
            return LoomViewSlot(LoomHostView(frame: frame))
        }
        XCTAssertNil(giveaway(lEl) { _ in }); XCTAssertNil(giftLink(gEl) { _ in }); XCTAssertTrue(frames.isEmpty)
        let scenes = try [XCTUnwrap(giveaway(gEl) { _ in }), XCTUnwrap(giftLink(lEl) { _ in })]
        XCTAssertEqual(frames, Array(repeating: CGRect(x: 0, y: 0, width: 340, height: 180), count: 2))
        XCTAssertEqual(scenes.map { $0.view.layer?.zPosition }, [10, 0])
        XCTAssertEqual(scenes.map { $0.view.layer?.masksToBounds }, [true, false])
        XCTAssertEqual(scenes.map(\.hitPolicy), [.none, .none])
    }
}
