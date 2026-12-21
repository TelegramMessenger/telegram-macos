import AppKit
import ChatHistoryModel
import ChatModeTypes
import ImageDecodeServer
import ImageDecodeXPC
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import LoomAppKit; import Colors
import XCTest
@testable import AIAssistantUI
@testable import ChatUI
@testable import LocalAgent

private final class FocusedAssistantWindow: Window { override var isKeyWindow: Bool { isVisible } }

extension XCTestCase {
    func installImageDecodeFixture() {
        let service = ImageDecodeService()
        service.requiresSandbox = false
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        let previous = ImageDecodeClient.shared
        let endpoint = listener.endpoint
        ImageDecodeClient.install(ImageDecodeClient { NSXPCConnection(listenerEndpoint: endpoint) })
        addTeardownBlock {
            ImageDecodeClient.install(previous)
            service.invalidateAll()
            listener.invalidate()
        }
    }
}

extension ChatHistoryMediaModeTests {
    func testFloatingSendMessageAndFilePresentConfirmedDrafts() throws {
        try assertFloatingDraft(tool: "send_message", params: ["chat": "134", "text": "Meet at noon"], caption: "Meet at noon")

        installImageDecodeFixture()
        try assertFloatingDraft(tool: "send_file", params: ["chat": "134", "name": "photo.png", "data": "iVBORw0KGgoAAAANSUhEUgAAAAIAAAADCAYAAAC56t6BAAAAEklEQVR4nGP4z8DAwMDAAAQYAAkAAf8BBQ0DAAAAAElFTkSuQmCC", "caption": "At the station", "_tainted": true, "_said": "Send the photo"], caption: "At the station")
    }

    private func assertFloatingDraft(tool: String, params: [String: Any], caption: String) throws {
        applyMacEnglishStrings(); ChatHistoryModelHooks.install(.placeholder)
        let shared = try sharedCardAccount()
        let context = MediaModeTestContext(account: shared.account, accountManager: shared.accountManager)
        let recipient = user(PeerId(134), name: "Recipient")
        let saved = expectation(description: "saved")
        _ = context.account.postbox.transaction { $0.updatePeersInternal([recipient], update: { _, p in p }) }.start(completed: { saved.fulfill() })
        wait(for: [saved], timeout: 5)

        let frame = NSRect(x: 0, y: 0, width: 420, height: 480)
        context.playbackWindow = Window(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        let overlay = FocusedAssistantWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        overlay._canBecomeKey = true; overlay.makeKeyAndOrderFront(nil); defer { overlay.orderOut(nil) }
        AIAssistantEncryptedStorage.configure(rootDirectory: URL(fileURLWithPath: context.account.basePath), key: Data(repeating: 7, count: 32), legacyPreferences: nil)
        let storageLocked = AIAssistantEncryptedStorage.isLocked; AIAssistantEncryptedStorage.setLocked(false); defer { AIAssistantEncryptedStorage.setLocked(storageLocked) }
        let locked = LocalAgentPasscodeGate.shared.isLocked; LocalAgentPasscodeGate.shared.setLocked(false); defer { LocalAgentPasscodeGate.shared.setLocked(locked) }
        let chats = AIAssistantChats.shared(context: context), contents = chats.current
        contents.floatingWindow = overlay; chats.floating = ({ $0 === contents }, { _ in }, {}, { nil }, { true }); defer { chats.floating = nil }
        var messages: [Message] = []
        let view = contents.historyView.start(next: { h, _ in messages = h.entries.map(\.message) }); defer { view.dispose() }
        var offered: LocalAgentConfirmation?
        AppActions.register(.localAgentConfirm) { _, input in
            offered = input.0
            if !chats.confirm(input.0, completion: input.1) { XCTFail(); input.1(.declined) }
        }
        defer { AppActions.unregister(.localAgentConfirm) }

        let dispatcher = LocalAgentActionDispatcher(environment: TelegramAgentEnvironment(context: context), permissions: { LocalAgentPermissions() }).authorizedDispatcher(chatKey: contents.chatKey)
        let handed = expectation(description: "handed")
        DispatchQueue.global().async {
            XCTAssertEqual((try? dispatcher.perform(action: tool, params: params).get() as? [String: Any])?["awaiting_user"] as? Bool, true)
            handed.fulfill()
        }
        wait(for: [handed], timeout: 10)
        let message = try XCTUnwrap(messages.last { $0.text == caption })
        guard case let .card(card)? = message.attributes.compactMap({ $0 as? ChatAssistantWidgetAttribute }).first?.content else { return XCTFail() }
        let buttons = tool == "send_file" ? ["Cancel", "Send"] : ["Cancel", "Send", "Always allow sending to Recipient"]
        XCTAssertTrue(card.title.contains("Recipient") && card.buttons.map(\.title) == buttons && card.buttons.map(\.request) == (tool == "send_file" ? ["confirm:no", "confirm:yes"] : ["confirm:no", "confirm:yes", "confirm:always"]))

        let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
        let row = try XCTUnwrap(prepareRows([entry], interaction: ChatInteraction(chatLocation: .peer(message.id.peerId), context: context, mode: .customChatContents(contents: contents))).first as? ChatCompactAssistantWidgetItem)
        XCTAssertEqual(row.caption?.attributedString.string, caption)
        if tool == "send_file" {
            XCTAssertEqual((message.media.first as? TelegramMediaImage)?.representations.first?.dimensions, PixelDimensions(2, 3))
            let preview = try XCTUnwrap(ChatLoomDrawnCard.assistantWidget(row, width: 420, height: row.height, env: .detached)?.groups.flatMap(\.layers).compactMap { if case let .imageSource(_, f) = $0 { return f }; return nil }.first)
            let firstButton = try XCTUnwrap(row.buttons.first)
            XCTAssertTrue(preview.width > 0 && abs(preview.width / preview.height - 2.0 / 3.0) < 0.01 && preview.maxY <= firstButton.frame.minY)
        }
        XCTAssertEqual(row.buttons.map { $0.title.attributedString.string }, buttons)
        try XCTUnwrap(row.buttons.first).invoke()
        XCTAssertEqual(contents.historyRecords.last?.draft?.state, .declined)

        overlay.orderOut(nil)
        var hidden = try XCTUnwrap(offered)
        let before = contents.historyRecords.count
        var outcome: LocalAgentPendingConfirmation.Outcome?
        XCTAssertTrue(hidden.handsOff && chats.confirm(hidden, completion: { outcome = $0 }) && outcome == .declined && contents.historyRecords.count == before)
        hidden.handsOff = false
        XCTAssertFalse(chats.confirm(hidden, completion: { _ in XCTFail() }))
    }
}
