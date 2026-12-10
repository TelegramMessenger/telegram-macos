import AppKit
import XCTest
import LoomCompiler
import LoomCore
@testable import LoomUI
@testable import LoomTools
import LoomTelegram

final class NewsModuleOverrideTests: XCTestCase {
    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }

    override class func setUp() {
        super.setUp()
        LoomCompilation.useInProcessCompiler()
    }

    var root: URL!

    override func tearDown() {
        LoomScreenResolver.sources = nil
        if let root {
            try? FileManager.default.removeItem(at: root)
        }
        super.tearDown()
    }

    func makeTools() throws -> (LoomAgentTools, LoomDirectoryHost) {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        root = FileManager.default.temporaryDirectory.appendingPathComponent("loom-news-modules-\(UUID().uuidString)")
        let folder = root.appendingPathComponent("NewsUI/Loom")
        try FileManager.default.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: packages.appendingPathComponent("NewsUI/Sources/NewsUI/Loom"), to: folder)
        let catalog = LoomSourceCatalog()
        catalog.update(screens: ["news.home": folder.appendingPathComponent("news.home.loom")])
        LoomScreenResolver.sources = catalog
        var bundled: [String: URL] = [:]
        for id in ["news.home"] + catalog.moduleIDs {
            bundled[id] = catalog.url(of: id)
        }
        let libraries = LoomTelegramLibraries.registry()
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let host = LoomDirectoryHost(bundled: { bundled }, overrides: root.appendingPathComponent("overrides"), renderDirectory: root.appendingPathComponent("renders"), prelude: LoomPrelude.telegram, context: { context }, grantsAppAccess: true)
        return (LoomAgentTools(host: host), host)
    }

    func testNewsPartsAreListedAndRemovingTheChannelAvatarChangesNewsHome() throws {
        let (tools, host) = try makeTools()
        let listed = try XCTUnwrap(tools.call("loom_list_screens", [:])["screens"] as? [[String: Any]])
        let post = try XCTUnwrap(listed.first { $0["id"] as? String == "news.post" })
        XCTAssertEqual(post["kind"] as? String, "module")
        XCTAssertEqual(post["importers"] as? [String], ["news.home"])
        XCTAssertEqual(listed.first { $0["id"] as? String == "news.list" }?["kind"] as? String, "module")
        XCTAssertNil(listed.first { $0["id"] as? String == "news.home" }?["kind"])

        let read = tools.call("loom_read_screen", ["id": "news.post"])
        XCTAssertEqual(read["kind"] as? String, "module")
        let source = try XCTUnwrap(read["source"] as? String)
        let avatar = try XCTUnwrap(source.components(separatedBy: "\n").first { $0.contains("Image(row.avatar).frame(width: 18, height: 18)") })

        let bundled = try XCTUnwrap(host.bundledDocument(of: "news.home"))
        XCTAssertEqual(host.resolver.resolve(id: "news.home", bundled: bundled).1, .bundled)

        let edit = tools.call("loom_edit_screen", ["id": "news.post", "edits": [["old": avatar + "\n", "new": ""]], "request": "Убери аватарку слева в названии канала в новостях"])
        XCTAssertNil(edit["errors"], "\(edit)")
        XCTAssertEqual(edit["version"] as? Int, 1, "\(edit)")
        let (changed, origin) = host.resolver.resolve(id: "news.home", bundled: bundled)
        guard case let .override(url) = origin else { return XCTFail("\(origin)") }
        XCTAssertEqual(url.lastPathComponent, "news.post.loom")
        XCTAssertNotEqual(changed, bundled)
        XCTAssertFalse((host.source(of: "news.post") ?? "").contains("Image(row.avatar).frame(width: 18, height: 18)"))

        let undone = tools.call("loom_undo", ["id": "news.post"])
        XCTAssertEqual(undone["version"] as? Int, 0, "\(undone)")
        let (restored, back) = host.resolver.resolve(id: "news.home", bundled: bundled)
        XCTAssertEqual(back, .bundled)
        XCTAssertEqual(restored, bundled)
    }

    func testAnOverrideOfNewsHomeCompilesWithItsBundledParts() throws {
        let (tools, host) = try makeTools()
        let source = try XCTUnwrap(host.source(of: "news.home"))
        let check = tools.call("loom_check", ["id": "news.home", "source": source + "\n"])
        XCTAssertNil(check["errors"], "\(check)")
        XCTAssertNil(check["contract"], "\(check)")
    }
}
