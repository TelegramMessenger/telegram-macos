import XCTest
@testable import LocalAgent

final class AIAgentAccessTests: LocalAgentTestCase {
    func testReadOnlyDeniesWritesAndKeepsReads() {
        let write = LocalAgentPermissions.defaultActions.first { $0.value == .confirm }!.key
        let read = "mini_app_read"
        XCTAssertEqual(LocalAgentPermissions.defaultActions[read], .allow)
        let permissions = LocalAgentPermissions().limited(by: AIAgentAccess(level: .readOnly), allowedChats: nil)
        XCTAssertEqual(permissions.rule(for: write), .deny)
        XCTAssertEqual(permissions.rule(for: read), .allow)
    }

    func testAskConfirmsWritesEvenWithFullAccess() {
        let write = LocalAgentPermissions.defaultActions.first { $0.value == .confirm }!.key
        let permissions = LocalAgentPermissions(fullAccess: true).limited(by: AIAgentAccess(level: .ask), allowedChats: nil)
        XCTAssertEqual(permissions.rule(for: write), .confirm)
    }

    func testFolderScopeBlocksChatsOutsideIt() {
        let permissions = LocalAgentPermissions().limited(by: AIAgentAccess(folders: [2]), allowedChats: ["user-1"])
        XCTAssertFalse(permissions.isBlocked(LocalAgentChat(id: "user-1", title: "A", kind: .user, username: nil, unread: 0)))
        XCTAssertTrue(permissions.isBlocked(LocalAgentChat(id: "user-2", title: "B", kind: .user, username: nil, unread: 0)))
    }

    func testStoreDropsDefaultEntries() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = AIAgentAccessStore(url: url)
        store.set(AIAgentAccess(level: .readOnly, folders: [3]), for: "agent-7")
        XCTAssertEqual(AIAgentAccessStore(url: url).access(for: "agent-7"), AIAgentAccess(level: .readOnly, folders: [3]))
        store.set(AIAgentAccess(), for: "agent-7")
        XCTAssertEqual(AIAgentAccessStore(url: url).access(for: "agent-7"), AIAgentAccess())
    }
}
