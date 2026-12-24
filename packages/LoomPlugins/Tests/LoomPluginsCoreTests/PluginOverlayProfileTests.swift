import Foundation
import LoomPluginsTestSupport
import XCTest
@testable import LoomPluginsCore

final class PluginOverlayProfileTests: XCTestCase {
    private typealias JSON = [String: Any]
    private let pluginID = "org.example.overlay"

    private static let snow = """
    state context = [:]
    ZStack {
        Particles(birthRate: 6, lifetime: 12, velocity: 40, direction: 90, color: "#ffffff", image: "snowflake", size: 16, y: 0, height: 0, shape: "line").fillWidth().fillHeight().id("flakes")
        Rectangle().fillWidth().fillHeight().shader("shimmer", animated: true).opacity(0.2)
    }.fillWidth().fillHeight()
    """

    private func files(_ source: String, entries: [JSON]? = nil, grants: [String] = ["ui.overlay"], version: String = "1.0.0") throws -> [String: Data] {
        try pluginFixtureFiles(id: pluginID, name: "Overlay", source: source, version: version,
                               permissions: pluginFixturePermissions(grants, required: true),
                               entries: entries ?? [["id": "snow", "point": "overlay", "document": "main", "title": "Snow", "target": "screen:audio.profileplayer"]])
    }

    private func overlaySource(_ particles: String) -> String {
        "state context = [:]\nZStack {\n\(particles)\n}.fillWidth().fillHeight()"
    }

    private func refusal(_ source: String) -> String? {
        do {
            _ = try LoomPluginPackage(files: files(source))
            return nil
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            return message
        }
    }

    func testManifestNeedsATargetAndTheOverlayPermission() throws {
        XCTAssertNoThrow(try LoomPluginPackage(files: files(Self.snow)))
        for target in ["window", "leftColumn", "rightColumn", "chat", "chatList", "profile", "screen:audio.profileplayer", "screen:settings.privacy"] {
            XCTAssertNotNil(LoomPluginOverlayTarget(target), target)
            XCTAssertEqual(LoomPluginOverlayTarget(target)?.description, target)
        }
        for target in ["", "screen:", "screen:Audio", "screen:audio.", "screen:a b", "chats", "screen:../x"] {
            XCTAssertNil(LoomPluginOverlayTarget(target), target)
        }
        XCTAssertThrowsError(try LoomPluginPackage(files: files(Self.snow, entries: [["id": "snow", "point": "overlay", "document": "main", "title": "Snow"]])))
        XCTAssertThrowsError(try LoomPluginPackage(files: files(Self.snow, entries: [["id": "snow", "point": "overlay", "document": "main", "title": "Snow", "target": "screen:"]])))
        XCTAssertThrowsError(try LoomPluginPackage(files: files(Self.snow, grants: [])))
        XCTAssertThrowsError(try LoomPluginPackage(files: files("state context = [:]\nText(\"a\")", entries: [
            ["id": "panel", "point": "floatingPanel", "document": "main", "title": "Panel", "target": "window"]
        ], grants: [])))
        XCTAssertFalse(LoomPluginPoint.overlay.background)
        XCTAssertFalse(LoomPluginPoint.overlay.requiresGesture)
        XCTAssertEqual(LoomPluginPoint.overlay.surfacePermission, "ui.overlay")
    }

    func testParticleCaps() throws {
        XCTAssertNil(refusal(overlaySource("Particles(birthRate: 60, lifetime: 8, image: \"sparkle\", size: 48).id(\"a\")")))
        XCTAssertNil(refusal(overlaySource("Particles(lifetime: 10, cells: [[\"birthRate\": 20], [\"birthRate\": 20, \"image\": \"star.fill\"]])")))
        XCTAssertNil(refusal("state context = [:]\nstate on = true\nZStack { if on { Particles(birthRate: 10) } }"))
        let five = (0..<5).map { _ in "Particles(birthRate: 1, lifetime: 1)" }.joined(separator: "\n")
        let crowd = (0..<2).map { _ in "Particles(birthRate: 60, lifetime: 12, lifetimeRange: 4)" }.joined(separator: "\n")
        let shaders = (0..<3).map { _ in "Rectangle().frame(width: 10, height: 10).shader(\"shimmer\")" }.joined(separator: "\n")
        for (src, snippet): (String, String?) in [
            (overlaySource("Particles(birthRate: 61, lifetime: 2)"), "birthRate must be a number of at most 60"),
            (overlaySource("Particles(birthRate: 10, lifetime: 13)"), nil),
            (overlaySource("Particles(birthRate: 10, size: 49)"), nil),
            (overlaySource("Particles(birthRate: 10, image: \"AppIcon\")"), nil),
            (overlaySource("Particles(engine: \"spritekit\", birthRate: 10)"), nil),
            (overlaySource("Particles(\"fire.sks\")"), nil),
            (overlaySource("Particles(birthRate: 10, style: \"spoiler\")"), nil),
            (overlaySource(five), "at most 4 particle emitters"),
            (overlaySource(crowd), "the limit is 500"),
            (overlaySource("Particles(lifetime: 2, cells: [[\"birthRate\": 1], [\"birthRate\": 1], [\"birthRate\": 1], [\"birthRate\": 1], [\"birthRate\": 1]])"), nil),
            (overlaySource("Particles(lifetime: 12, cells: [[\"birthRate\": 30], [\"birthRate\": 30]])"), nil),
            ("state context = [:]\nstate rate = 10\nParticles(birthRate: rate)", nil),
            ("state context = [:]\nVStack { for i in [1, 2] key i { Particles(birthRate: 1) } }", nil),
            (overlaySource(shaders), nil)
        ] {
            let reason = refusal(src)
            XCTAssertNotNil(reason, src)
            if let snippet { XCTAssertTrue(reason?.contains(snippet) == true, "\(reason ?? "")") }
        }
    }
}
