import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class CornerPathTests: XCTestCase {
    private func layer(_ source: String) throws -> LoomLayer {
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        view.updateNow()
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, $0.style.id == "card" { found = $0 } }
        return try XCTUnwrap(found?.renderObject as? LoomLayer)
    }

    func testAPathCurveClipsAUniformRadiusWithAPathMaskLikeANonUniformOne() throws {
        let path = try layer("VStack { VStack { Rect().frame(height: 120).fillWidth() }.fillWidth().background(\"card\").cornerRadius(26, curve: \"path\").clip().id(\"card\") }")
        let workaround = try layer("VStack { VStack { Rect().frame(height: 120).fillWidth() }.fillWidth().background(\"card\").cornerRadius(topLeading: 26, topTrailing: 26, bottomLeading: 26.001, bottomTrailing: 26.001).clip().id(\"card\") }")
        XCTAssertEqual(path.cornerRadius, 0)
        let mask = try XCTUnwrap(path.mask as? CAShapeLayer)
        XCTAssertEqual(mask.path, LoomCornerRadii(.record(["all": .double(26)]), fallback: 0)!.path(path.bounds))
        XCTAssertNotNil(workaround.mask as? CAShapeLayer)
        XCTAssertNotNil(path.sublayers?.first { $0 is LoomBoxFillLayer })
    }

    func testAPathCurveKeepsATopOnlyRadiusWholeLikeTheLegacyRowMask() throws {
        let card = try layer("VStack { VStack { Rect().frame(height: 40).fillWidth() }.fillWidth().background(\"card\").cornerRadius(topLeading: 30, topTrailing: 30, bottomLeading: 0, bottomTrailing: 0, curve: \"path\").clip().id(\"card\") }")
        let mask = try XCTUnwrap(card.mask as? CAShapeLayer)
        let capped = LoomCornerRadii(.record(["topLeading": .double(30), "topTrailing": .double(30), "bottomLeading": .double(0), "bottomTrailing": .double(0)]), fallback: 0)!.path(card.bounds)
        XCTAssertNotEqual(mask.path, capped)
        let expected = CGMutablePath()
        let b = card.bounds
        expected.move(to: CGPoint(x: b.minX + 30, y: b.minY))
        expected.addLine(to: CGPoint(x: b.maxX - 30, y: b.minY))
        expected.addArc(tangent1End: CGPoint(x: b.maxX, y: b.minY), tangent2End: CGPoint(x: b.maxX, y: b.minY + 30), radius: 30)
        expected.addLine(to: CGPoint(x: b.maxX, y: b.maxY))
        expected.addLine(to: CGPoint(x: b.minX, y: b.maxY))
        expected.addLine(to: CGPoint(x: b.minX, y: b.minY + 30))
        expected.addArc(tangent1End: CGPoint(x: b.minX, y: b.minY), tangent2End: CGPoint(x: b.minX + 30, y: b.minY), radius: 30)
        expected.closeSubpath()
        XCTAssertEqual(mask.path, expected)
    }

    func testWithoutTheCurveAUniformRadiusStaysALayerCorner() throws {
        let plain = try layer("VStack { VStack { Rect().frame(height: 120).fillWidth() }.fillWidth().background(\"card\").cornerRadius(topLeading: 26, topTrailing: 26, bottomLeading: 26, bottomTrailing: 26).clip().id(\"card\") }")
        XCTAssertEqual(plain.cornerRadius, 26)
        XCTAssertNil(plain.mask)
    }
}
