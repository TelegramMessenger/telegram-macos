import Foundation
import XCTest
@testable import LocalAgent

final class LocalAgentSandboxFolderTests: LocalAgentTestCase {
    private let group = URL(fileURLWithPath: "/Users/me/Library/Group Containers/6N38VWS5BX.ru.keepcoder.Telegram", isDirectory: true)
    private let support = URL(fileURLWithPath: "/Users/me/Library/Application Support", isDirectory: true)

    func testTheDirectBuildReadsDictatorsOwnFolder() {
        let folder = LocalAgentPermissions.folder(override: nil, sandboxed: false, group: group, applicationSupport: support)
        XCTAssertEqual(folder.path, "/Users/me/Library/Application Support/AgentHarness")
    }

    func testTheSandboxedBuildReadsTheFolderDictatorSharesInTheGroupContainer() {
        let folder = LocalAgentPermissions.folder(override: nil, sandboxed: true, group: group, applicationSupport: URL(fileURLWithPath: "/Users/me/Library/Containers/ru.keepcoder.Telegram/Data/Library/Application Support", isDirectory: true))
        XCTAssertEqual(folder.path, "/Users/me/Library/Group Containers/6N38VWS5BX.ru.keepcoder.Telegram/AgentHarness")
        XCTAssertEqual(folder.appendingPathComponent(LocalAgentPermissions.fileName).path, "/Users/me/Library/Group Containers/6N38VWS5BX.ru.keepcoder.Telegram/AgentHarness/telegram-permissions.json")
    }

    func testTheSandboxedBuildWithoutAGroupFallsBackToItsContainer() {
        let folder = LocalAgentPermissions.folder(override: nil, sandboxed: true, group: nil, applicationSupport: support)
        XCTAssertEqual(folder.path, "/Users/me/Library/Application Support/AgentHarness")
    }

    func testTheHarnessHomeOverrideWinsEverywhere() {
        XCTAssertEqual(LocalAgentPermissions.folder(override: "/tmp/harness", sandboxed: true, group: group, applicationSupport: support).path, "/tmp/harness")
        XCTAssertEqual(LocalAgentPermissions.folder(override: "", sandboxed: true, group: group, applicationSupport: support).path, group.appendingPathComponent("AgentHarness").path)
    }

    func testTheDirectBuildStillManagesTheApp() {
        XCTAssertEqual(DictatorInstaller.managesApp, !LocalAgentClient.isSandboxed)
    }
}
