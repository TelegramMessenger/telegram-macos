import XCTest
@testable import LocalAgent

final class AIAssistantDamagedStorageTests: LocalAgentTestCase {
    private var directory = URL(fileURLWithPath: NSTemporaryDirectory())
    private let logLock = NSLock()
    private var logged: [String] = []

    override func setUp() {
        super.setUp()
        directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("damaged-storage-\(UUID().uuidString)", isDirectory: true)
        AIAssistantTestStorage.configure(directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        AIAssistantStorageLog.setSink { [weak self] text in
            guard let self else {
                return
            }
            self.logLock.lock()
            self.logged.append(text)
            self.logLock.unlock()
        }
    }

    override func tearDown() {
        AIAssistantHistory.flushAll()
        AIAssistantStorageLog.setSink { _ in }
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private var log: [String] {
        logLock.lock()
        defer { logLock.unlock() }
        return logged
    }

    private func names(_ prefix: String) -> [String] {
        let all = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return all.filter { $0.hasPrefix(prefix) }.sorted()
    }

    private func storedHistory() throws -> [[String: Any]] {
        let data = try Data(assistantContentsOf: directory.appendingPathComponent("history.json"))
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
    }

    private func writeThreeRecordsWithTheSecondFromANewerBuild() throws -> Data {
        let history = AIAssistantHistory(directory: directory)
        history.append(outgoing: true, text: "first")
        history.append(outgoing: false, text: "second")
        history.append(outgoing: true, text: "third")
        AIAssistantHistory.flushAll()
        var stored = try storedHistory()
        XCTAssertEqual(stored.count, 3)
        stored[1]["kind"] = "hologram"
        let data = try JSONSerialization.data(withJSONObject: stored)
        try data.writeAssistantFixture(to: directory.appendingPathComponent("history.json"))
        return data
    }

    func testAHistoryRecordThisBuildCannotReadDoesNotTakeTheOthersWithIt() throws {
        let original = try writeThreeRecordsWithTheSecondFromANewerBuild()
        let history = AIAssistantHistory(directory: directory)
        XCTAssertEqual(history.records.map(\.text), ["first", "third"])
        history.append(outgoing: true, text: "fourth")
        AIAssistantHistory.flushAll()
        XCTAssertEqual(try storedHistory().compactMap { $0["text"] as? String }, ["first", "third", "fourth"])
        let copies = names("history.damaged-")
        XCTAssertEqual(copies.count, 1, "the file with the unreadable record is kept beside the history")
        XCTAssertEqual(try Data(assistantContentsOf: directory.appendingPathComponent(try XCTUnwrap(copies.first))), original)
        XCTAssertTrue(log.contains { $0.contains("history.json") && $0.contains("can't read") })
    }

    func testReopeningAHistoryWithAnUnreadableRecordKeepsOneCopyNotOnePerOpen() throws {
        _ = try writeThreeRecordsWithTheSecondFromANewerBuild()
        for _ in 0 ..< 4 {
            XCTAssertEqual(AIAssistantHistory(directory: directory).records.count, 2)
        }
        XCTAssertEqual(names("history.damaged-").count, 1)
    }

    func testADamagedHistoryFileIsKeptAsideNotOverwritten() throws {
        let garbage = Data("{\"this is\": not a history".utf8)
        try garbage.writeAssistantFixture(to: directory.appendingPathComponent("history.json"))
        let pages = directory.appendingPathComponent("widget-pages", isDirectory: true)
        try FileManager.default.createDirectory(at: pages, withIntermediateDirectories: true)
        try Data("<b>page</b>".utf8).writeAssistantFixture(to: pages.appendingPathComponent("abc.html"))

        let history = AIAssistantHistory(directory: directory)
        XCTAssertTrue(history.records.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("history.json").path), "nothing can save over the damaged file")
        let copies = names("history.damaged-")
        XCTAssertEqual(copies.count, 1)
        history.append(outgoing: true, text: "after")
        AIAssistantHistory.flushAll()
        XCTAssertEqual(try storedHistory().compactMap { $0["text"] as? String }, ["after"])
        XCTAssertEqual(try Data(assistantContentsOf: directory.appendingPathComponent(try XCTUnwrap(copies.first))), garbage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pages.appendingPathComponent("abc.html").path), "pages no record uses are still collected, so a kept copy never makes the folder grow without end")
        XCTAssertTrue(log.contains { $0.contains("history.json") && $0.contains("kept aside") })
    }

    func testClearingTheHistoryAlsoRemovesTheCopiesKeptAside() throws {
        try Data("{\"this is\": not a history".utf8).writeAssistantFixture(to: directory.appendingPathComponent("history.json"))
        let history = AIAssistantHistory(directory: directory)
        history.append(outgoing: true, text: "after")
        XCTAssertEqual(names("history.damaged-").count, 1)
        history.clear()
        AIAssistantHistory.flushAll()
        XCTAssertEqual(names("history.damaged-"), [], "what the user cleared is not left in a side file")
        XCTAssertEqual(try storedHistory().count, 0)
    }

    func testAHealthyHistoryFileIsLeftAlone() throws {
        let history = AIAssistantHistory(directory: directory)
        history.append(outgoing: true, text: "one")
        history.append(outgoing: false, text: "two")
        AIAssistantHistory.flushAll()
        let before = try Data(assistantContentsOf: directory.appendingPathComponent("history.json"))
        let reopened = AIAssistantHistory(directory: directory)
        XCTAssertEqual(reopened.records.map(\.text), ["one", "two"])
        XCTAssertEqual(try Data(assistantContentsOf: directory.appendingPathComponent("history.json")), before)
        XCTAssertTrue(names("history.damaged-").isEmpty)
        XCTAssertTrue(log.isEmpty)
    }

    func testUnusedWidgetPagesAreStillRemovedWhenNothingIsDamaged() throws {
        let big = "<!doctype html><div>" + String(repeating: "y", count: 4000) + "</div>"
        let history = AIAssistantHistory(directory: directory)
        let record = history.append(outgoing: false, text: "", widget: AIAssistantRecord.Widget(html: big, width: 0, height: 0, data: nil))
        AIAssistantHistory.flushAll()
        let pages = directory.appendingPathComponent("widget-pages", isDirectory: true)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: pages.path).filter { $0.hasSuffix(".html") }.count, 1)
        history.remove(ids: [record.id])
        history.append(outgoing: true, text: "next")
        AIAssistantHistory.flushAll()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: pages.path).filter { $0.hasSuffix(".html") }.count, 0)
    }

    func testAChatWhoseHistoryWasKeptAsideIsNotBlank() throws {
        XCTAssertTrue(AIAssistantHistory(directory: directory).isBlank, "a chat nobody wrote in")
        try Data("{\"this is\": not a history".utf8).writeAssistantFixture(to: directory.appendingPathComponent("history.json"))
        let history = AIAssistantHistory(directory: directory)
        XCTAssertTrue(history.records.isEmpty)
        XCTAssertTrue(history.hasCopyKeptAside)
        XCTAssertFalse(history.isBlank, "an empty chat with a copy kept aside is not thrown away as unused")
        XCTAssertFalse(AIAssistantHistory(directory: directory).isBlank, "and still isn't the next time it is opened")
        history.clear()
        XCTAssertTrue(history.isBlank, "once the user cleared it, it is an unused chat again")
        XCTAssertTrue(AIAssistantHistory(directory: directory).isBlank)
    }

    func testPagesOnlyACopyKeptAsideRefersToAreKeptWithIt() throws {
        let big = "<!doctype html><div>" + String(repeating: "y", count: 4000) + "</div>"
        let other = "<!doctype html><div>" + String(repeating: "z", count: 4000) + "</div>"
        let writer = AIAssistantHistory(directory: directory)
        writer.append(outgoing: true, text: "first")
        writer.append(outgoing: false, text: "", widget: AIAssistantRecord.Widget(html: big, width: 0, height: 0, data: nil))
        let dropped = writer.append(outgoing: false, text: "", widget: AIAssistantRecord.Widget(html: other, width: 0, height: 0, data: nil))
        AIAssistantHistory.flushAll()
        let pages = directory.appendingPathComponent("widget-pages", isDirectory: true)
        let page = pages.appendingPathComponent(AIAssistantWidgetPages.name(big) + ".html")
        let unused = pages.appendingPathComponent(AIAssistantWidgetPages.name(other) + ".html")
        XCTAssertTrue(FileManager.default.fileExists(atPath: page.path))
        writer.remove(ids: [dropped.id])
        AIAssistantHistory.flushAll()
        XCTAssertFalse(FileManager.default.fileExists(atPath: unused.path))
        try Data(other.utf8).writeAssistantFixture(to: unused)

        var stored = try storedHistory()
        XCTAssertEqual(stored.count, 2)
        stored[1]["kind"] = "hologram"
        try JSONSerialization.data(withJSONObject: stored).writeAssistantFixture(to: directory.appendingPathComponent("history.json"))

        let history = AIAssistantHistory(directory: directory)
        XCTAssertEqual(history.records.map(\.text), ["first"])
        XCTAssertEqual(names("history.damaged-").count, 1)
        history.append(outgoing: true, text: "after")
        AIAssistantHistory.flushAll()
        XCTAssertTrue(FileManager.default.fileExists(atPath: page.path), "the copy is no use without the page its record points at")
        XCTAssertFalse(FileManager.default.fileExists(atPath: unused.path), "a page nothing points at is still collected")
        history.clear()
        history.append(outgoing: true, text: "fresh")
        AIAssistantHistory.flushAll()
        XCTAssertFalse(FileManager.default.fileExists(atPath: page.path), "cleared with the copy")
    }

    func testPageNamesAreFoundInAFileThatIsNotValidJSON() {
        let name = String(repeating: "ab", count: 32)
        let other = String(repeating: "0f", count: 32)
        let data = Data("{\"html\":\"page:\(name)\"},,,\u{0}garbage page:short page:\(String(repeating: "zz", count: 32)) \"page:\(other)".utf8) + Data([0xFF, 0xFE]) + Data("page:\(name)".utf8)
        XCTAssertEqual(AIAssistantWidgetPages.names(in: data), [name, other])
        XCTAssertEqual(AIAssistantWidgetPages.names(in: Data()), [])
        XCTAssertEqual(AIAssistantWidgetPages.names(in: Data("page:".utf8)), [])
        XCTAssertEqual(AIAssistantWidgetPages.names(in: Data("page:\(name)".utf8).dropFirst(0)), [name])
        XCTAssertEqual(AIAssistantWidgetPages.names(in: Data("xxpage:\(name)".utf8).dropFirst(2)), [name], "a slice does not start at zero")
    }

    func testCopiesAreListedOldestFirstAlsoWithinOneSecond() throws {
        let file = directory.appendingPathComponent("history.json")
        for name in ["history.damaged-100-10.json", "history.damaged-100.json", "history.damaged-99.json", "history.damaged-100-2.json", "history.damaged-.json", "history.damaged-abc.json", "history.damaged-100-2-3.json", "history.damaged-100.txt"] {
            try Data("x".utf8).writeAssistantFixture(to: directory.appendingPathComponent(name))
        }
        XCTAssertEqual(AIAssistantDamagedFile.copies(of: file).map(\.lastPathComponent), ["history.damaged-99.json", "history.damaged-100.json", "history.damaged-100-2.json", "history.damaged-100-10.json"])
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var made: [String] = []
        for step in 0 ..< 3 {
            try Data("garbage \(step)".utf8).writeAssistantFixture(to: file)
            made.append(try XCTUnwrap(AIAssistantDamagedFile.setAside(file, keepingOriginal: false, now: now)).lastPathComponent)
        }
        let kept = AIAssistantDamagedFile.copies(of: file)
        XCTAssertEqual(kept.map(\.lastPathComponent), Array(made.suffix(2)), "the two newest are the ones kept, not the two whose names sort last")
        XCTAssertEqual(try String(assistantContentsOf: try XCTUnwrap(kept.last), encoding: .utf8), "garbage 2")
    }

    func testAChatThatCantBeReadKeepsItsNumberAndItsHistory() throws {
        let store = AIAssistantConversations(directory: directory)
        _ = store.create()
        let lost = store.create()
        let folder = store.historyDirectory(lost.id)
        AIAssistantHistory(directory: folder).append(outgoing: true, text: "what the user wrote")
        AIAssistantHistory.flushAll()
        let file = directory.appendingPathComponent("conversations.json")
        var stored = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(assistantContentsOf: file)) as? [String: Any])
        var list = try XCTUnwrap(stored["conversations"] as? [[String: Any]])
        let index = try XCTUnwrap(list.firstIndex { ($0["id"] as? NSNumber)?.int32Value == lost.id })
        list[index]["created"] = "not a number"
        stored["conversations"] = list
        try JSONSerialization.data(withJSONObject: stored).writeAssistantFixture(to: file)

        let reopened = AIAssistantConversations(directory: directory)
        XCTAssertNil(reopened.conversation(lost.id))
        XCTAssertEqual(reopened.reserved, [lost.id])
        let next = reopened.create()
        XCTAssertNotEqual(next.id, lost.id, "the number still belongs to the chat that couldn't be read")
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("history.json").path), "a new chat didn't wipe its history")
        XCTAssertNotNil(reopened.createTemporary())
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("history.json").path))

        let later = AIAssistantConversations(directory: directory)
        XCTAssertEqual(later.reserved, [lost.id], "remembered after the file was written again without the unreadable chat")
        XCTAssertNotEqual(later.create().id, lost.id)
        XCTAssertEqual(AIAssistantHistory(directory: folder).records.map(\.text), ["what the user wrote"])
    }

    func testChatsOfAConversationsFileThatCantBeReadAtAllKeepTheirHistories() throws {
        let store = AIAssistantConversations(directory: directory)
        let first = store.create()
        let second = store.create()
        for conversation in [first, second] {
            AIAssistantHistory(directory: store.historyDirectory(conversation.id)).append(outgoing: true, text: "chat \(conversation.id)")
        }
        AIAssistantHistory.flushAll()
        try Data("[1, 2, 3".utf8).writeAssistantFixture(to: directory.appendingPathComponent("conversations.json"))

        let reopened = AIAssistantConversations(directory: directory)
        XCTAssertEqual(reopened.reserved, [first.id, second.id])
        let next = reopened.create()
        XCTAssertFalse([first.id, second.id].contains(next.id))
        for conversation in [first, second] {
            XCTAssertEqual(AIAssistantHistory(directory: directory.appendingPathComponent("chat-\(conversation.id)")).records.map(\.text), ["chat \(conversation.id)"])
        }
        XCTAssertEqual(names("conversations.damaged-").count, 1)
        XCTAssertEqual(AIAssistantConversations(directory: directory).reserved, [first.id, second.id])
    }

    func testChatFoldersWithoutAListKeepTheirNumbers() throws {
        let store = AIAssistantConversations(directory: directory)
        let first = store.create()
        let second = store.create()
        for conversation in [first, second] {
            AIAssistantHistory(directory: store.historyDirectory(conversation.id)).append(outgoing: true, text: "chat \(conversation.id)")
        }
        AIAssistantHistory.flushAll()
        let file = directory.appendingPathComponent("conversations.json")
        try FileManager.default.removeItem(at: file)

        let reopened = AIAssistantConversations(directory: directory)
        XCTAssertEqual(reopened.reserved, [first.id, second.id], "a list that is gone doesn't make its chats' folders free to take")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "opening the store writes nothing when there was no list")
        let next = reopened.create()
        XCTAssertFalse([first.id, second.id].contains(next.id))
        for conversation in [first, second] {
            XCTAssertEqual(AIAssistantHistory(directory: directory.appendingPathComponent("chat-\(conversation.id)")).records.map(\.text), ["chat \(conversation.id)"])
        }
        XCTAssertEqual(AIAssistantConversations(directory: directory).reserved, [first.id, second.id], "and the first save remembers them")
    }

    func testAReservedListThatCantBeReadIsBuiltAgainFromTheFolders() throws {
        let store = AIAssistantConversations(directory: directory)
        _ = store.create()
        let lost = store.create()
        let folder = store.historyDirectory(lost.id)
        AIAssistantHistory(directory: folder).append(outgoing: true, text: "what the user wrote")
        AIAssistantHistory.flushAll()
        let file = directory.appendingPathComponent("conversations.json")
        for broken in ["\(lost.id)" as Any, ["id": lost.id] as Any, ["x"] as Any] {
            var stored = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(assistantContentsOf: file)) as? [String: Any])
            let list = try XCTUnwrap(stored["conversations"] as? [[String: Any]])
            stored["conversations"] = list.filter { ($0["id"] as? NSNumber)?.int32Value != lost.id }
            stored["reserved"] = broken
            try JSONSerialization.data(withJSONObject: stored).writeAssistantFixture(to: file)
            let reopened = AIAssistantConversations(directory: directory)
            XCTAssertEqual(reopened.reserved, [lost.id], "\(broken)")
            XCTAssertNotEqual(reopened.create().id, lost.id, "\(broken)")
            XCTAssertEqual(AIAssistantHistory(directory: folder).records.map(\.text), ["what the user wrote"], "\(broken)")
        }
    }

    func testAListThatCouldNotBeKeptAsideIsNotWrittenOverWhenTheStoreOpens() throws {
        let store = AIAssistantConversations(directory: directory)
        _ = store.create()
        let lost = store.create()
        AIAssistantHistory(directory: store.historyDirectory(lost.id)).append(outgoing: true, text: "what the user wrote")
        AIAssistantHistory.flushAll()
        let file = directory.appendingPathComponent("conversations.json")
        var stored = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(assistantContentsOf: file)) as? [String: Any])
        var list = try XCTUnwrap(stored["conversations"] as? [[String: Any]])
        let index = try XCTUnwrap(list.firstIndex { ($0["id"] as? NSNumber)?.int32Value == lost.id })
        list[index]["created"] = "not a number"
        stored["conversations"] = list
        try JSONSerialization.data(withJSONObject: stored).writeAssistantFixture(to: file)
        let damaged = try Data(assistantContentsOf: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path) }

        let reopened = AIAssistantConversations(directory: directory)
        XCTAssertEqual(names("conversations.damaged-"), [])
        XCTAssertEqual(reopened.reserved, [lost.id], "the number is kept for this run")
        XCTAssertEqual(try Data(assistantContentsOf: file), damaged, "the only copy of the entry that can't be read is not written over just by opening the store")
        XCTAssertEqual(AIAssistantConversations(directory: directory).reserved, [lost.id], "and the next run finds it again")
    }

    private func takeEveryCopyName(of name: String) throws -> [URL] {
        let now = Int(Date().timeIntervalSince1970)
        var taken: [URL] = []
        for stamp in now ... now + 5 {
            for index in 0 ..< 10 {
                let url = directory.appendingPathComponent("\(name).damaged-\(stamp)" + (index == 0 ? "" : "-\(index + 1)") + ".json")
                try Data("taken".utf8).writeAssistantFixture(to: url)
                taken.append(url)
            }
        }
        return taken
    }

    func testAHistoryThatCouldNotBeKeptAsideIsNotWrittenOverByTheNextMessage() throws {
        AIAssistantHistory.copyRetryInterval = 0
        defer { AIAssistantHistory.copyRetryInterval = 2 }
        let file = directory.appendingPathComponent("history.json")
        let garbage = Data("{\"this is\": not a history".utf8)
        try garbage.writeAssistantFixture(to: file)
        let taken = try takeEveryCopyName(of: "history")

        let history = AIAssistantHistory(directory: directory)
        XCTAssertTrue(history.records.isEmpty)
        XCTAssertEqual(try Data(assistantContentsOf: file), garbage, "it could not be moved aside, so it is still where it was")
        history.append(outgoing: true, text: "after")
        AIAssistantHistory.flushAll()
        XCTAssertEqual(try Data(assistantContentsOf: file), garbage, "the only copy of what couldn't be read is not replaced by one new message")

        for url in taken {
            try FileManager.default.removeItem(at: url)
        }
        history.append(outgoing: false, text: "later")
        AIAssistantHistory.flushAll()
        XCTAssertEqual(try storedHistory().compactMap { $0["text"] as? String }, ["after", "later"], "once a copy can be made, the chat is saved again, with what was said meanwhile")
        let copies = names("history.damaged-")
        XCTAssertEqual(copies.count, 1)
        XCTAssertEqual(try Data(assistantContentsOf: directory.appendingPathComponent(try XCTUnwrap(copies.first))), garbage)
    }

    func testAChatWhoseDamagedFileCouldNotBeKeptAsideIsNotCalledBlank() throws {
        let file = directory.appendingPathComponent("history.json")
        let garbage = Data("{\"this is\": not a history".utf8)
        try garbage.writeAssistantFixture(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path) }

        let history = AIAssistantHistory(directory: directory)
        XCTAssertTrue(history.records.isEmpty)
        XCTAssertEqual(names("history.damaged-"), [], "nothing can be created in this folder, so no copy was made")
        XCTAssertFalse(history.isBlank, "a chat called blank is removed with its files, and this one holds the only copy of what couldn't be read")
        XCTAssertEqual(try Data(assistantContentsOf: file), garbage)
    }

    func testClearingAHistoryThatCouldNotBeKeptAsideWritesOverIt() throws {
        let file = directory.appendingPathComponent("history.json")
        try Data("{\"this is\": not a history".utf8).writeAssistantFixture(to: file)
        let taken = try takeEveryCopyName(of: "history")
        let history = AIAssistantHistory(directory: directory)
        history.clear()
        history.append(outgoing: true, text: "fresh")
        AIAssistantHistory.flushAll()
        XCTAssertEqual(try storedHistory().compactMap { $0["text"] as? String }, ["fresh"], "the user asked for everything to go")
        XCTAssertEqual(names("history.damaged-"), [])
        XCTAssertTrue(taken.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
    }

    func testAListThatCouldNotBeKeptAsideIsNotWrittenOverByTheNextChange() throws {
        let store = AIAssistantConversations(directory: directory)
        let kept = store.create()
        let file = directory.appendingPathComponent("conversations.json")
        var stored = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(assistantContentsOf: file)) as? [String: Any])
        var list = try XCTUnwrap(stored["conversations"] as? [[String: Any]])
        let index = try XCTUnwrap(list.firstIndex { ($0["id"] as? NSNumber)?.int32Value == kept.id })
        list[index]["created"] = "not a number"
        stored["conversations"] = list
        try JSONSerialization.data(withJSONObject: stored).writeAssistantFixture(to: file)
        let damaged = try Data(assistantContentsOf: file)
        let taken = try takeEveryCopyName(of: "conversations")

        let reopened = AIAssistantConversations(directory: directory)
        let made = reopened.create()
        XCTAssertEqual(try Data(assistantContentsOf: file), damaged, "a new chat in the list is not worth the only copy of the entry that can't be read")
        for url in taken {
            try FileManager.default.removeItem(at: url)
        }
        _ = reopened.create()
        let saved = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(assistantContentsOf: file)) as? [String: Any])
        let ids = (saved["conversations"] as? [[String: Any]])?.compactMap { ($0["id"] as? NSNumber)?.int32Value } ?? []
        XCTAssertTrue(ids.contains(made.id), "the list is saved again once a copy exists: \(ids)")
        let copies = names("conversations.damaged-")
        XCTAssertEqual(copies.count, 1)
        XCTAssertEqual(try Data(assistantContentsOf: directory.appendingPathComponent(try XCTUnwrap(copies.first))), damaged)
    }

    func testAHistoryOpenedWhileItsFileIsBeingWrittenReadsWhatIsBeingWritten() throws {
        let folder = directory.appendingPathComponent("chat-7", isDirectory: true)
        let history = AIAssistantHistory(directory: folder)
        let filler = String(repeating: "a line of the reply ", count: 40)
        for index in 0 ..< 4000 {
            history.append(outgoing: index % 2 == 0, text: "\(index) " + filler)
        }
        AIAssistantHistory.flushAll()
        history.append(outgoing: true, text: "the newest message")
        let saver = AIAssistantHistorySaver.saver(for: folder.appendingPathComponent("history.json"))
        let deadline = Date().addingTimeInterval(10)
        while !saver.isWriting, Date() < deadline {
            usleep(100)
        }
        XCTAssertTrue(saver.isWriting, "the write never began")
        XCTAssertEqual(AIAssistantHistory(directory: folder).records.last?.text, "the newest message", "a second reader waits for the write instead of reading the file from before it")
    }

    func testAHealthyConversationsFileReservesNothing() throws {
        let store = AIAssistantConversations(directory: directory)
        let first = store.create()
        XCTAssertTrue(store.delete(first.id))
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("chat-9"), withIntermediateDirectories: true)
        let reopened = AIAssistantConversations(directory: directory)
        XCTAssertEqual(reopened.reserved, [], "a leftover folder is not a lost chat while the list can be read")
        XCTAssertEqual(reopened.create().id, first.id)
        let saved = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(assistantContentsOf: directory.appendingPathComponent("conversations.json"))) as? [String: Any])
        XCTAssertNil(saved["reserved"])
    }

    func testOnlyTheNewestDamagedCopiesAreKept() throws {
        let file = directory.appendingPathComponent("history.json")
        var kept: [URL] = []
        for step in 0 ..< 4 {
            try Data("garbage \(step)".utf8).writeAssistantFixture(to: file)
            let copy = try XCTUnwrap(AIAssistantDamagedFile.setAside(file, keepingOriginal: false, now: Date(timeIntervalSince1970: 1_700_000_000 + Double(step))))
            kept.append(copy)
        }
        let copies = AIAssistantDamagedFile.copies(of: file)
        XCTAssertEqual(copies.count, AIAssistantDamagedFile.maximumCopies)
        XCTAssertEqual(copies.map(\.lastPathComponent), kept.suffix(2).map(\.lastPathComponent))
        XCTAssertEqual(try String(assistantContentsOf: try XCTUnwrap(copies.last), encoding: .utf8), "garbage 3")
    }

    func testTwoDamagedFilesInTheSameSecondBothSurvive() throws {
        let file = directory.appendingPathComponent("history.json")
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        try Data("a".utf8).writeAssistantFixture(to: file)
        let first = try XCTUnwrap(AIAssistantDamagedFile.setAside(file, keepingOriginal: false, now: now))
        try Data("b".utf8).writeAssistantFixture(to: file)
        let second = try XCTUnwrap(AIAssistantDamagedFile.setAside(file, keepingOriginal: false, now: now))
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(try String(assistantContentsOf: first, encoding: .utf8), "a")
        XCTAssertEqual(try String(assistantContentsOf: second, encoding: .utf8), "b")
    }

    func testAConversationThisBuildCannotReadDoesNotTakeTheOthersWithIt() throws {
        let store = AIAssistantConversations(directory: directory)
        let first = store.create()
        let second = store.create()
        let file = directory.appendingPathComponent("conversations.json")
        var stored = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(assistantContentsOf: file)) as? [String: Any])
        var list = try XCTUnwrap(stored["conversations"] as? [[String: Any]])
        let index = try XCTUnwrap(list.firstIndex { ($0["id"] as? NSNumber)?.int32Value == first.id })
        list[index]["id"] = "not a number"
        stored["conversations"] = list
        let original = try JSONSerialization.data(withJSONObject: stored)
        try original.writeAssistantFixture(to: file)

        let reopened = AIAssistantConversations(directory: directory)
        XCTAssertNotNil(reopened.conversation(second.id))
        XCTAssertNil(reopened.conversation(first.id))
        _ = reopened.create()
        XCTAssertNotNil(AIAssistantConversations(directory: directory).conversation(second.id), "a save keeps the readable conversations")
        let copies = names("conversations.damaged-")
        XCTAssertEqual(copies.count, 1)
        XCTAssertEqual(try Data(assistantContentsOf: directory.appendingPathComponent(try XCTUnwrap(copies.first))), original)
    }

    func testADamagedConversationsFileIsKeptAsideNotOverwritten() throws {
        let garbage = Data("[1, 2, 3".utf8)
        let file = directory.appendingPathComponent("conversations.json")
        try garbage.writeAssistantFixture(to: file)
        let store = AIAssistantConversations(directory: directory)
        XCTAssertEqual(store.conversations.count, 1)
        let copies = names("conversations.damaged-")
        XCTAssertEqual(copies.count, 1)
        _ = store.create()
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(try Data(assistantContentsOf: directory.appendingPathComponent(try XCTUnwrap(copies.first))), garbage)
        XCTAssertEqual(names("conversations.damaged-"), copies)
    }

    func testAHealthyConversationsFileIsLeftAlone() throws {
        let store = AIAssistantConversations(directory: directory)
        let created = store.create()
        let file = directory.appendingPathComponent("conversations.json")
        let before = try Data(assistantContentsOf: file)
        let reopened = AIAssistantConversations(directory: directory)
        XCTAssertNotNil(reopened.conversation(created.id))
        XCTAssertEqual(try Data(assistantContentsOf: file), before)
        XCTAssertTrue(names("conversations.damaged-").isEmpty)
        XCTAssertTrue(log.isEmpty)
    }

    func testAHistorySaveThatFailsIsLoggedNotSwallowed() throws {
        let blocker = directory.appendingPathComponent("blocker")
        try Data("file".utf8).writeAssistantFixture(to: blocker)
        let history = AIAssistantHistory(directory: blocker.appendingPathComponent("chat", isDirectory: true))
        history.append(outgoing: true, text: "lost")
        AIAssistantHistory.flushAll()
        XCTAssertTrue(log.contains { $0.contains("history.json") && $0.contains("not saved") }, "\(log)")
    }

    func testALossyArraySkipsElementsOfAnyJSONType() throws {
        let data = Data("[1, \"two\", null, {\"a\": 1}, [3], 4, true]".utf8)
        let decoded = try JSONDecoder().decode(AIAssistantLossyArray<Int>.self, from: data)
        XCTAssertEqual(decoded.elements, [1, 4])
        XCTAssertEqual(decoded.dropped, 5)
    }
}
