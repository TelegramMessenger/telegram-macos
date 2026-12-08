import XCTest
import ImageDecodeXPC
import ImageDecodeServer
@testable import LocalAgent

final class AIAssistantConversationsTests: LocalAgentTestCase {
    func testWidgetAskSendsOnlyPlainFollowUps() {
        XCTAssertNil(AIAssistantHistory.widgetAsk("refresh"), "other requests go to the widget's handler")
        XCTAssertEqual(AIAssistantHistory.widgetAsk("ask: Book the 7 pm one "), .some("Book the 7 pm one"))
        XCTAssertEqual(AIAssistantHistory.widgetAsk("ask:/new"), .some(nil), "commands are refused")
        XCTAssertEqual(AIAssistantHistory.widgetAsk("ask:Retry"), .some(nil))
        XCTAssertEqual(AIAssistantHistory.widgetAsk("ask:   "), .some(nil))
    }

    private var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("ai-conversations-\(UUID().uuidString)")
        AIAssistantTestStorage.configure(directory)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func prepareImage(_ file: AIAssistantRecord.IncomingFile) throws -> AIAssistantRecord.IncomingFile {
        let service = ImageDecodeService()
        service.requiresSandbox = false
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        defer {
            service.invalidateAll()
            listener.invalidate()
        }
        let endpoint = listener.endpoint
        let client = ImageDecodeClient { NSXPCConnection(listenerEndpoint: endpoint) }
        return try prepareImage(file, client: client)
    }

    private func prepareImage(_ file: AIAssistantRecord.IncomingFile, client: ImageDecodeClient) throws -> AIAssistantRecord.IncomingFile {
        let done = expectation(description: "image metadata prepared")
        var prepared: AIAssistantRecord.IncomingFile?
        file.prepareImageMetadata(client: client) { value in
            XCTAssertFalse(Thread.isMainThread)
            prepared = value
            done.fulfill()
        }
        wait(for: [done], timeout: 15)
        return try XCTUnwrap(prepared)
    }

    func testRepeatedGuestFilenameKeepsEachDeliveryInItsOwnHistoryFile() throws {
        let history = AIAssistantHistory(directory: directory)
        for duration in [Optional(12), nil] {
            let clips = [Data("first clip".utf8), Data("second clip".utf8), Data("first clip".utf8)]
            let names = try clips.map { data in
                let file = AIAssistantRecord.IncomingFile(name: "reply.ogg", mimeType: "audio/ogg", data: data, voiceDuration: duration)
                let record = try XCTUnwrap(history.appendIncoming(file: file, caption: ""))
                return try XCTUnwrap(record.voice?.fileName ?? record.attachment?.fileName)
            }
            XCTAssertEqual(Set(names).count, clips.count)
            XCTAssertEqual(names.compactMap(history.storedMediaData), clips)
        }
    }

    func testAgentFilesBecomeAttachments() throws {
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAADCAYAAAC56t6BAAAAEklEQVR4nGP4z8DAwMDAAAQYAAkAAf8BBQ0DAAAAAElFTkSuQmCC")!
        XCTAssertNil(AIAssistantRecord.IncomingFile(["name": "x.png", "data": ""]), "empty files are dropped")
        let incoming = try XCTUnwrap(AIAssistantRecord.IncomingFile(["name": "/home/hermes/mac-files/dog.png", "mime": "image/png", "data": png.base64EncodedString()]))
        XCTAssertTrue(incoming.needsImageMetadata)
        let image = try prepareImage(incoming)
        XCTAssertFalse(image.needsImageMetadata)
        XCTAssertEqual(image.name, "dog.png")
        let history = AIAssistantHistory(directory: directory)
        let photo = try XCTUnwrap(history.appendIncoming(file: image, caption: "Your dog"))
        XCTAssertFalse(photo.outgoing)
        XCTAssertEqual(photo.text, "Your dog")
        XCTAssertEqual(photo.attachment?.width, 2)
        XCTAssertEqual(photo.attachment?.height, 3)
        XCTAssertEqual(try Data(contentsOf: history.attachmentURL(try XCTUnwrap(photo.attachment))), png)
        let model = try XCTUnwrap(AIAssistantRecord.IncomingFile(["name": "dog.usdz", "mime": "model/vnd.usdz+zip", "data": Data("usdz".utf8).base64EncodedString()]))
        let document = try XCTUnwrap(history.appendIncoming(file: model, caption: ""))
        XCTAssertNil(document.attachment?.width, "only images become photos")
        XCTAssertTrue(document.attachment?.fileName.hasSuffix(".usdz") == true, "the extension stays so the 3D preview recognizes it")
        XCTAssertEqual(AIAssistantHistory(directory: directory).records.count, 2)
        let audio = Data("OggS".utf8)
        let waveform = Data([7, 7, 7])
        let speech = try XCTUnwrap(AIAssistantRecord.IncomingFile(["name": "hello.ogg", "mime": "audio/ogg", "data": audio.base64EncodedString(), "voice": ["duration": 4, "waveform": waveform.base64EncodedString()]]))
        let voice = try XCTUnwrap(history.appendIncoming(file: speech, caption: ""))
        XCTAssertNil(voice.attachment, "voice replies are voice messages, not documents")
        XCTAssertEqual(voice.voice?.duration, 4)
        XCTAssertEqual(voice.voice?.waveform, waveform)
        XCTAssertEqual(try Data(contentsOf: history.voiceURL(try XCTUnwrap(voice.voice))), audio)
        XCTAssertNil(AIAssistantRecord.IncomingFile(["name": "a.ogg", "data": audio.base64EncodedString()])?.voiceDuration)
    }

    func testInvalidImageMetadataLeavesAnAttachmentWithoutDimensions() throws {
        let data = Data("not an image".utf8)
        let incoming = AIAssistantRecord.IncomingFile(name: "broken.png", mimeType: "image/png", data: data)
        let prepared = try prepareImage(incoming)
        XCTAssertFalse(prepared.needsImageMetadata)
        XCTAssertNil(prepared.pixelSize)
        let history = AIAssistantHistory(directory: directory)
        let record = try XCTUnwrap(history.appendIncoming(file: prepared, caption: "broken"))
        let attachment = try XCTUnwrap(record.attachment)
        XCTAssertNil(attachment.width)
        XCTAssertNil(attachment.height)
        XCTAssertEqual(try Data(contentsOf: history.attachmentURL(attachment)), data)
    }

    func testUnavailableImageServiceDoesNotDecodeInTheCaller() throws {
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAADCAYAAAC56t6BAAAAEklEQVR4nGP4z8DAwMDAAAQYAAkAAf8BBQ0DAAAAAElFTkSuQmCC")!
        let incoming = AIAssistantRecord.IncomingFile(name: "dog.png", mimeType: "image/png", data: png)
        let prepared = try prepareImage(incoming, client: ImageDecodeClient { nil })
        XCTAssertFalse(prepared.needsImageMetadata)
        XCTAssertNil(prepared.pixelSize)
        let history = AIAssistantHistory(directory: directory)
        let record = try XCTUnwrap(history.appendIncoming(file: prepared, caption: "service unavailable"))
        XCTAssertNil(record.attachment?.width)
        XCTAssertNil(record.attachment?.height)
        XCTAssertEqual(try Data(contentsOf: history.attachmentURL(try XCTUnwrap(record.attachment))), png)
    }

    func testUnreadCountsPersistAndClear() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let legacy = #"{"conversations":[{"id":0,"title":"AI Assistant","pinned":false,"created":1,"updated":1},{"id":3,"title":"Weather","pinned":false,"created":1,"updated":1,"agent":7}],"current":0}"#
        try Data(legacy.utf8).write(to: directory.appendingPathComponent("conversations.json"))
        let store = AIAssistantConversations(directory: directory)
        XCTAssertEqual(store.totalUnread, 0, "files written before unread counts load with none")
        XCTAssertEqual(store.conversation(AIAssistantConversation.mainId)?.title, AIAssistantConversations.mainTitle, "the old main chat title becomes General")
        store.addUnread(3)
        store.addUnread(3)
        store.addUnread(AIAssistantConversation.mainId)
        XCTAssertEqual(store.totalUnread, 3)
        let reloaded = AIAssistantConversations(directory: directory)
        XCTAssertEqual(reloaded.conversation(3)?.unread, 2)
        XCTAssertTrue(reloaded.markRead(3))
        XCTAssertFalse(reloaded.markRead(3), "already read")
        XCTAssertEqual(AIAssistantConversations(directory: directory).totalUnread, 1)
        reloaded.addUnread(99)
        XCTAssertEqual(reloaded.totalUnread, 1, "unknown conversations are ignored")
    }

    func testMainConversationKeepsTheLegacyHistoryAndKey() {
        let store = AIAssistantConversations(directory: directory)
        XCTAssertEqual(store.conversations.map(\.id), [0])
        XCTAssertEqual(store.historyDirectory(0), directory)
        XCTAssertEqual(store.conversations[0].chatKey(account: 42), "42")
        XCTAssertFalse(store.delete(0))
    }

    func testCreateSelectPersistAndDelete() throws {
        let store = AIAssistantConversations(directory: directory)
        let chat = store.create(project: " Trip ")
        XCTAssertEqual(chat.id, 1)
        XCTAssertEqual(chat.project, "Trip")
        XCTAssertEqual(store.projects, ["Trip"])
        XCTAssertEqual(store.current, 1)
        XCTAssertEqual(chat.chatKey(account: 42), "42-1")
        XCTAssertEqual(store.historyDirectory(1), directory.appendingPathComponent("chat-1"))

        store.touch(1, firstMessage: "Plan a three day trip to Lisbon in May with a small budget please")
        XCTAssertEqual(store.conversation(1)?.title, "Plan a three day trip to Lisbon in May…")
        store.touch(1, firstMessage: "ignored once titled")
        XCTAssertEqual(store.conversation(1)?.title, "Plan a three day trip to Lisbon in May…")
        store.update(1) { $0.pinned = true }

        let reloaded = AIAssistantConversations(directory: directory)
        XCTAssertEqual(reloaded.current, 1)
        XCTAssertEqual(reloaded.pinned.map(\.id), [1])
        XCTAssertTrue(reloaded.inProject("Trip").isEmpty)
        XCTAssertEqual(reloaded.search("lisbon").map(\.id), [1])
        XCTAssertEqual(reloaded.search("trip").map(\.id), [1])

        try FileManager.default.createDirectory(at: reloaded.historyDirectory(1), withIntermediateDirectories: true)
        XCTAssertTrue(reloaded.delete(1))
        XCTAssertFalse(FileManager.default.fileExists(atPath: reloaded.historyDirectory(1).path))
        XCTAssertEqual(reloaded.current, 0)
    }

    func testAgentChatsStayOutOfRecentsAndPersist() {
        let store = AIAssistantConversations(directory: directory)
        let plain = store.create()
        let translator = store.create(title: "Translator", agent: 7)
        XCTAssertEqual(store.conversation(agent: 7)?.id, translator.id)
        XCTAssertNil(store.conversation(agent: 8))
        XCTAssertEqual(Set(store.recents.map(\.id)), [plain.id, 0])
        XCTAssertFalse(store.recents.contains { $0.id == translator.id })
        XCTAssertTrue(store.search("transl").contains { $0.id == translator.id })
        let reloaded = AIAssistantConversations(directory: directory)
        XCTAssertEqual(reloaded.conversation(agent: 7)?.title, "Translator")
        XCTAssertNil(reloaded.conversation(plain.id)?.agent)
    }

    func testEachTelegramChatGetsItsOwnConversation() {
        let store = AIAssistantConversations(directory: directory)
        let plain = store.create()
        let alice = store.chatConversation(peer: 777, title: "Alice")
        XCTAssertEqual(store.current, plain.id, "opening a chat's conversation keeps the selected one")
        XCTAssertEqual(alice.peer, 777)
        XCTAssertEqual(store.chatConversation(peer: 777, title: "Alice").id, alice.id, "the same chat reuses its conversation")
        XCTAssertEqual(store.chatConversation(peer: 777, title: "Alice Smith").title, "Alice Smith", "a renamed chat updates the title")
        XCTAssertNotEqual(store.chatConversation(peer: 888, title: "Bob").id, alice.id)
        let reloaded = AIAssistantConversations(directory: directory)
        XCTAssertEqual(reloaded.conversation(peer: 777)?.id, alice.id)
        XCTAssertEqual(reloaded.conversation(peer: 777)?.title, "Alice Smith")
    }

    func testProjectsGroupAndRemove() {
        let store = AIAssistantConversations(directory: directory)
        XCTAssertNil(store.addProject("  "))
        XCTAssertEqual(store.addProject("Work"), "Work")
        let a = store.create(project: "Work")
        let b = store.create()
        XCTAssertEqual(store.inProject("Work").map(\.id), [a.id])
        XCTAssertEqual(Set(store.recents.map(\.id)), [0, b.id])
        store.removeProject("Work")
        XCTAssertNil(store.conversation(a.id)?.project)
        XCTAssertTrue(store.projects.isEmpty)
    }

    private func seed(_ ids: [Int32]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let conversations = ids.map { ["id": $0, "title": $0 == 0 ? "General" : "Chat \($0)", "pinned": false, "created": 1, "updated": 1] as [String: Any] }
        try JSONSerialization.data(withJSONObject: ["conversations": conversations, "current": 0]).writeAssistantFixture(to: directory.appendingPathComponent("conversations.json"))
    }

    func testFilesWithoutGroupFieldsStillLoad() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let legacy = #"{"conversations":[{"id":0,"title":"General","pinned":false,"created":1,"updated":1},{"id":4,"title":"Trip","project":"Travel","pinned":true,"created":2,"updated":3,"agent":7,"unread":2,"peer":99}],"projects":["Travel"],"current":4}"#
        try Data(legacy.utf8).write(to: directory.appendingPathComponent("conversations.json"))
        let store = AIAssistantConversations(directory: directory)
        let trip = try XCTUnwrap(store.conversation(4))
        XCTAssertEqual(trip, AIAssistantConversation(id: 4, title: "Trip", project: "Travel", pinned: true, created: 2, updated: 3, agent: 7, unread: 2, peer: 99))
        XCTAssertNil(trip.group)
        XCTAssertNil(trip.chatList)
        XCTAssertNil(trip.preview)
        XCTAssertNil(trip.groupCreated)
        XCTAssertNil(trip.chatListPinned)
        XCTAssertEqual(store.current, 4)
    }

    func testChatListPinSurvivesReload() throws {
        let store = AIAssistantConversations(directory: directory)
        let agent = store.create(title: "mail-watch", agent: 7)
        store.update(agent.id) {
            $0.chatList = true
            $0.chatListPinned = 1_780_000_000
        }
        let reloaded = AIAssistantConversations(directory: directory)
        XCTAssertEqual(reloaded.conversation(agent.id)?.chatListPinned, 1_780_000_000)
        XCTAssertEqual(reloaded.conversation(agent.id)?.chatList, true)
    }

    func testNextChatListPinOrdersPinsByTime() {
        XCTAssertEqual(AIAssistantConversation.nextChatListPin(after: [], now: 1_780_000_000), 1_780_000_000)
        XCTAssertEqual(AIAssistantConversation.nextChatListPin(after: [1_700_000_000], now: 1_780_000_000), 1_780_000_000)
        XCTAssertEqual(AIAssistantConversation.nextChatListPin(after: [1_780_000_000], now: 1_780_000_000), 1_780_000_001, "two pins in one second still order newest first")
        XCTAssertEqual(AIAssistantConversation.nextChatListPin(after: [1_790_000_000], now: 1_780_000_000), 1_790_000_001, "a clock set back never puts a new pin under older ones")
    }

    func testGroupConversationFieldsRoundTrip() throws {
        let store = AIAssistantConversations(directory: directory)
        let plain = store.create()
        let born = Date(timeIntervalSince1970: 1_730_000_000)
        let group = try XCTUnwrap(store.groupConversation(group: 3, created: born, title: "Lisbon crew"))
        XCTAssertEqual(store.current, plain.id, "creating a group's conversation keeps the selected one")
        XCTAssertEqual(group.group, 3)
        XCTAssertEqual(group.groupCreated, 1_730_000_000)
        XCTAssertEqual(store.groupConversation(group: 3, created: born, title: "Lisbon crew")?.id, group.id, "the same group reuses its conversation")
        XCTAssertEqual(store.groupConversation(group: 3, created: born, title: "Porto crew")?.title, "Porto crew", "a renamed group updates the title")
        XCTAssertNil(store.conversation(group: 4))
        store.update(group.id) {
            $0.chatList = true
            $0.preview = String(repeating: "a", count: 200)
        }
        XCTAssertEqual(store.conversation(group.id)?.preview?.count, AIAssistantConversation.previewLimit)
        let stored = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(assistantContentsOf: directory.appendingPathComponent("conversations.json"))) as? [String: Any])
        let saved = try XCTUnwrap((stored["conversations"] as? [[String: Any]])?.first { ($0["id"] as? NSNumber)?.int32Value == group.id })
        XCTAssertEqual(saved["group"] as? Int, 3)
        XCTAssertEqual(saved["chatList"] as? Bool, true)
        XCTAssertEqual(saved["groupCreated"] as? Int, 1_730_000_000)
        XCTAssertNil((stored["conversations"] as? [[String: Any]])?.first { ($0["id"] as? NSNumber)?.int32Value == plain.id }?["group"], "plain chats write no group key")
        let reloaded = AIAssistantConversations(directory: directory)
        XCTAssertEqual(reloaded.conversation(group: 3), store.conversation(group.id))
        XCTAssertEqual(reloaded.conversation(group.id)?.chatList, true)
        XCTAssertEqual(reloaded.conversation(group.id)?.groupCreated, 1_730_000_000)
        XCTAssertEqual(reloaded.conversation(group.id)?.preview, String(repeating: "a", count: AIAssistantConversation.previewLimit))
    }

    func testGroupsStayOutOfRecentsAndProjects() throws {
        let store = AIAssistantConversations(directory: directory)
        let plain = store.create(project: "Work")
        let group = try XCTUnwrap(store.groupConversation(group: 1, created: nil, title: "Team"))
        store.update(group.id) { $0.project = "Work" }
        let listed = store.create()
        store.update(listed.id) { $0.chatList = true }
        XCTAssertEqual(Set(store.recents.map(\.id)), [0, listed.id], "chats shown in the chat list stay in Recents, groups don't")
        XCTAssertEqual(store.inProject("Work").map(\.id), [plain.id])
        XCTAssertTrue(store.search("team").contains { $0.id == group.id })
    }

    func testIdsReuseTheLowestFreeOnePastTheCeiling() throws {
        try seed([0, 5, AIAssistantConversation.maximumId])
        let store = AIAssistantConversations(directory: directory)
        XCTAssertEqual(store.nextFreeId, 1)
        XCTAssertEqual(store.create().id, 1)
        XCTAssertEqual(store.create(title: "Agent", agent: 3).id, 2)
        XCTAssertEqual(store.chatConversation(peer: 77, title: "Alice").id, 3)
        XCTAssertEqual(store.groupConversation(group: 1, created: nil, title: "Team")?.id, 4)
        XCTAssertEqual(store.create().id, 6)
        XCTAssertTrue(store.conversations.allSatisfy { $0.id <= AIAssistantConversation.maximumId })

        try seed([0, 9])
        XCTAssertEqual(AIAssistantConversations(directory: directory).create().id, 10, "below the ceiling ids keep growing")
    }

    func testCreateRefusesWhenEveryIdIsUsed() throws {
        try seed(Array(0 ... AIAssistantConversation.maximumId))
        let file = directory.appendingPathComponent("conversations.json")
        let store = AIAssistantConversations(directory: directory)
        store.select(9)
        let before = try Data(contentsOf: file)
        XCTAssertNil(store.nextFreeId)
        XCTAssertTrue(store.create(title: "One more").isMain, "a full store hands back General instead of an id past the ceiling")
        XCTAssertNil(store.groupConversation(group: 2, created: nil, title: "Team"))
        let chat = store.chatConversation(peer: 55, title: "Bob")
        XCTAssertTrue(chat.isMain)
        XCTAssertNil(store.conversation(AIAssistantConversation.mainId)?.peer, "General never takes a Telegram chat")
        XCTAssertNil(store.conversation(peer: 55))
        XCTAssertEqual(store.conversations.count, Int(AIAssistantConversation.maximumId) + 1)
        XCTAssertEqual(store.current, 9)
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertTrue(store.delete(700))
        XCTAssertEqual(store.create().id, 700)
    }

    func testAGroupIdTheHarnessReusesGetsAFreshConversation() throws {
        let store = AIAssistantConversations(directory: directory)
        let first = Date(timeIntervalSince1970: 1_730_000_000)
        let old = try XCTUnwrap(store.groupConversation(group: 2, created: first, title: "Lisbon crew"))
        let history = AIAssistantHistory(directory: store.historyDirectory(old.id))
        history.append(outgoing: true, text: "plan Lisbon")
        let fresh = try XCTUnwrap(store.groupConversation(group: 2, created: first.addingTimeInterval(600), title: "Design team"))
        XCTAssertNotEqual(fresh.id, old.id, "a new group with a reused id never takes the old group's chat")
        XCTAssertEqual(store.conversation(group: 2)?.id, fresh.id)
        XCTAssertNil(store.conversation(old.id)?.group, "the old chat is no longer bound to the group")
        XCTAssertNil(store.conversation(old.id)?.groupCreated)
        XCTAssertEqual(AIAssistantHistory(directory: store.historyDirectory(old.id)).records.count, 1, "the old chat keeps its history")
        XCTAssertTrue(AIAssistantHistory(directory: store.historyDirectory(fresh.id)).records.isEmpty)
        XCTAssertEqual(store.groupConversation(group: 2, created: first.addingTimeInterval(600), title: "Design team")?.id, fresh.id)
        XCTAssertNotEqual(store.groupConversation(group: 2, created: nil, title: "Design team")?.id, fresh.id, "a group without a created date doesn't take a dated binding")
    }

    func testOnlyPlainChatsAreDisposable() throws {
        let store = AIAssistantConversations(directory: directory)
        XCTAssertFalse(try XCTUnwrap(store.conversation(AIAssistantConversation.mainId)).isDisposable)
        XCTAssertTrue(store.create().isDisposable)
        XCTAssertTrue(store.create(project: "Work").isDisposable)
        XCTAssertFalse(store.create(title: "Agent", agent: 3).isDisposable)
        XCTAssertFalse(store.chatConversation(peer: 7, title: "Alice").isDisposable)
        XCTAssertFalse(try XCTUnwrap(store.groupConversation(group: 1, created: nil, title: "Team")).isDisposable)
        let listed = store.create()
        store.update(listed.id) { $0.chatList = true }
        XCTAssertFalse(try XCTUnwrap(store.conversation(listed.id)).isDisposable)
        store.update(listed.id) { $0.chatList = false }
        XCTAssertTrue(try XCTUnwrap(store.conversation(listed.id)).isDisposable)
    }

    func testAReusedIdStartsWithoutTheOldHistory() throws {
        try seed([0, AIAssistantConversation.maximumId])
        let store = AIAssistantConversations(directory: directory)
        let stale = AIAssistantHistory(directory: store.historyDirectory(1))
        stale.append(outgoing: true, text: "a deleted chat's message")
        try Data("x".utf8).write(to: store.historyDirectory(1).appendingPathComponent("file-old.png"))
        let chat = store.create()
        XCTAssertEqual(chat.id, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.historyDirectory(1).appendingPathComponent("file-old.png").path))
        XCTAssertTrue(AIAssistantHistory(directory: store.historyDirectory(1)).records.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("conversations.json").path), "General's history folder is never removed")

        let next = AIAssistantHistory(directory: store.historyDirectory(2))
        next.append(outgoing: true, text: "left behind")
        XCTAssertEqual(store.groupConversation(group: 5, created: nil, title: "Team")?.id, 2)
        XCTAssertTrue(AIAssistantHistory(directory: store.historyDirectory(2)).records.isEmpty)
    }

    func testEveryGroupChatIsPublishedWithItsKnownMembers() throws {
        let store = AIAssistantConversations(directory: directory)
        let born = Date(timeIntervalSince1970: 1_730_000_000)
        let crew = try XCTUnwrap(store.groupConversation(group: 2, created: born, title: "Crew"))
        let stale = try XCTUnwrap(store.groupConversation(group: 3, created: born, title: "Old"))
        let unknown = try XCTUnwrap(store.groupConversation(group: 4, created: nil, title: "Unknown"))
        store.create(title: "Agent", agent: 7)
        store.create()
        XCTAssertEqual(store.conversationGroups(account: 42, groups: nil), [crew.chatKey(account: 42): [], stale.chatKey(account: 42): [], unknown.chatKey(account: 42): []], "before the groups are fetched every group chat is published with no members")
        let groups = [LocalAgentGroup(id: 2, name: "Crew", members: [3, 5], created: born), LocalAgentGroup(id: 3, name: "New", members: [9], created: born.addingTimeInterval(60))]
        XCTAssertEqual(store.conversationGroups(account: 42, groups: groups), [crew.chatKey(account: 42): [3, 5], stale.chatKey(account: 42): [], unknown.chatKey(account: 42): []], "a group whose id now names a different group gets no members")
    }

    func testChatKeysParse() {
        XCTAssertEqual(AIAssistantConversation.parse(chatKey: "42")?.conversation, 0)
        XCTAssertEqual(AIAssistantConversation.parse(chatKey: "42-7")?.account, 42)
        XCTAssertEqual(AIAssistantConversation.parse(chatKey: "42-7")?.conversation, 7)
        XCTAssertNil(AIAssistantConversation.parse(chatKey: "-42"))
        XCTAssertNil(AIAssistantConversation.parse(chatKey: "42-0"))
        XCTAssertEqual(AIAssistantConversation.parse(chatKey: "42-1-2")?.conversation, 1, "a temporary chat's key")
        XCTAssertNil(AIAssistantConversation.parse(chatKey: "42-1-0"))
        XCTAssertNil(AIAssistantConversation.parse(chatKey: "42-1-2-3"))
        XCTAssertNil(AIAssistantConversation.parse(chatKey: "abc"))
    }
}

final class AIAssistantHistoryTurnsTests: LocalAgentTestCase {
    func testTurnsDescribeWhatTheUserSees() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("turns-\(UUID().uuidString)")
        AIAssistantTestStorage.configure(directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = AIAssistantHistory(directory: directory)
        history.append(outgoing: true, text: "weather in London")
        history.append(outgoing: false, text: "", widget: AIAssistantRecord.Widget(html: "progress", width: 0, height: 0, data: nil))
        history.append(outgoing: false, text: "", widget: AIAssistantRecord.Widget(html: "<b>10°</b>", width: 0, height: 0, name: "weather", data: nil))
        history.append(outgoing: false, text: "oops", kind: .error)
        let current = history.append(outgoing: true, text: "and Moscow?")
        let turns = history.turns(before: current.id, skip: { $0.widget?.html == "progress" })
        XCTAssertEqual(turns.map(\.role), ["user", "assistant"])
        XCTAssertEqual(turns.map(\.text), ["weather in London", "[widget: weather]"])
        XCTAssertEqual(history.turns().last?.text, "and Moscow?")
    }

    func testRecordsWrittenBeforeGroupsStillLoad() throws {
        let legacy = #"{"id":4,"outgoing":false,"text":"Hello from the call","date":10,"kind":"text","speaker":"Bob","replyTo":2}"#
        let record = try JSONDecoder().decode(AIAssistantRecord.self, from: Data(legacy.utf8))
        XCTAssertEqual(record, AIAssistantRecord(id: 4, outgoing: false, text: "Hello from the call", date: 10, replyTo: 2, speaker: "Bob"))
        XCTAssertNil(record.agent)
        XCTAssertNil(record.agentName)
        XCTAssertNil(record.round)
        XCTAssertNil(record.summary)
        let plain = try XCTUnwrap(try JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any])
        XCTAssertTrue(Set(plain.keys).isDisjoint(with: ["agent", "agentName", "round", "summary"]), "records without agents write no new keys")
        let reply = AIAssistantRecord(id: 5, outgoing: false, text: "Day one: Alfama", date: 11, agent: 3, agentName: "Kai", round: 2, summary: true)
        XCTAssertEqual(try JSONDecoder().decode(AIAssistantRecord.self, from: JSONEncoder().encode(reply)), reply)
    }

    func testAgentRepliesStayInTheHistoryAndTheGroupExportNamesThem() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("turns-\(UUID().uuidString)")
        AIAssistantTestStorage.configure(directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = AIAssistantHistory(directory: directory)
        history.append(outgoing: false, text: "", kind: .summary)
        history.append(outgoing: false, text: "Earlier: the user asked about Porto.", kind: .summary)
        history.append(outgoing: true, text: "plan a weekend in Lisbon")
        history.append(outgoing: false, text: "Book the tram tour", agent: 3, agentName: "Kai", round: 1)
        history.append(outgoing: false, text: "Mention from the call", speaker: "Bob")
        history.append(outgoing: false, text: "Pack light", agent: 5, agentName: "Mia", round: 2)
        history.append(outgoing: false, text: "Tram tour, pack light", agent: 3, agentName: "Kai", summary: true)
        history.append(outgoing: false, text: "Couldn't reach Hermes", kind: .error)
        history.append(outgoing: false, text: "A note from the app")
        let turns = history.groupTurns()
        XCTAssertEqual(turns, [
            AIAssistantGroupTurn(role: "summary", text: "Earlier: the user asked about Porto."),
            AIAssistantGroupTurn(role: "user", text: "plan a weekend in Lisbon"),
            AIAssistantGroupTurn(role: "assistant", text: "Book the tram tour", agent: 3, name: "Kai"),
            AIAssistantGroupTurn(role: "assistant", text: "Pack light", agent: 5, name: "Mia"),
            AIAssistantGroupTurn(role: "assistant", text: "Tram tour, pack light", agent: 3, name: "Kai"),
            AIAssistantGroupTurn(role: "assistant", text: "A note from the app")
        ])
        XCTAssertEqual(history.turns().map(\.role), turns.map(\.role), "agent replies reach the plain history too, unlike call speakers")
        XCTAssertEqual(history.turns().map(\.text), turns.map(\.text))
        XCTAssertEqual(turns[2].json["agent"] as? Int, 3)
        XCTAssertEqual(turns[2].json["name"] as? String, "Kai")
        XCTAssertEqual(Set(turns[1].json.keys), ["role", "text"], "turns without an agent carry only role and text")
        XCTAssertEqual(history.groupTurns(limit: 2).map(\.text), ["Earlier: the user asked about Porto.", "Tram tour, pack light", "A note from the app"])

        XCTAssertFalse(history.needsCompaction())
        for index in 0 ..< AIAssistantHistory.compactAfterMessages - 5 {
            history.append(outgoing: false, text: "m\(index)", agent: 3, agentName: "Kai")
        }
        XCTAssertTrue(history.needsCompaction(), "agent replies count toward compaction")
        XCTAssertEqual(AIAssistantHistory(directory: directory).records.first { $0.text == "Pack light" }?.round, 2)
    }

    func testSummaryReplacesEverythingBeforeIt() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("turns-\(UUID().uuidString)")
        AIAssistantTestStorage.configure(directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = AIAssistantHistory(directory: directory)
        history.append(outgoing: true, text: "old question")
        history.append(outgoing: false, text: "old answer")
        XCTAssertNil(history.summary)
        let running = history.append(outgoing: false, text: "", widget: AIAssistantRecord.Widget(html: "compact", width: 0, height: 0, data: nil))
        XCTAssertEqual(history.turns(skip: { $0.widget?.html == "compact" }).map(\.text), ["old question", "old answer"], "a running compaction keeps the history")
        history.update(id: running.id) { $0.kind = .summary; $0.text = "User asked an old question." }
        history.append(outgoing: true, text: "new question")
        let turns = history.turns()
        XCTAssertEqual(turns.map(\.role), ["summary", "user"])
        XCTAssertEqual(turns.first?.text, "User asked an old question.")
        XCTAssertEqual(history.turns(before: running.id).map(\.text), ["old question", "old answer"])
        XCTAssertEqual(history.sinceSummary.map(\.text), ["new question"])
        XCTAssertFalse(history.needsCompaction())
        for index in 0 ..< AIAssistantHistory.compactAfterMessages {
            history.append(outgoing: index % 2 == 0, text: "m\(index)")
        }
        XCTAssertTrue(history.needsCompaction())
        XCTAssertEqual(AIAssistantHistory(directory: directory).summary?.text, "User asked an old question.")
    }
}
