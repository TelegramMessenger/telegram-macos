@testable import ClientApp
import Foundation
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
}
