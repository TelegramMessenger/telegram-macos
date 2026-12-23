@testable import ClientApp
import Foundation
import LoomCompiler
import XCTest

final class ClientScreensTests: XCTestCase {
    func testEveryPackedScreenLoadsCompiled() throws {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), folder = app.appendingPathComponent("fixtures")
        defer { try? FileManager.default.removeItem(at: app) }
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "app"), to: app)
        XCTAssertEqual(ClientScreens.file("client.window", in: folder).pathExtension, "loom")
        try ClientScreens.compile(app)
        try Data().write(to: app.appendingPathComponent("assets/prelude/prelude.loom"))
        for id in ["client.window", "chatlist.list", "chat.history.list.drawn", "client.profile", "settings.root"] {
            let file = ClientScreens.file(id, in: folder), source = URL(fileURLWithPath: "app/fixtures/\(id).loom")
            XCTAssertEqual(file.pathExtension, "loomb")
            let made = try [file, source].map { try Screen(Options([$0.path])) }
            XCTAssertEqual(made[0].title, made[1].title)
        }
    }

    func testTabGroupSelectsOnReleaseAfterDragging() throws {
        let document = try LoomCompiler.compile("""
        meta tabGroup = "tabs"
        meta tabGroupState = "group"
        state group = ["selected": 0, "reorder": false, "hidden": false]
        state selected = -1
        on tabSelect(index, dragged) { if dragged { selected = index } }
        ZStack {
            HStack {
                Text("A").frame(width: 96, height: 40).id("tabs.item.a")
                Text("B").frame(width: 96, height: 40).id("tabs.item.b")
            }.id("tabs").frame(width: 200, height: 48)
        }
        """)
        let size = CGSize(width: 200, height: 48)
        let screen = try Screen(document: document, title: "", size: size, state: [:])
        screen.clock.uptime = { 0 }
        screen.frame(size, scale: 1, time: 0)
        let second = CGPoint(x: 148, y: 24)
        screen.down(CGPoint(x: 52, y: 24), button: 0, clicks: 1, modifiers: 0)
        screen.move(second, held: true)
        XCTAssertEqual(screen.value("selected").asInt, -1)
        screen.up(second, button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(screen.value("selected").asInt, 1)
    }
}
