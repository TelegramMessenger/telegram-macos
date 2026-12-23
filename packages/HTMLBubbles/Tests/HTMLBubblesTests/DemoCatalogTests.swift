import XCTest
@testable import HTMLBubbles

final class DemoCatalogTests: NovaTestCase {
    override class func setUp() {
        super.setUp()
        DemoFixtures.install()
    }

    func testAppBundleShipsNoHTMLBubblesResources() throws {
        let manifestURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Package.swift").standardized
        let manifest = try String(contentsOf: manifestURL, encoding: .utf8)
        let library = try XCTUnwrap(manifest.range(of: ".target("), "the HTMLBubbles target in \(manifestURL.path)")
        let tests = try XCTUnwrap(manifest.range(of: ".testTarget("), "the test target in \(manifestURL.path)")
        XCTAssertFalse(manifest[library.lowerBound..<tests.lowerBound].contains("resources:"), "the HTMLBubbles target declares resources, which the app would ship")
        let screens = Bundle(for: DemoCatalogTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("HTMLBubbles_HTMLBubbles.bundle/Contents/Resources")
        let shipped = try FileManager.default.contentsOfDirectory(atPath: screens.path)
        XCTAssertEqual(shipped.filter { $0 != "Loom" && !$0.hasSuffix(".loomb") }, [], "only the target's screens ship with it")
    }

    func testEveryCommandHasATwidgetPort() {
        for command in HTMLDemoCatalog.commands {
            for index in command.messageIndices {
                XCTAssertNotNil(HTMLDemoCatalog.portedHTML(conversationId: command.conversationId, index: index), "/\(command.command) message \(index + 1) of \(command.conversationId)")
            }
        }
    }
}
