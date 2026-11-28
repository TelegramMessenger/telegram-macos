import CoreGraphics
import HarnessCore
import XCTest
@testable import AgentHarnessApp

final class BrandMarksTests: XCTestCase {
    private var integrationIds: Set<String> {
        Set(PluginLibrary.builtIn.map(\.id) + RemoteMCPApp.catalog.map(\.id) + HarnessPlugins.all.map(\.id))
    }

    func testEveryIntegrationHasALogoOrADeliberateFallback() {
        XCTAssertGreaterThan(integrationIds.count, 40, "the plugin library loaded")
        for id in integrationIds.sorted() {
            XCTAssertTrue(BrandMarks.slugs[id] != nil || BrandMarks.fallbacks.contains(id), "\(id) has neither a logo nor a deliberate fallback")
            XCTAssertFalse(BrandMarks.slugs[id] != nil && BrandMarks.fallbacks.contains(id), "\(id) is both a logo and a fallback")
        }
    }

    func testEveryMappedLogoExistsAndDrawsInsideItsViewBox() {
        for (id, slug) in BrandMarks.slugs {
            guard let logo = BrandLogos.all[slug] else {
                XCTFail("\(id) points at \(slug), which isn't bundled")
                continue
            }
            guard let path = BrandMarks.path(for: id) else {
                XCTFail("\(logo.title) didn't parse")
                continue
            }
            let box = path.boundingBoxOfPath
            XCTAssertGreaterThan(box.width * box.height, 20, "\(logo.title) draws something")
            XCTAssertTrue(box.minX >= -0.5 && box.minY >= -0.5 && box.maxX <= 24.5 && box.maxY <= 24.5, "\(logo.title) stays in 24×24: \(box)")
        }
    }

    func testEveryBundledLogoIsUsed() {
        XCTAssertEqual(Set(BrandMarks.slugs.values), Set(BrandLogos.all.keys))
    }

    func testCompactNumbersAndArcFlagsParse() throws {
        let square = try XCTUnwrap(SVGPath.parse("M0 0h24v24H0z"))
        XCTAssertEqual(square.boundingBoxOfPath, CGRect(x: 0, y: 0, width: 24, height: 24))
        let circle = try XCTUnwrap(SVGPath.parse("M2 12a10 10 0 1020 0 10 10 0 10-20 0z"))
        let box = circle.boundingBoxOfPath
        XCTAssertEqual(box.minX, 2, accuracy: 0.01)
        XCTAssertEqual(box.maxX, 22, accuracy: 0.01)
        XCTAssertEqual(box.minY, 2, accuracy: 0.05)
        XCTAssertEqual(box.maxY, 22, accuracy: 0.05)
        let joined = try XCTUnwrap(SVGPath.parse("M1.5.5l.5-.5"))
        XCTAssertEqual(joined.currentPoint, CGPoint(x: 2, y: 0))
        XCTAssertNil(SVGPath.parse("1 2 3"))
    }
}
