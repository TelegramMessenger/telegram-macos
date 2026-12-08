import AppKit
import QuartzCore
import TGUIKit
import XCTest
@testable import EntertainmentUI

final class ReactionPickerRevealTests: XCTestCase {
    func testNonFlippedMaterialLayerAnimatesFromTopEdge() throws {
        let layer = CALayer()
        layer.isGeometryFlipped = false
        layer.anchorPoint = .zero
        layer.bounds = CGRect(x: 0, y: 0, width: 320, height: 300)
        layer.position = CGPoint(x: 0, y: 300)

        let source = CGRect(x: 0, y: 0, width: 320, height: 40)
        let target = CGRect(x: 0, y: 0, width: 320, height: 300)
        ReactionPickerReveal(source: source, target: target).animateMaterial(on: layer)

        let group = try XCTUnwrap(layer.animation(forKey: ReactionPickerReveal.geometryAnimationKey) as? CAAnimationGroup)
        let posAnim = try XCTUnwrap(group.animations?.compactMap { $0 as? CAKeyframeAnimation }.first { $0.keyPath == "position" })
        let firstPoint = try XCTUnwrap((posAnim.values?.first as? NSValue)?.pointValue)
        let lastPoint = try XCTUnwrap((posAnim.values?.last as? NSValue)?.pointValue)
        XCTAssertEqual(firstPoint.y, 40, accuracy: 0.5)
        XCTAssertEqual(lastPoint.y, 300, accuracy: 0.5)
    }

    func testHorizontalScrollViewDoesNotScrollNegativeWhenDocumentSmallerThanFrame() throws {
        let scrollView = HorizontalScrollView(frame: NSRect(x: 0, y: 0, width: 320, height: 40))
        let cgEvent = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -12, wheel2: 0, wheel3: 0))
        let event = try XCTUnwrap(NSEvent(cgEvent: cgEvent))

        scrollView.scrollWheel(with: event)
        XCTAssertEqual(scrollView.contentView.bounds.origin.x, 0)

        let doc = View(frame: NSRect(x: 0, y: 0, width: 280, height: 40))
        scrollView.documentView = doc
        scrollView.scrollWheel(with: event)
        XCTAssertEqual(scrollView.contentView.bounds.origin.x, 0)
    }
}
