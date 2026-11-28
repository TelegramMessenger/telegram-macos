import Foundation
import XCTest
@testable import HarnessCore

final class SandboxedTelegramShareTests: XCTestCase {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sandboxed-telegram-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testTheSharedFolderLivesInTheTelegramGroupContainerOnlyWhenTelegramCreatedIt() {
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        XCTAssertNil(HarnessPaths.sandboxedTelegramFolder(home: home, exists: { _ in false }))
        var asked: String?
        let folder = HarnessPaths.sandboxedTelegramFolder(home: home, exists: { asked = $0; return true })
        XCTAssertEqual(asked, "/Users/someone/Library/Group Containers/6N38VWS5BX.ru.keepcoder.Telegram")
        XCTAssertEqual(folder?.path, "/Users/someone/Library/Group Containers/6N38VWS5BX.ru.keepcoder.Telegram/AgentHarness")
    }

    func testACustomRootNeverWritesIntoTheRealGroupContainer() throws {
        let paths = HarnessPaths(root: try folder())
        XCTAssertFalse(paths.isStandardRoot)
        XCTAssertNil(paths.sandboxedTelegramPermissions)
        XCTAssertEqual(paths.telegramActivityLogs, [TelegramActivityLog.url(root: paths.root), TelegramBotSecurityLog.url(root: paths.root)])
    }

    func testChangedRulesAreMirroredByteForByteForTheSandboxedBuild() throws {
        let root = try folder()
        let url = root.appendingPathComponent("telegram-permissions.json")
        let mirror = root.appendingPathComponent("group/AgentHarness/telegram-permissions.json")
        try TelegramPermissions.change(at: url, mirror: mirror) { $0.actions["send_message"] = "deny" }
        XCTAssertEqual(try Data(contentsOf: mirror), try Data(contentsOf: url))
        XCTAssertEqual(try TelegramPermissions.load(from: mirror).actions["send_message"], "deny")
        let mode = try FileManager.default.attributesOfItem(atPath: mirror.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
    }

    func testStartupCopiesTheCurrentRulesAndAMissingMirrorIsNotAnError() throws {
        let root = try folder()
        let url = root.appendingPathComponent("telegram-permissions.json")
        var permissions = TelegramPermissions()
        permissions.fullAccess = true
        permissions.blockedChats = ["@spam"]
        try permissions.save(to: url)
        let mirror = root.appendingPathComponent("group/AgentHarness/telegram-permissions.json")
        XCTAssertTrue(TelegramPermissions.mirror(from: url, to: mirror))
        let shared = try TelegramPermissions.load(from: mirror)
        XCTAssertTrue(shared.fullAccess)
        XCTAssertEqual(shared.blockedChats, ["@spam"])
        XCTAssertFalse(TelegramPermissions.mirror(from: url, to: nil))
        try permissions.save(to: url, mirror: nil)
    }

    func testTheActivityOfBothBuildsIsShownAsOneLogNewestFirst() throws {
        let root = try folder()
        let direct = root.appendingPathComponent("direct.log")
        let sandboxed = root.appendingPathComponent("sandboxed.log")
        try Data([
            #"{"action":"a1","date":"2026-11-01T10:00:00Z","outcome":"done","source":"agent"}"#,
            #"{"action":"a3","date":"2026-11-03T10:00:00Z","outcome":"done","source":"agent"}"#,
        ].joined(separator: "\n").utf8).write(to: direct)
        try Data([
            #"{"action":"b2","date":"2026-11-02T10:00:00Z","outcome":"done","source":"agent"}"#,
            #"{"action":"b4","date":"2026-11-04T10:00:00Z","outcome":"declined","source":"agent"}"#,
        ].joined(separator: "\n").utf8).write(to: sandboxed)
        let both = TelegramActivityLog.read([direct, sandboxed])
        XCTAssertEqual(both.total, 4)
        XCTAssertEqual(both.entries.map(\.action), ["b4", "a3", "b2", "a1"])
        XCTAssertEqual(TelegramActivityLog.read([direct, sandboxed], limit: 2).entries.map(\.action), ["b4", "a3"])
        XCTAssertEqual(TelegramActivityLog.read([direct, root.appendingPathComponent("absent.log")]), TelegramActivityLog.read(direct))

        let exported = root.appendingPathComponent("export.jsonl")
        try TelegramActivityLog.export([direct, sandboxed], to: exported)
        XCTAssertEqual(TelegramActivityLog.read(exported).total, 4)

        try TelegramActivityLog.clear([direct, sandboxed, root.appendingPathComponent("absent.log")])
        XCTAssertEqual(TelegramActivityLog.read([direct, sandboxed]), .empty)
    }
}
