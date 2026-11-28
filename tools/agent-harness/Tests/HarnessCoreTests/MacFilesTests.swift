import XCTest
@testable import HarnessCore

final class MacFilesTests: XCTestCase {
    var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: home.appendingPathComponent("render"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".ssh"), withIntermediateDirectories: true)
        try Data("png".utf8).write(to: home.appendingPathComponent("render/cat.png"))
        try Data("key".utf8).write(to: home.appendingPathComponent(".ssh/id_ed25519"))
        try Data("notes".utf8).write(to: home.appendingPathComponent("notes.txt"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    func testPathsMentionedByMacToolsAreRemembered() {
        let gate = MacFileGate(home: home.path)
        gate.remember("{\"code\":\"bpy.context.scene.render.filepath = '\(home.path)/render/cat.png'\\nbpy.ops.render.render(write_still=True)\"}")
        XCTAssertTrue(gate.wasMentioned(home.path + "/render/cat.png"))
        XCTAssertFalse(gate.wasMentioned(home.path + "/notes.txt"))
        gate.remember("Saved to ~/render/")
        XCTAssertTrue(gate.wasMentioned(home.path + "/render/cat.png"))
        XCTAssertEqual(MacFileGate.paths(in: "{\"path\":\"\\/Users\\/a\\/out.blend\"}", home: "/Users/a"), ["/Users/a/out.blend"])
    }

    func testAMentionOfAWholeAreaDoesNotOpenEveryFileInIt() {
        let gate = MacFileGate(home: home.path)
        gate.remember("Allowed directories: \(home.path)")
        gate.remember("listing ~/.")
        gate.remember("Allowed: /Users/someone /tmp/ /Volumes/Backup")
        XCTAssertFalse(gate.wasMentioned(home.path + "/notes.txt"), "a tool naming the home folder doesn't let every file in it reach the VM without asking")
        XCTAssertFalse(gate.wasMentioned("/Users/someone/Desktop/a.txt"))
        XCTAssertFalse(gate.wasMentioned("/Volumes/Backup/photos/a.jpg"))
        gate.remember("wrote \(home.path)/render/cat.png")
        XCTAssertTrue(gate.wasMentioned(home.path + "/render/cat.png"), "a specific file still counts")
        gate.remember("/Volumes/Backup/exports/")
        XCTAssertTrue(gate.wasMentioned("/Volumes/Backup/exports/a.mov"), "and so does a specific folder")
    }

    func testOldMentionsExpire() {
        var now = Date()
        let gate = MacFileGate(home: home.path) { now }
        gate.remember(home.path + "/render/cat.png")
        now = now.addingTimeInterval(MacFileGate.memory + 1)
        XCTAssertFalse(gate.wasMentioned(home.path + "/render/cat.png"))
    }

    func testPrivateFoldersAndMissingFilesAreRefused() throws {
        let gate = MacFileGate(home: home.path)
        XCTAssertEqual(try gate.check(home.path + "/render/cat.png").get().lastPathComponent, "cat.png")
        XCTAssertThrowsError(try gate.check(home.path + "/.ssh/id_ed25519").get())
        XCTAssertThrowsError(try gate.check(home.path + "/render/../.ssh/id_ed25519").get())
        XCTAssertThrowsError(try gate.check(home.path + "/render").get())
        XCTAssertThrowsError(try gate.check(home.path + "/missing.png").get())
        XCTAssertThrowsError(try gate.check("/etc/hosts").get())
        XCTAssertThrowsError(try gate.check("relative.png").get())
        try FileManager.default.createSymbolicLink(atPath: home.path + "/render/link", withDestinationPath: home.path + "/.ssh/id_ed25519")
        XCTAssertThrowsError(try gate.check(home.path + "/render/link").get())
        XCTAssertEqual(MacFileGate.mimeType(URL(fileURLWithPath: "/a/cat.png")), "image/png")
    }

    func testFetchAsksForFilesNoToolMentioned() throws {
        let servers = MacMCPServers(url: nil, journal: Journal(url: nil))
        var asked: [String] = []
        servers.confirm = { confirmation in
            asked.append(confirmation.text)
            return false
        }
        let gate = servers.files
        XCTAssertThrowsError(try servers.fetchFile(NSHomeDirectory() + "/definitely-missing-\(UUID().uuidString).png").get())
        XCTAssertTrue(asked.isEmpty)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("harness-\(UUID().uuidString).txt").resolvingSymlinksInPath()
        try Data("hello".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertThrowsError(try servers.fetchFile(file.path).get())
        if file.path.hasPrefix("/private/tmp") || file.path.hasPrefix(NSHomeDirectory()) {
            XCTAssertEqual(asked, [file.path])
            gate.remember("wrote \(file.path)")
            let fetched = try servers.fetchFile(file.path).get()
            XCTAssertEqual(fetched["data"] as? String, Data("hello".utf8).base64EncodedString())
            XCTAssertEqual(fetched["name"] as? String, file.lastPathComponent)
            XCTAssertEqual(asked.count, 1)
        }
    }
}
