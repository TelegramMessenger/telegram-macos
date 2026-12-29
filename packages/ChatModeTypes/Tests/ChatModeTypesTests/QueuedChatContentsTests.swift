import SwiftSignalKit
import TelegramCore
import XCTest
@testable import ChatModeTypes

final class QueuedChatContentsTests: XCTestCase {
    func testOnlyConfirmedBotInstallsComplete() {
        for (request, success) in [(Signal<Bool, AddBotToAttachMenuError>.complete(), false), (.single(false), false), (.fail(.generic), false), (.single(true), true)] {
            var accepted: Bool?
            _ = confirmedBotInstall(request).start(error: { _ in accepted = false }, completed: { accepted = true })
            XCTAssertEqual(accepted, success)
        }
    }

    private final class Editor: QueuedChatEditor {
        let history = QueuedChatHistory()
        var deleted: [EngineMessage.Id] = []
        func enqueueMessages(_ messages: [EnqueueMessage]) -> Signal<[EngineMessage.Id?], NoError> { .single([nil]) |> then(.never()) }
        func deleteMessages(_ ids: [EngineMessage.Id]) { deleted += ids }
    }

    func testAReaderGetsTheCurrentHistoryFirstAndEveryCallReachesTheEditor() {
        let editor = Editor(), ready = expectation(description: "editor")
        var queue: Queue!
        let contents = QueuedChatContents(kind: .welcomeMessages, messageLimit: 5) {
            queue = $0
            ready.fulfill()
            return editor
        }
        wait(for: [ready], timeout: 5)
        var seen: [EngineViewUpdateType] = [], sent: [[EngineMessage.Id?]] = [], found: [Int] = [], completed = 0
        let id = EngineMessage.Id(peerId: EnginePeer.Id(1), namespace: 0, id: 7)
        func view() -> EngineRawMessageHistoryView { .init(tag: nil, namespaces: .all, entries: [], holeEarlier: false, holeLater: false, isLoading: false) }
        queue.sync { editor.history.publish(view(), .Generic) }
        let reader = contents.historyView.start(next: { seen.append($0.1) })
        _ = contents.enqueueMessages(messages: []).start(next: { sent.append($0) }, completed: { completed += 1 })
        _ = contents.messagesAtIds([id], album: true).start(next: { found.append($0.count) }, completed: { completed += 1 })
        contents.deleteMessages(ids: [id])
        queue.sync { editor.history.publish(view(), .FillHole) }
        reader.dispose()
        queue.sync { editor.history.publish(view(), .Generic) }
        XCTAssertEqual(seen, [.Initial, .FillHole])
        XCTAssertEqual(sent, [[nil]])
        XCTAssertEqual(found, [0])
        XCTAssertEqual(completed, 2)
        XCTAssertEqual(editor.deleted, [id])
    }
}
