import XCTest
@testable import LocalAgent

final class AIAssistantAgentMessageTests: LocalAgentTestCase {
    private var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("ai-agent-message-\(UUID().uuidString)")
        AIAssistantTestStorage.configure(directory)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    func testThePollSaysWhatThisTelegramUnderstands() {
        XCTAssertEqual(LocalAgentClient.nextActionPath(wait: 20), "/v1/actions/next?wait=20&features=agent_messages,chat_links,file_transfer2")
    }

    func testAQuestionFromAnotherAgentCarriesItsSender() throws {
        let message = try XCTUnwrap(AIAssistantAgentMessage(["chat": "42-3", "text": "  What does it cost?  ", "agent": 5, "agent_name": "Researcher", "from": ["agent": 2, "name": "Kai", "emoji": "🦊"]]))
        XCTAssertEqual(message.text, "What does it cost?")
        XCTAssertEqual(message.chat, "42-3")
        XCTAssertEqual(message.agent, 5)
        XCTAssertEqual(message.agentName, "Researcher")
        XCTAssertEqual(message.sender, AIAssistantRecord.Sender(agent: 2, name: "Kai", emoji: "🦊"))
        XCTAssertEqual(message.sender?.caption, "Message from 🦊 Kai")

        let answer = try XCTUnwrap(AIAssistantAgentMessage(["chat": "42", "text": "120 EUR", "agent": 5]))
        XCTAssertNil(answer.sender)
        XCTAssertNil(answer.agentName)
    }

    func testAMessageWithoutAnAgentOrTextIsNotAnAgentMessage() {
        XCTAssertNil(AIAssistantAgentMessage(["chat": "42", "text": "hello"]))
        XCTAssertNil(AIAssistantAgentMessage(["chat": "42", "text": "   ", "agent": 5]))
        XCTAssertNil(AIAssistantAgentMessage(["chat": "42", "text": "hello", "agent": true]))
        XCTAssertNil(AIAssistantAgentMessage(["chat": "42", "text": "hello", "agent": 0]))
        XCTAssertNil(AIAssistantAgentMessage(["chat": "42", "text": "hello", "agent": -3]))
        XCTAssertNil(AIAssistantAgentMessage(["chat": "42", "text": "hello", "agent": 2.5]))
        XCTAssertNil(AIAssistantAgentMessage(["chat": "42", "text": "hello", "agent": "5"]))
    }

    func testAnAgentNumberNoAgentCanHaveIsRefused() throws {
        let limit = AIAssistantRecord.Sender.maximumAgentId
        XCTAssertEqual(AIAssistantAgentMessage(["text": "hello", "agent": limit])?.agent, limit)
        for number in [NSNumber(value: limit + 1), NSNumber(value: Int64.max), NSNumber(value: UInt64.max), NSNumber(value: 1e300), NSNumber(value: Double.infinity), NSNumber(value: Double.nan), NSNumber(value: Int64.min)] {
            XCTAssertNil(AIAssistantAgentMessage(["text": "hello", "agent": number]), "\(number)")
            XCTAssertNil(AIAssistantRecord.Sender.agentId(number), "\(number)")
            let sender = try XCTUnwrap(AIAssistantRecord.Sender(["name": "Kai", "agent": number]))
            XCTAssertNil(sender.agent, "a sender with a number no agent has is shown by its name only")
        }
        XCTAssertEqual(AIAssistantRecord.Sender.agentId(NSNumber(value: 7.0)), 7)
        XCTAssertNil(AIAssistantRecord.Sender.agentId(nil))
    }

    func testAQuestionWhoseSenderCantBeReadIsNotStoredAsTheAgentsOwnAnswer() throws {
        XCTAssertNil(AIAssistantAgentMessage(["text": "What does it cost?", "agent": 5, "from": ["name": " \n "]]))
        XCTAssertNil(AIAssistantAgentMessage(["text": "What does it cost?", "agent": 5, "from": "Kai"]))
        XCTAssertNil(AIAssistantAgentMessage(["text": "What does it cost?", "agent": 5, "from": ["agent": 2]]))
        XCTAssertNil(AIAssistantAgentMessage(["text": "What does it cost?", "agent": 5, "from": [1, 2]]))
        let answer = try XCTUnwrap(AIAssistantAgentMessage(["text": "120 EUR", "agent": 5, "from": NSNull()]))
        XCTAssertNil(answer.sender, "no sender at all is how an answer arrives")
        XCTAssertNotNil(AIAssistantAgentMessage(["text": "What does it cost?", "agent": 5, "from": ["name": "Kai", "agent": 1e300]])?.sender)
    }

    func testANameMadeOfStackedMarksIsCutByWhatItIsMadeOf() throws {
        let stacked = String(repeating: "a" + String(repeating: "\u{301}", count: 400), count: 20)
        XCTAssertEqual(stacked.count, 20)
        let sender = try XCTUnwrap(AIAssistantRecord.Sender(["name": stacked]))
        XCTAssertLessThanOrEqual(sender.name.unicodeScalars.count, AIAssistantRecord.Sender.nameLimit * 8)
        XCTAssertFalse(sender.name.isEmpty)
        let message = try XCTUnwrap(AIAssistantAgentMessage(["text": "hello", "agent": 5, "agent_name": stacked]))
        XCTAssertLessThanOrEqual(message.agentName?.unicodeScalars.count ?? 0, AIAssistantRecord.Sender.nameLimit * 8)
        XCTAssertEqual(AIAssistantRecord.Sender.clipped("Kai the fox"), "Kai the fox")
        let family = "👨\u{1F3FD}\u{200D}👩\u{1F3FD}\u{200D}👧\u{1F3FD}\u{200D}👦\u{1F3FD}"
        XCTAssertEqual(family.count, 1)
        XCTAssertEqual(family.unicodeScalars.count, 11)
        let families = AIAssistantRecord.Sender.clipped(String(repeating: family, count: 64))
        XCTAssertEqual(families.count, 46, "the cut falls between two emoji, not inside one")
        XCTAssertEqual(families.unicodeScalars.count, 46 * 11)
        XCTAssertTrue(families.allSatisfy { String($0) == family })
        let tower = AIAssistantRecord.Sender.clipped("a" + String(repeating: "\u{301}", count: 600) + "b")
        XCTAssertEqual(tower.unicodeScalars.count, AIAssistantRecord.Sender.nameLimit * 8, "one character taller than the limit is still cut, not dropped")
        XCTAssertEqual(tower.unicodeScalars.first, "a")
        XCTAssertNil(AIAssistantRecord.Sender(["name": "Kai", "emoji": "🦊" + String(repeating: "\u{FE0F}", count: 40)])?.emoji)
        XCTAssertEqual(AIAssistantRecord.Sender(["name": "Kai", "emoji": "👨‍👩‍👧‍👦"])?.emoji, "👨‍👩‍👧‍👦")
    }

    func testASendersNameIsOneShortLineAndItsEmojiIsOne() throws {
        let sender = try XCTUnwrap(AIAssistantRecord.Sender(["name": "  Kai\nthe\tfox  ", "emoji": " 🦊 ", "agent": 2]))
        XCTAssertEqual(sender.name, "Kai the fox")
        XCTAssertEqual(sender.emoji, "🦊")
        XCTAssertEqual(sender.agent, 2)
        XCTAssertEqual(AIAssistantRecord.Sender(["name": String(repeating: "n", count: 500)])?.name.count, AIAssistantRecord.Sender.nameLimit)
        XCTAssertNil(AIAssistantRecord.Sender(["name": "Kai", "emoji": "not an emoji"])?.emoji)
        XCTAssertNil(AIAssistantRecord.Sender(["name": "Kai", "agent": true])?.agent)
        XCTAssertNil(AIAssistantRecord.Sender(["name": "Kai", "agent": 1.5])?.agent)
        XCTAssertNil(AIAssistantRecord.Sender(["name": " \n "]))
        XCTAssertNil(AIAssistantRecord.Sender(["agent": 2]))
        XCTAssertNil(AIAssistantRecord.Sender("Kai"))
        let assistant = try XCTUnwrap(AIAssistantRecord.Sender(["name": "Assistant"]))
        XCTAssertNil(assistant.agent)
        XCTAssertEqual(assistant.caption, "Message from Assistant")
    }

    func testTheQuestionIsStoredUnderACaptionAndTheAnswerAsAPlainReply() throws {
        let history = AIAssistantHistory(directory: directory)
        let kai = AIAssistantRecord.Sender(agent: 2, name: "Kai", emoji: "🦊")
        let asked = AIAssistantAgentMessage(text: "What does it cost?", chat: "42-3", agent: 5, agentName: "Researcher", sender: kai).append(to: history)
        XCTAssertEqual(asked.map(\.text), ["Message from 🦊 Kai", "What does it cost?"])
        XCTAssertEqual(asked.map { $0.service == true }, [true, false])
        XCTAssertEqual(asked.map(\.sender), [nil, kai])
        XCTAssertTrue(asked.allSatisfy { !$0.outgoing })
        let answered = AIAssistantAgentMessage(text: "120 EUR", chat: "42-3", agent: 5).append(to: history)
        XCTAssertEqual(answered.count, 1)
        XCTAssertNil(answered[0].sender)
        XCTAssertNotEqual(answered[0].service, true)

        AIAssistantHistory.flushAll()
        let reopened = AIAssistantHistory(directory: directory)
        XCTAssertEqual(reopened.records.map(\.sender), [nil, kai, nil])
        XCTAssertEqual(reopened.records.map(\.text), ["Message from 🦊 Kai", "What does it cost?", "120 EUR"])
    }

    func testTheAgentLaterReadsTheQuestionAsAskedByThatAgentNotByTheUser() {
        let history = AIAssistantHistory(directory: directory)
        history.append(outgoing: true, text: "hi")
        history.append(outgoing: false, text: "hello")
        AIAssistantAgentMessage(text: "What does it cost?", chat: nil, agent: 5, sender: AIAssistantRecord.Sender(agent: 2, name: "Kai")).append(to: history)
        AIAssistantAgentMessage(text: "120 EUR", chat: nil, agent: 5).append(to: history)
        AIAssistantAgentMessage(text: "And breakfast?", chat: nil, agent: 5, sender: AIAssistantRecord.Sender(agent: nil, name: "Assistant")).append(to: history)
        let turns = history.groupTurns(skip: { $0.service == true })
        XCTAssertEqual(turns.map(\.role), ["user", "assistant", "user", "assistant", "user"])
        XCTAssertEqual(turns[2].text, "[Kai, another agent, asked you this]\nWhat does it cost?")
        XCTAssertEqual(turns[3].text, "120 EUR")
        XCTAssertEqual(turns[4].text, "[The user's main assistant asked you this]\nAnd breakfast?")
        XCTAssertEqual(AIAssistantPreview(records: history.records).text, "Assistant: And breakfast?")
    }

    func testAHistorySavedBeforeAgentsCouldWriteStillLoads() throws {
        let old = "[{\"id\":1,\"outgoing\":false,\"text\":\"hello\",\"date\":100,\"kind\":\"text\"}]"
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(old.utf8).write(to: directory.appendingPathComponent("history.json"))
        let history = AIAssistantHistory(directory: directory)
        XCTAssertEqual(history.records.count, 1)
        XCTAssertNil(history.records[0].sender)
    }

    func testAnAgentsChatIsCreatedWithoutLeavingTheOneOnScreen() throws {
        let store = AIAssistantConversations(directory: directory)
        let current = store.current
        let made = try XCTUnwrap(store.createUnselected(title: "Researcher", agent: 5))
        XCTAssertEqual(made.agent, 5)
        XCTAssertEqual(made.title, "Researcher")
        XCTAssertEqual(store.current, current)
        XCTAssertEqual(store.conversation(agent: 5)?.id, made.id)
        XCTAssertEqual(AIAssistantConversations(directory: directory).conversation(agent: 5)?.id, made.id)
    }
}
