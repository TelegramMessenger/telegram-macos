import PlatformServices
import XCTest
@testable import HTMLBubbles

final class DemoCatalogTests: WidgetTestCase {
    func testAppBundleShipsNoHTMLBubblesResources() throws {
        let manifestURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Package.swift").standardized
        let manifest = try String(contentsOf: manifestURL, encoding: .utf8)
        let library = try XCTUnwrap(manifest.range(of: ".target("), "the HTMLBubbles target in \(manifestURL.path)")
        let tests = try XCTUnwrap(manifest.range(of: ".testTarget("), "the test target in \(manifestURL.path)")
        XCTAssertFalse(manifest[library.lowerBound..<tests.lowerBound].contains("resources:"), "the HTMLBubbles target declares resources, which the app would ship")
        let screens = try XCTUnwrap(Bundle.module.resourceURL)
        let shipped = try FileManager.default.contentsOfDirectory(atPath: screens.path)
        XCTAssertEqual(shipped.filter { $0 != "Loom" && !$0.hasSuffix(".loomb") }, [], "only the target's screens ship with it")
    }

    func testClosedGalleriesReleaseAllStates() {
        for engine in [HTMLRenderEngine.twidget, .webKit] {
            var released: [DemoFixtures.Weak<HTMLBubbleState>] = []
            autoreleasepool {
                let states = DemoFixtures.states(engine)
                released = states.map(DemoFixtures.Weak.init)
                XCTAssertFalse(states.isEmpty)
                XCTAssertTrue(states.allSatisfy { $0.engine == engine })
                XCTAssertEqual(states.map { $0.source }, DemoFixtures.files.map { $0.html })
            }
            pump(2) { released.allSatisfy { $0.value == nil } }
            XCTAssertTrue(released.allSatisfy { $0.value == nil }, engine.title)
        }
    }
}
