import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class CornerPathTests: XCTestCase {
    private func layer(_ source: String) throws -> (CALayer, CAShapeLayer?) {
        let view = try drawnTestView(source, 300, 300)
        return try (XCTUnwrap(view.attachmentLayer(id: "card")), paintLayers(view, "card").compactMap { $0 as? CAShapeLayer }.first)
    }

    func testAPathCurveClipsAUniformRadiusWithAPathMaskLikeANonUniformOne() throws {
        let (path, paint) = try layer("VStack { VStack { Rect().background(.accent).frame(height: 120).fillWidth() }.fillWidth().background(\"card\").cornerRadius(26, curve: \"path\").clip().id(\"card\") }")
        let (workaround, _) = try layer("VStack { VStack { Rect().background(.accent).frame(height: 120).fillWidth() }.fillWidth().background(\"card\").cornerRadius(topLeading: 26, topTrailing: 26, bottomLeading: 26.001, bottomTrailing: 26.001).clip().id(\"card\") }")
        XCTAssertEqual(path.cornerRadius, 0)
        let mask = try XCTUnwrap(path.mask as? CAShapeLayer)
        XCTAssertEqual(mask.path, LoomCornerRadii(.record(["all": .double(26)]), fallback: 0)!.path(mask.bounds))
        XCTAssertNotNil(workaround.mask as? CAShapeLayer)
        XCTAssertEqual(mask.frame, path.bounds)
        let fill = try XCTUnwrap(paint)
        XCTAssertNotNil(fill.fillColor)
        XCTAssertEqual(fill.path, mask.path)
    }

    func testAPathCurveKeepsATopOnlyRadiusWholeLikeTheLegacyRowMask() throws {
        let (card, _) = try layer("VStack { VStack { Rect().background(.accent).frame(height: 40).fillWidth() }.fillWidth().background(\"card\").cornerRadius(topLeading: 30, topTrailing: 30, bottomLeading: 0, bottomTrailing: 0, curve: \"path\").clip().id(\"card\") }")
        let mask = try XCTUnwrap(card.mask as? CAShapeLayer)
        let capped = LoomCornerRadii(.record(["topLeading": .double(30), "topTrailing": .double(30), "bottomLeading": .double(0), "bottomTrailing": .double(0)]), fallback: 0)!.path(mask.bounds)
        XCTAssertNotEqual(mask.path, capped)
        let expected = CGMutablePath()
        let b = mask.bounds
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
        let (plain, _) = try layer("VStack { VStack { Rect().background(.accent).frame(height: 120).fillWidth() }.fillWidth().background(\"card\").cornerRadius(topLeading: 26, topTrailing: 26, bottomLeading: 26, bottomTrailing: 26).clip().id(\"card\") }")
        XCTAssertEqual(plain.cornerRadius, 26)
        XCTAssertNil(plain.mask)
    }
}
