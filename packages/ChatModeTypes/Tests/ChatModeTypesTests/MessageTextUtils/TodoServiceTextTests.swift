import Localization
import TelegramCore
import XCTest
@testable import ChatModeTypes

final class TodoServiceTextTests: XCTestCase {
    private func apply(_ strings: [String: String]) {
        MessageTextTestFixtures.applyStrings(strings.map { .string(key: $0.key, value: $0.value) })
    }

    override func tearDown() {
        apply([:])
        super.tearDown()
    }

    func testAddedTaskEntitiesStayOnTheirTaskInUTF16() {
        apply(["Chat.Service.Todo.Added.Multi": "{author} added new tasks {values} to {task}."])
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
        let peer = MessageTextTestFixtures.user(peerId: peerId, firstName: "Ada")
        func message(_ id: Int32, attributes: [EngineMessage.Attribute] = [], media: [EngineRawMedia] = [], associated: [EngineRawMessage] = []) -> EngineRawMessage {
            MessageTextTestFixtures.message(peerId: peerId, id: id, flags: [.Incoming], author: peer, attributes: attributes, media: media, associated: associated)
        }
        let todo = message(1, media: [TelegramMediaTodo(flags: [], text: "Shopping list", textEntities: [], items: [], completions: [])])
        let reply = ReplyMessageAttribute(messageId: todo.id, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)
        let action = TelegramMediaActionType.todoAppendTasks([
            .init(text: "\u{1F34E}", entities: [], id: 1),
            .init(text: "\u{1F3B2}", entities: [.init(range: 0..<2, type: .Bold)], id: 2)
        ])
        func preview(_ author: String) -> (String, [MessageTextEntity]) {
            let context = ServiceTextContext(message: message(2, attributes: [reply], associated: [todo]), peer: peer, accountPeerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), authorId: peerId, authorName: author, isReplied: false)
            return context.todoText(action)
        }

        let (text, entities) = preview("Ada")

        XCTAssertEqual(text, "Ada added new tasks '\u{1F34E}', '\u{1F3B2}' to 'Shopping list'.")
        XCTAssertEqual(entities.map { (text as NSString).substring(with: NSRange(location: $0.range.lowerBound, length: $0.range.count)) }, ["\u{1F3B2}"])

        apply(["Chat.Service.Todo.Added.Multi": "{author} updated {task}."])
        let omitted = preview("Ada")
        XCTAssertEqual(omitted.0, "Ada updated 'Shopping list'.")
        XCTAssertTrue(omitted.1.isEmpty)
        XCTAssertEqual(preview("Ada {values}").0, "Ada {values} updated 'Shopping list'.")
    }
}
