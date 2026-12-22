import AppKit
import FeatureNavigation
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
        let gEl = try media("giveaway:scene"), lEl = try media("giftLink:scene"), previous = FeatureSceneEffectsHooks.makePremiumStarSceneViewProvider
        let giveaway = BoostPremiumScene.media("giveaway:scene", zPosition: 10), giftLink = BoostPremiumScene.media("giftLink:scene", masksToBounds: false)
        defer { FeatureSceneEffectsHooks.makePremiumStarSceneViewProvider = previous }
        var frames: [NSRect] = []
        FeatureSceneEffectsHooks.makePremiumStarSceneViewProvider = { frames.append($0); return nil }
        XCTAssertNil(giveaway(lEl) { _ in }); XCTAssertNil(giftLink(gEl) { _ in }); XCTAssertTrue(frames.isEmpty)
        _ = giveaway(gEl) { _ in }; _ = giftLink(lEl) { _ in }
        XCTAssertEqual(frames, Array(repeating: NSRect(x: 0, y: 0, width: 340, height: 180), count: 2))
    }
}
