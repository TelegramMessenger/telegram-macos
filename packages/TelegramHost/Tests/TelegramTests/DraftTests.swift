import ChatHistoryModel
import ChatModeTypes
import ChatUI
import Foundation
import LoomDesktop
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import TelegramStart

final class DraftTests: XCTestCase {
    private static var usedLater: (start: TelegramStart, logger: Logger)?
    private let friend = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7_770_002))

    private func reach(_ isReached: () -> Bool, line: UInt = #line) {
        let end = Date().addingTimeInterval(60)
        while !isReached(), Date() < end { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
        XCTAssertTrue(isReached(), line: line)
    }

    private func read<T>(_ context: StartContext, _ value: @escaping (Transaction) -> T) -> T? {
        var result: T?
        let done = DispatchSemaphore(value: 0)
        _ = context.account.postbox.transaction(value).start(next: { result = $0 }, completed: { done.signal() })
        XCTAssertEqual(done.wait(timeout: .now() + 20), .success)
        return result
    }

    private func stored(_ context: StartContext) -> (draft: SynchronizeableChatInputState?, state: ChatInterfaceState?) {
        var result: OpaqueChatInterfaceState?
        let done = DispatchSemaphore(value: 0)
        _ = context.engine.peers.getOpaqueChatInterfaceState(peerId: friend, threadId: nil).start(next: { result = $0 }, completed: { done.signal() })
        XCTAssertEqual(done.wait(timeout: .now() + 20), .success)
        return (result?.synchronizeableInputState, result?.opaqueData.flatMap { try? EngineDecoder.decode(ChatInterfaceState.self, from: $0) })
    }

    private func messages(_ context: StartContext, _ text: String) -> Int {
        read(context) { [friend] transaction in
            var count = 0
            transaction.withAllMessages(peerId: friend) { message in
                if message.text == text { count += 1 }
                return true
            }
            return count
        } ?? -1
    }

    private func end() { NotificationCenter.default.post(name: Platform.current.application.notification(.willTerminate), object: nil) }

    func testTheChatIsSavedWhenTheAppEndsAndWhenTheAccountGoes() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let usual = Platform.current
        addTeardownBlock { Platform.install(usual) }
        Platform.install(Platform.headless(input: WindowInput.start()))
        _ = try LoomHostProgram(["--shot", folder.appendingPathComponent("shot.png").path], size: TelegramStart.size)
        let start = try TelegramStart(folder: folder.appendingPathComponent("root"), size: TelegramStart.size) { _ in }
        Self.usedLater = (start, .shared)
        start.start(sample: folder.path)
        reach { start.app?.context != nil }
        let context = try XCTUnwrap(start.app?.context)
        XCTAssertTrue(start.open("chat.screen", state: ["peerId": .int(Int(friend.toInt64()))]))
        reach { ChatController<StartContext>.binding(start.app?.main?.pages.controller)?.isLoaded() == true }
        let interaction = try XCTUnwrap(ChatController<StartContext>.binding(start.app?.main?.pages.controller)).chatInteraction
        func change(_ change: (ChatInterfaceState) -> ChatInterfaceState) { interaction.update { $0.updatedInterfaceState(change) } }
        func type(_ text: String) { change { $0.withUpdatedInputState(.init(inputText: text)) } }
        func send(_ text: String) {
            type(text)
            interaction.sendMessage(false, nil, nil)
        }

        type("typed before the end")
        end()
        XCTAssertEqual(stored(context).draft?.text, "typed before the end")

        send("sent before the end")
        end()
        XCTAssertNil(stored(context).draft)
        XCTAssertEqual(interaction.presentation.interfaceState.inputState.inputText, "")
        XCTAssertEqual(messages(context, "sent before the end"), 1)

        let message = try XCTUnwrap(read(context) { [friend] transaction in
            transaction.getTopPeerMessageId(peerId: friend, namespace: Namespaces.Message.Cloud).flatMap(transaction.getMessage)
        } ?? nil)
        change { $0.withUpdatedReplyMessageId(EngineMessageReplySubject(messageId: message.id, quote: nil, innerSubject: nil)).withUpdatedForwardMessageIds([message.id]) }
        end()
        XCTAssertEqual(stored(context).draft?.replySubject?.messageId, message.id)
        XCTAssertEqual(stored(context).state?.forwardMessageIds, [message.id])
        change { $0.withUpdatedReplyMessageId(nil).withUpdatedForwardMessageIds([]) }

        type("typed before the edit")
        change { $0.withEditMessage(message).updatedEditState { $0?.withUpdated(state: .init(inputText: "an open edit")) } }
        end()
        XCTAssertEqual(stored(context).draft?.text, "typed before the edit")

        interaction.sendMessage(false, nil, nil)
        XCTAssertNil(interaction.presentation.interfaceState.editState)
        let place = SubmittedEdit.Place(account: context.peerId, location: .peer(friend), mode: .history)
        var edits = RefusedEdits()
        edits.restore(context.peerId, from: context.account.postbox)
        reach { edits.next(in: place, over: .init()) != nil }
        XCTAssertEqual(edits.take(message.id, account: context.peerId)?.reopened(in: .init()).editState?.inputState.inputText, "an open edit")
        edits.forget(message.id, in: context.account.postbox)
        edits = RefusedEdits()
        edits.restore(context.peerId, from: context.account.postbox)
        _ = read(context) { _ in }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertNil(edits.next(in: place, over: .init()))

        _ = context.account.postbox.transaction { _ in Thread.sleep(forTimeInterval: 6) }.start()
        send("sent while the database is busy")
        let began = Date()
        end()
        XCTAssertLessThan(Date().timeIntervalSince(began), 3)
        XCTAssertNil(stored(context).draft)
        XCTAssertEqual(messages(context, "sent while the database is busy"), 1)

        type("typed before the switch")
        _ = start.app?.shared.accountManager.transaction { $0.updateRecord(context.account.id) { _ in nil } }.start()
        reach { start.app?.context !== context }
        XCTAssertEqual(stored(context).draft?.text, "typed before the switch")

        XCTAssertNil(start.app?.main)
        let written = Atomic(value: false)
        Postbox.sharedQueue.justDispatch { Thread.sleep(forTimeInterval: 0.2) }
        PendingChatRemovals.get(context).schedule(peerId: friend, text: "") { [friend] in context.engine.peers.removePeerChat(peerId: friend, reportChatSpam: false) |> ignoreValues |> afterCompleted { _ = written.swap(true) } }
        end()
        XCTAssertTrue(written.with { $0 })
        XCTAssertEqual(messages(context, "sent before the end"), 0)
        start.finish()
    }
}
