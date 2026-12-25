import LoomAppsBridge
import LoomAppsCore
import XCTest

final class LoomAppStoreTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("loomapps-store-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testSaveListAndApprove() throws {
        let store = LoomAppStore(root: root)
        let manifest = try LoomAppsDemo.installChatsGlance(in: store)
        XCTAssertEqual(store.list().map(\.manifest), [manifest])
        XCTAssertTrue(try store.source(manifest.id).contains("telegram.chats.filtered"))
        XCTAssertNotNil(store.icon(manifest.id))
        XCTAssertEqual(store.approved(manifest.id), [])
        try store.approve(manifest.id, ["chats.read", "not.a.permission"])
        XCTAssertEqual(store.approved(manifest.id), ["chats.read"])
        let stamp = store.stamp(manifest.id)
        Thread.sleep(forTimeInterval: 0.01)
        try store.writeSource(manifest.id, "Text(\"edited\")\n")
        XCTAssertNotEqual(store.stamp(manifest.id), stamp)
    }

    func testNewAppGetsAStarterSourceAndManifestChangesKeepOnlyApprovedPermissions() throws {
        let store = LoomAppStore(root: root)
        let first = try LoomAppManifest(id: "notes", title: "Notes", permissions: ["chats.read", "messages.read"])
        try store.save(first)
        XCTAssertTrue(try store.source("notes").contains("Notes"))
        try store.approve("notes", ["chats.read", "messages.read"])
        try store.save(LoomAppManifest(id: "notes", title: "Notes", permissions: ["chats.read", "contacts.read"]))
        XCTAssertEqual(store.approved("notes"), ["chats.read"])
    }

    func testRefusesSymlinks() throws {
        let store = LoomAppStore(root: root)
        try store.save(LoomAppManifest(id: "notes", title: "Notes"))
        let target = root.appendingPathComponent("target.loom")
        try Data("Text(\"x\")".utf8).write(to: target)
        let source = root.appendingPathComponent("notes").appendingPathComponent("main.loom")
        try FileManager.default.removeItem(at: source)
        do {
            try FileManager.default.createSymbolicLink(at: source, withDestinationURL: target)
        } catch {
            #if os(Windows)
            throw XCTSkip("this account can't create symbolic links")
            #else
            throw error
            #endif
        }
        XCTAssertThrowsError(try store.source("notes"))
    }

    func testRefusesBadInput() throws {
        let store = LoomAppStore(root: root)
        try store.save(LoomAppManifest(id: "notes", title: "Notes"))
        XCTAssertThrowsError(try store.save(LoomAppManifest(id: "notes", title: "Notes"), icon: Data("not a png".utf8)))
        XCTAssertThrowsError(try store.writeSource("missing", "Text(\"x\")"))
        XCTAssertThrowsError(try store.source("../notes"))
    }
}
