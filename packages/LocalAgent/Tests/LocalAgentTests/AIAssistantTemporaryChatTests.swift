import XCTest
@testable import LocalAgent

final class AIAssistantTemporaryChatTests: LocalAgentTestCase {
    private func directory() -> URL {
        return AIAssistantTestStorage.configure(URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("la-temporary-\(UUID().uuidString)"))
    }

    func testATemporaryChatIsNeverWrittenToDisk() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AIAssistantConversations(directory: root)
        let kept = store.create(title: "Kept")
        guard let temporary = store.createTemporary() else {
            return XCTFail("no temporary chat")
        }
        XCTAssertTrue(temporary.isTemporary)
        XCTAssertFalse(temporary.isDisposable, "a blank temporary chat isn't reused as a new chat")
        XCTAssertEqual(temporary.title, AIAssistantConversations.temporaryTitle)
        XCTAssertEqual(store.current, temporary.id)
        store.touch(temporary.id, firstMessage: "my salary is 5000")
        XCTAssertEqual(store.conversation(temporary.id)?.title, AIAssistantConversations.temporaryTitle, "the first message doesn't become a title")

        let history = AIAssistantHistory(directory: store.historyDirectory(temporary.id), persistent: false)
        history.append(outgoing: true, text: "my salary is 5000")
        let stored = history.storeAttachment(Data([1, 2, 3]), name: "payslip.pdf")
        XCTAssertNotNil(stored)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.historyDirectory(temporary.id).appendingPathComponent("history.json").path))
        XCTAssertTrue(store.historyDirectory(temporary.id).path.hasPrefix(root.appendingPathComponent("temporary").path))

        let reloaded = AIAssistantConversations(directory: root)
        XCTAssertNil(reloaded.conversation(temporary.id), "a relaunch has no temporary chat")
        XCTAssertNotNil(reloaded.conversation(kept.id))
        XCTAssertEqual(reloaded.current, AIAssistantConversation.mainId)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("temporary").path), "attachments left by a crash are removed on launch")
        let data = try Data(assistantContentsOf: root.appendingPathComponent("conversations.json"))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("temporary"))
    }

    func testAChatKeyFindsOnlyItsOwnConversation() {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AIAssistantConversations(directory: root)
        let account: Int64 = 438078
        let askedInGroup = store.chatConversation(peer: -100500, title: "Test")
        let other = store.create(title: "Other")
        XCTAssertEqual(store.conversation(chatKey: askedInGroup.chatKey(account: account), account: account)?.id, askedInGroup.id)
        XCTAssertEqual(store.conversation(chatKey: "\(account)-\(other.id)", account: account)?.id, other.id)
        XCTAssertEqual(store.conversation(chatKey: String(account), account: account)?.id, AIAssistantConversation.mainId)
        XCTAssertNil(store.conversation(chatKey: askedInGroup.chatKey(account: account), account: 1), "another account's key never lands here")
        XCTAssertNil(store.conversation(chatKey: "\(account)-9999", account: account))
        XCTAssertNil(store.conversation(chatKey: "\(account)-x", account: account))
        guard let temporary = store.createTemporary() else {
            return XCTFail("no temporary chat")
        }
        XCTAssertEqual(store.conversation(chatKey: temporary.chatKey(account: account), account: account)?.id, temporary.id)
        XCTAssertNil(store.conversation(chatKey: "\(account)-\(temporary.id)", account: account), "a temporary chat answers only to its own key")
        XCTAssertNil(store.conversation(chatKey: "\(account)-\(other.id)-\(temporary.created + 1)", account: account))
    }

    func testTheShareListHasEveryAIChatNewestFirstWithoutTemporaryOnes() {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AIAssistantConversations(directory: root)
        let older = store.create(title: "Older")
        let agent = store.create(title: "Translator", agent: 7)
        let newest = store.create(title: "Newest")
        store.update(older.id) { $0.updated = 100 }
        store.update(agent.id) { $0.updated = 300 }
        store.update(newest.id) { $0.updated = 500 }
        store.update(AIAssistantConversation.mainId) { $0.updated = 200 }
        _ = store.createTemporary()
        XCTAssertEqual(store.shareable.map(\.id), [newest.id, agent.id, AIAssistantConversation.mainId, older.id], "agents and the main chat are shareable, newest first")
        XCTAssertFalse(store.shareable.contains { $0.isTemporary })
    }

    func testATemporaryChatStaysOutOfListsAndLeavesNoFiles() {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AIAssistantConversations(directory: root)
        guard let temporary = store.createTemporary() else {
            return XCTFail("no temporary chat")
        }
        XCTAssertFalse(store.recents.contains { $0.id == temporary.id })
        XCTAssertFalse(store.pinned.contains { $0.id == temporary.id })
        XCTAssertFalse(store.search("").contains { $0.id == temporary.id })
        XCTAssertFalse(store.search("Temporary").contains { $0.id == temporary.id })
        XCTAssertEqual(store.temporary.map(\.id), [temporary.id])
        let folder = store.historyDirectory(temporary.id)
        let history = AIAssistantHistory(directory: folder, persistent: false)
        _ = history.storeVoice(Data([4, 5]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertTrue(store.delete(temporary.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "leaving the chat removes its files")
        XCTAssertTrue(store.temporary.isEmpty)
    }

    func testTemporaryChatKeysNeverMatchANormalChat() {
        let temporary = AIAssistantConversation(id: 5, title: "Temporary Chat", created: 1_730_700_000, updated: 1_730_700_000, temporary: true)
        let normal = AIAssistantConversation(id: 5, title: "Chat", created: 1_730_700_000, updated: 1_730_700_000)
        let key = temporary.chatKey(account: 42)
        XCTAssertEqual(key, "42-5-1730700000")
        XCTAssertNotEqual(key, normal.chatKey(account: 42))
        XCTAssertTrue(AIAssistantConversation.isTemporary(chatKey: key))
        XCTAssertFalse(AIAssistantConversation.isTemporary(chatKey: normal.chatKey(account: 42)))
        XCTAssertFalse(AIAssistantConversation.isTemporary(chatKey: "42"))
        XCTAssertFalse(AIAssistantConversation.isTemporary(chatKey: "42-5-x"))
        XCTAssertEqual(AIAssistantConversation.parse(chatKey: key)?.account, 42)
        XCTAssertEqual(AIAssistantConversation.parse(chatKey: key)?.conversation, 5)
    }

    func testPersistentHistoryStillSaves() {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        AIAssistantHistory(directory: root).append(outgoing: true, text: "kept")
        XCTAssertEqual(AIAssistantHistory(directory: root).records.map(\.text), ["kept"])
        XCTAssertTrue(AIAssistantHistory(directory: root, persistent: false).records.isEmpty, "a temporary history never reads an old file either")
    }

    func testAStreamFromATemporaryChatIsMarkedAndUntitled() {
        let path = NSTemporaryDirectory() + "la-temp-\(getpid()).sock"
        unlink(path)
        let server = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: path.utf8)
            raw[path.utf8.count] = 0
        }
        XCTAssertEqual(withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(server, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }, 0)
        XCTAssertEqual(Darwin.listen(server, 2), 0)
        defer {
            close(server)
            unlink(path)
        }
        var received: [String] = []
        let lock = NSLock()
        let done = expectation(description: "served")
        done.expectedFulfillmentCount = 2
        DispatchQueue.global().async {
            for _ in 0 ..< 2 {
                let fd = accept(server, nil, nil)
                var on: Int32 = 1
                setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
                let request = readMockHTTPRequest(from: fd)
                lock.lock()
                received.append(request)
                lock.unlock()
                let body = "{\"reply\":\"ok\"}\n"
                let response = "HTTP/1.1 200 OK\r\nContent-Type: application/x-ndjson\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                _ = response.withCString { write(fd, $0, strlen($0)) }
                close(fd)
                done.fulfill()
            }
        }
        let client = LocalAgentClient(socketPath: path)
        XCTAssertEqual(client.stream(chatKey: "42-5-1730700000", text: "hi", title: "Temporary Chat", onDelta: { _ in }), .success("ok"))
        XCTAssertEqual(client.stream(chatKey: "42-5", text: "hi", title: "Plans", onDelta: { _ in }), .success("ok"))
        wait(for: [done], timeout: 5)
        lock.lock()
        defer { lock.unlock() }
        XCTAssertEqual(received.count, 2)
        XCTAssertTrue(received[0].contains("\"temporary\":true"), received[0])
        XCTAssertFalse(received[0].contains("Temporary Chat"), "a temporary chat's title isn't sent")
        XCTAssertFalse(received[1].contains("\"temporary\""), received[1])
        XCTAssertTrue(received[1].contains("\"title\":\"Plans\""), received[1])
    }
}
