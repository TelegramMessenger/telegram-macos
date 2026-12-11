import AppKit
import ChatHistoryModel
import ChatModeTypes
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TGUIKit
import XCTest
@testable import AIAssistantUI
@testable import ChatUI
@testable import LocalAgent

private final class FocusedAssistantWindow: Window {
    override var isKeyWindow: Bool { isVisible }
}

extension ChatHistoryMediaModeTests {
    func testFloatingSendMessagePresentsTheDraftItAcknowledges() throws {
        applyMacEnglishStrings()
        ChatHistoryModelHooks.install(.placeholder)
        let shared = try sharedCardAccount()
        let context = MediaModeTestContext(account: shared.account, accountManager: shared.accountManager)
        let recipient = user(PeerId(134), name: "Recipient")
        let saved = expectation(description: "Stored recipient")
        _ = context.account.postbox.transaction { $0.updatePeersInternal([recipient], update: { _, peer in peer }) }.start(completed: { saved.fulfill() })
        wait(for: [saved], timeout: 5)

        let frame = NSRect(x: 0, y: 0, width: 420, height: 480)
        context.playbackWindow = Window(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        let overlay = FocusedAssistantWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        overlay._canBecomeKey = true
        overlay.makeKeyAndOrderFront(nil)
        defer { overlay.orderOut(nil) }
        let root = URL(fileURLWithPath: context.account.basePath)
        AIAssistantEncryptedStorage.configure(rootDirectory: root, key: Data(repeating: 7, count: 32), legacyPreferences: nil)
        let storageLocked = AIAssistantEncryptedStorage.isLocked
        AIAssistantEncryptedStorage.setLocked(false)
        defer { AIAssistantEncryptedStorage.setLocked(storageLocked) }
        let locked = LocalAgentPasscodeGate.shared.isLocked
        LocalAgentPasscodeGate.shared.setLocked(false)
        defer { LocalAgentPasscodeGate.shared.setLocked(locked) }
        let chats = AIAssistantChats.shared(context: context)
        let contents = chats.current
        contents.floatingWindow = overlay
        chats.floating = ({ $0 === contents }, { _ in }, {}, { [] }, { true })
        defer { chats.floating = nil }
        var messages: [Message] = []
        let view = contents.historyView.start(next: { history, _ in messages = history.entries.map(\.message) })
        defer { view.dispose() }
        AppActions.register(.localAgentConfirm) { _, input in
            if !chats.confirm(input.0, completion: input.1) {
                XCTFail("The visible assistant did not present the confirmation")
                input.1(.declined)
            }
        }
        defer { AppActions.unregister(.localAgentConfirm) }

        let dispatcher = LocalAgentActionDispatcher(environment: TelegramAgentEnvironment(context: context), permissions: { LocalAgentPermissions() }).authorizedDispatcher(chatKey: contents.chatKey)
        let handed = expectation(description: "Text handed to the assistant")
        DispatchQueue.global().async {
            let result = dispatcher.perform(action: "send_message", params: ["chat": "134", "text": "Meet at noon"])
            XCTAssertEqual((try? result.get() as? [String: Any])?["awaiting_user"] as? Bool, true, "\(result)")
            handed.fulfill()
        }
        wait(for: [handed], timeout: 10)
        let message = try XCTUnwrap(messages.last { $0.text == "Meet at noon" })
        let attribute = try XCTUnwrap(message.attributes.compactMap { $0 as? ChatAssistantWidgetAttribute }.first)
        guard case let .card(card)? = attribute.content else { return XCTFail("Missing confirmation card") }
        XCTAssertTrue(card.title.contains("Recipient"))
        XCTAssertEqual(card.buttons.map(\.title), ["Cancel", "Send", "Always allow sending to Recipient"])
        XCTAssertEqual(card.buttons.map(\.request), ["confirm:no", "confirm:yes", "confirm:always"])
        let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
        let interaction = ChatInteraction(chatLocation: .peer(message.id.peerId), context: context, mode: .customChatContents(contents: contents))
        let row = try XCTUnwrap(prepareRows([entry], interaction: interaction).first as? ChatCompactAssistantWidgetItem)
        XCTAssertEqual(row.caption?.attributedString.string, "Meet at noon")
        XCTAssertEqual(row.buttons.map { $0.title.attributedString.string }, ["Cancel", "Send", "Always allow sending to Recipient"])
        try XCTUnwrap(row.buttons.first).invoke()
        XCTAssertEqual(contents.historyRecords.last?.draft?.state, .declined)

        overlay.orderOut(nil)
        var hidden = LocalAgentConfirmation(title: "Send?", text: "Meet at noon", actionTitle: "Send")
        hidden.draft = .init(chat: "Recipient", text: "Meet at noon", peer: 134, tool: "send_message")
        hidden.chatKey = contents.chatKey
        hidden.handsOff = true
        let before = contents.historyRecords.count
        var outcome: LocalAgentPendingConfirmation.Outcome?
        XCTAssertTrue(chats.confirm(hidden, completion: { outcome = $0 }))
        XCTAssertEqual(outcome, .declined)
        XCTAssertEqual(contents.historyRecords.count, before)
        hidden.handsOff = false
        XCTAssertFalse(chats.confirm(hidden, completion: { _ in XCTFail("Expected modal fallback") }))
    }
}
