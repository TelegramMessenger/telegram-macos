import Foundation
import PlatformServices
import WidgetRenderContract
import WidgetRenderCore
import XCTest

final class WidgetSurfacePlaceholdersTests: XCTestCase {
    private let parent = StageTestSurface(.zero)
    private let size = CGSize(width: 300, height: 200)

    private func surface(_ x: CGFloat = 0) -> StageTestSurface {
        return StageTestSurface(CGRect(x: x, y: 5, width: 40, height: 30), parent: parent)
    }

    func testATokenKeepsItsSurface() {
        var placeholders = WidgetSurfacePlaceholders()
        let made = placeholders.surface("1") { surface() }
        XCTAssertNotNil(made)
        XCTAssertTrue(placeholders.surface("1") { XCTFail("made twice"); return nil } === made)
        placeholders.removeAll()
        XCTAssertFalse(placeholders.surface("1") { surface() } === made)
    }

    func testNoMoreSurfacesThanTheLimit() {
        var placeholders = WidgetSurfacePlaceholders()
        for token in 0 ..< WidgetRenderLimits.maxSurfaces {
            XCTAssertNotNil(placeholders.surface("\(token)") { surface() })
        }
        XCTAssertNil(placeholders.surface("99") { XCTFail("made past the limit"); return surface() })
        XCTAssertNotNil(placeholders.surface("0") { nil })
        placeholders.laidOut("3", size: .zero, active: true)
        XCTAssertNotNil(placeholders.surface("99") { surface() })
    }

    func testOnlyPlacedSurfacesWithAParentAreShownInOrder() {
        var placeholders = WidgetSurfacePlaceholders()
        let detached = surface(90)
        detached.parentSurface = nil
        for (token, made) in [("3", surface(80)), ("1", surface(10)), ("2", detached), ("4", surface(120))] {
            _ = placeholders.surface(token) { made }
        }
        for (token, active) in [("3", false), ("1", true), ("2", true), ("7", true)] {
            placeholders.laidOut(token, size: size, active: active)
        }
        let expected = [
            WidgetRemoteSurface(token: "1", rect: CGRect(x: 10, y: 5, width: 40, height: 30), active: true),
            WidgetRemoteSurface(token: "3", rect: CGRect(x: 80, y: 5, width: 40, height: 30), active: false),
        ]
        XCTAssertEqual(placeholders.shown(within: size), expected)
        XCTAssertEqual(placeholders.shown(within: CGSize(width: 60, height: 200)), [expected[0]])
    }

    func testACollapsedSurfaceIsForgotten() {
        for collapsed in [CGSize(width: 0.5, height: 20), CGSize(width: 20, height: 0.5)] {
            var placeholders = WidgetSurfacePlaceholders()
            _ = placeholders.surface("1") { surface() }
            placeholders.laidOut("1", size: size, active: true)
            XCTAssertEqual(placeholders.shown(within: size).count, 1)
            placeholders.laidOut("1", size: collapsed, active: true)
            XCTAssertEqual(placeholders.shown(within: size), [])
            _ = placeholders.surface("1") { surface() }
            XCTAssertEqual(placeholders.shown(within: size), [])
        }
    }
}
