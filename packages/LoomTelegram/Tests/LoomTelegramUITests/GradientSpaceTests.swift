import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class GradientSpaceTests: XCTestCase {
    private func makeView(_ source: String) throws -> LoomView {
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        view.updateNow()
        return view
    }

    private func gradient(_ view: LoomView, _ id: String) throws -> LoomGradientLayer {
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        let l = try XCTUnwrap(found?.renderObject as? LoomLayer)
        return try XCTUnwrap(l.paintHost.sublayers?.first { $0 is LoomGradientLayer } as? LoomGradientLayer)
    }

    private static func grey(_ y: CGFloat) -> CGColor {
        LoomTheme.rgb(UInt32(max(0, min(255, y))) * 0x010101)
    }

    private func expected(top: CGFloat, height: CGFloat, samples: Int = 8) -> [CGColor] {
        (0 ..< samples).map { GradientSpaceTests.grey(top + height * CGFloat($0) / CGFloat(samples - 1)) }
    }

    private let source = """
    VStack(spacing: 0, justify: .start) {
        Rect().frame(height: 30).fillWidth()
        Rect().gradient(space: "card").frame(height: 70).fillWidth().id("a")
        Rect().gradient(space: "card", samples: 3).frame(height: 40).fillWidth().id("b")
        Rect().gradient(colors: ["red", "blue"]).frame(height: 20).fillWidth().id("c")
    }.fillWidth().fillHeight()
    """

    func testEachElementSamplesTheHostColourAcrossItsOwnHeightLikeLegacyUpdateCard() throws {
        let view = try makeView(source)
        view.setGradientSpace("card", offset: 100) { GradientSpaceTests.grey($0) }
        let a = try gradient(view, "a"), b = try gradient(view, "b")
        XCTAssertEqual(a.convert(a.bounds, to: view.renderer.root).minY, 30)
        XCTAssertEqual(a.colors as? [CGColor], expected(top: 130, height: 70))
        XCTAssertEqual(b.colors as? [CGColor], expected(top: 200, height: 40, samples: 3))
        XCTAssertEqual(a.startPoint, CGPoint(x: 0.5, y: 0))
        XCTAssertEqual(a.endPoint, CGPoint(x: 0.5, y: 1))
        XCTAssertNil(a.locations)
    }

    func testSampleAtFillsTheElementWithTheColourUnderOnePoint() throws {
        let view = try makeView("""
        VStack(spacing: 0, justify: .start) {
            Rect().frame(height: 30).fillWidth()
            Rect().gradient(space: "card", samples: 2, sampleAt: 12.5).frame(height: 20).fillWidth().id("solid")
        }.fillWidth().fillHeight()
        """)
        view.setGradientSpace("card", offset: 100) { GradientSpaceTests.grey($0) }
        let solid = try gradient(view, "solid")
        XCTAssertEqual(solid.colors as? [CGColor], [GradientSpaceTests.grey(142.5), GradientSpaceTests.grey(142.5)])
        view.setGradientSpaceOffset("card", 90)
        XCTAssertEqual(solid.colors as? [CGColor], [GradientSpaceTests.grey(132.5), GradientSpaceTests.grey(132.5)])
    }

    func testMovingTheSpaceResamplesWithoutADocumentUpdate() throws {
        let view = try makeView(source)
        view.setGradientSpace("card", offset: 0) { GradientSpaceTests.grey($0) }
        let renders = view.renderer.renders
        view.setGradientSpaceOffset("card", -20)
        XCTAssertEqual(view.renderer.renders, renders)
        XCTAssertEqual(try gradient(view, "a").colors as? [CGColor], expected(top: 10, height: 70))
        XCTAssertEqual(try gradient(view, "b").colors as? [CGColor], expected(top: 80, height: 40, samples: 3))
    }

    func testOtherGradientsAndSpacesAreUntouched() throws {
        let view = try makeView(source)
        let c = try gradient(view, "c")
        let before = c.colors as? [CGColor]
        view.setGradientSpace("other", offset: 0) { _ in LoomTheme.rgb(0xff0000) }
        view.setGradientSpace("card", offset: 0) { GradientSpaceTests.grey($0) }
        XCTAssertEqual(c.colors as? [CGColor], before)
        XCTAssertEqual(try gradient(view, "a").colors as? [CGColor], expected(top: 30, height: 70))
    }

    func testANewColourFunctionResamplesAndRemovingTheSpaceClearsIt() throws {
        let view = try makeView(source)
        view.setGradientSpace("card", offset: 0) { GradientSpaceTests.grey($0) }
        view.setGradientSpace("card", offset: 0) { GradientSpaceTests.grey($0 + 1) }
        XCTAssertEqual(try gradient(view, "a").colors as? [CGColor], expected(top: 31, height: 70))
        view.removeGradientSpace("card")
        XCTAssertNil(try gradient(view, "a").colors)
    }

    func testARenderThatMovesTheElementResamplesIt() throws {
        let view = try makeView("""
        state top = 30
        VStack(spacing: 0, justify: .start) {
            Rect().frame(height: top).fillWidth()
            Rect().gradient(space: "card").frame(height: 70).fillWidth().id("a")
        }.fillWidth().fillHeight()
        """)
        view.setGradientSpace("card", offset: 0) { GradientSpaceTests.grey($0) }
        view.runtime.set("top", .int(50))
        view.updateNow()
        XCTAssertEqual(try gradient(view, "a").colors as? [CGColor], expected(top: 50, height: 70))
    }

    func testAnOffsetOnlyRenderResamplesIt() throws {
        let view = try makeView("""
        state dy = 0
        VStack(spacing: 0, justify: .start) {
            Rect().gradient(space: "card").frame(height: 70).fillWidth().offset(x: 0, y: dy).id("a")
        }.fillWidth().fillHeight()
        """)
        view.setGradientSpace("card", offset: 0) { GradientSpaceTests.grey($0) }
        XCTAssertEqual(try gradient(view, "a").colors as? [CGColor], expected(top: 0, height: 70))
        view.runtime.set("dy", .int(25))
        view.updateNow()
        XCTAssertEqual(try gradient(view, "a").colors as? [CGColor], expected(top: 25, height: 70))
    }

    func testSwitchingToAColourGradientUnbindsTheLayer() throws {
        let view = try makeView("""
        state spaced = true
        VStack(spacing: 0) { Rect().gradient(spaced ? ["space": "card"] : ["colors": ["red", "blue"]]).frame(height: 70).fillWidth().id("a") }
        """)
        view.setGradientSpace("card", offset: 0) { GradientSpaceTests.grey($0) }
        view.runtime.set("spaced", .bool(false))
        view.updateNow()
        let a = try gradient(view, "a")
        XCTAssertNil(view.renderer.gradientSpaces.binding(a))
        let colors = a.colors as? [CGColor]
        XCTAssertEqual(colors?.count, 2)
        view.setGradientSpaceOffset("card", 40)
        XCTAssertEqual(a.colors as? [CGColor], colors)
    }
}
