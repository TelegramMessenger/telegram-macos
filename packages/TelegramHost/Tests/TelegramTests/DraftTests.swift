import AppAnalytics
import ChatHistoryModel
import ChatModeTypes
import ChatUI
import Foundation
import LoomDesktop
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import XCTest
@testable import MediaRecorder
@testable import TelegramStart

final class DraftTests: XCTestCase {
    private static var usedLater: (start: TelegramStart, logger: Logger)?
    private let friend = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7_770_002))

    private func read<T>(_ signal: Signal<T, NoError>) -> T? {
        var result: T?
        let done = DispatchSemaphore(value: 0)
        _ = signal.start(next: { result = $0 }, completed: { done.signal() })
        XCTAssertEqual(done.wait(timeout: .now() + 20), .success)
        return result
    }

    private func stored(_ context: StartContext) -> (draft: SynchronizeableChatInputState?, state: ChatInterfaceState?) {
        let result = read(context.engine.peers.getOpaqueChatInterfaceState(peerId: friend, threadId: nil)) ?? nil
        return (result?.synchronizeableInputState, result?.opaqueData.flatMap { try? EngineDecoder.decode(ChatInterfaceState.self, from: $0) })
    }

    private func messages(_ context: StartContext, _ text: String) -> Int {
        read(context.account.postbox.transaction { [friend] transaction in
            var count = 0
            transaction.withAllMessages(peerId: friend) { message in
                if message.text == text { count += 1 }
                return true
            }
            return count
        }) ?? -1
    }

    private func end() { NotificationCenter.default.post(name: Platform.current.application.notification(.willTerminate), object: nil) }

    func testTheChatIsSavedWhenTheAppEndsAndWhenTheAccountGoes() throws {
        let folder = try newFolder()
        install(Platform.headless(input: WindowInput.start()))
        _ = try LoomHostProgram(["--shot", folder.appendingPathComponent("shot.png").path], size: TelegramStart.size)
        let start = try TelegramStart(folder: folder.appendingPathComponent("root"), size: TelegramStart.size) { _ in }
        Self.usedLater = (start, .shared)
        start.start(sample: folder.path)
        XCTAssertTrue(wait { start.app?.context != nil })
        let context = try XCTUnwrap(start.app?.context)
        XCTAssertTrue(start.open("chat.screen", state: ["peerId": .int(Int(friend.toInt64()))]))
        XCTAssertTrue(wait { ChatController<StartContext>.binding(start.app?.main?.pages.controller)?.isLoaded() == true })
        let interaction = try XCTUnwrap(ChatController<StartContext>.binding(start.app?.main?.pages.controller)).chatInteraction
        func change(_ change: (ChatInterfaceState) -> ChatInterfaceState) { interaction.update { $0.updatedInterfaceState(change) } }
        func type(_ text: String) { change { $0.withUpdatedInputState(.init(inputText: text)) } }
        func send(_ text: String) { type(text); interaction.sendMessage(false, nil, nil) }

        type("typed before the end"); end()
        XCTAssertEqual(stored(context).draft?.text, "typed before the end")

        for (restored, text) in [(false, "caption"), (true, "another draft")] {
            var editor: ChatInteraction? = ChatInteraction(chatLocation: .peer(friend), context: context)
            if restored { editor?.didRestore() }
            editor?.update { $0.updatedInterfaceState { $0.withUpdatedInputState(.init(inputText: text)) } }
            editor = nil
            XCTAssertEqual(stored(context).draft?.text, restored ? text : "typed before the end")
        }
        send("sent before the end"); end()
        XCTAssertNil(stored(context).draft)
        XCTAssertEqual(interaction.presentation.interfaceState.inputState.inputText, "")
        XCTAssertEqual(messages(context, "sent before the end"), 1)

        let message = try XCTUnwrap(read(context.account.postbox.transaction { [friend] transaction in
            transaction.getTopPeerMessageId(peerId: friend, namespace: Namespaces.Message.Cloud).flatMap(transaction.getMessage)
        }) ?? nil)
        change { $0.withUpdatedReplyMessageId(EngineMessageReplySubject(messageId: message.id, quote: nil, innerSubject: nil)).withUpdatedForwardMessageIds([message.id]) }
        end()
        XCTAssertEqual(stored(context).draft?.replySubject?.messageId, message.id)
        XCTAssertEqual(stored(context).state?.forwardMessageIds, [message.id])
        change { $0.withUpdatedReplyMessageId(nil).withUpdatedForwardMessageIds([]) }

        func edit(_ text: String) { change { $0.withEditMessage(message).updatedEditState { $0?.withUpdated(state: .init(inputText: text)) } } }
        func offered(over field: String) -> String? {
            let edits = RefusedEdits(), place = SubmittedEdit.Place(account: context.peerId, location: .peer(friend), mode: .history)
            edits.restore(context.peerId, from: context.account.postbox)
            _ = read(context.account.postbox.transaction { _ in })
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            guard edits.next(in: place, over: .init().withUpdatedInputState(.init(inputText: field))) != nil else { return nil }
            edits.forget(message.id, in: context.account.postbox)
            return edits.take(message.id, account: context.peerId)?.reopened(in: .init()).editState?.inputState.inputText
        }
        type("typed before the edit")
        edit("an open edit"); end()
        XCTAssertEqual(stored(context).draft?.text, "typed before the edit")
        XCTAssertEqual(offered(over: "typed before the edit"), "an open edit")

        interaction.sendMessage(false, nil, nil)
        XCTAssertNil(interaction.presentation.interfaceState.editState)
        XCTAssertEqual(offered(over: ""), "an open edit")

        for meanwhile in [{}, { self.end(); _ = self.read(context.account.postbox.transaction { $0.deleteMessages([message.id], forEachMedia: nil) }) }] {
            edit("a dropped edit")
            interaction.saveState()
            meanwhile()
            interaction.cancelEditing(true); end()
            XCTAssertNil(offered(over: ""))
        }

        _ = context.account.postbox.transaction { _ in Thread.sleep(forTimeInterval: 6) }.start()
        send("sent while the database is busy")
        let began = Date()
        end()
        XCTAssertLessThan(Date().timeIntervalSince(began), 3)
        XCTAssertNil(stored(context).draft)
        XCTAssertEqual(messages(context, "sent while the database is busy"), 1)

        let secret = ChatLocation.peer(PeerId(namespace: Namespaces.Peer.SecretChat, id: friend.id))
        func record() -> ChatRecordingAudioState {
            let devices = HeadlessCaptureDevices(microphones: [HeadlessMicrophoneInput(uniqueID: "a")]), platform = Platform.current
            defer { Platform.install(platform) }
            Platform.install(Platform.headless(captureDevices: devices))
            let voice = ChatRecordingAudioState(context: context, liveUpload: false, autohold: true)
            voice.start()
            _ = read(voice.previewData)
            devices.opened.first?.playTone(seconds: 1)
            return voice
        }
        func film(from start: Double = 0.5) -> ChatRecordingVideoState {
            let video = ChatRecordingVideoState(pipeline: VideoRecorderPipeline(path: NSTemporaryDirectory() + UUID().uuidString, liveUploading: nil) { _, _ in nil }, autohold: true)
            video.pipeline.restore([Data([7])], seconds: [2]) {}
            video.updateTrimRange(start ..< 1.5, duration: 2)
            video.isOneTime = true
            return video
        }
        for recording in [record(), film()] {
            recording.keep(in: secret, context: context, until: .now() + 10)
            XCTAssertNil(ChatRecordingState.kept(in: secret, context: context))
        }
        func submit(_ recording: ChatRecordingState, _ media: Signal<[MediaSenderContainer], NoError>) {
            interaction.update { $0.withRecordingState(recording) }
            MediaRecorderHooks.setPendingRecording(interaction, media, Analytics.shared.unresolvedContext(), nil)
            MediaRecorderHooks.clearRecordingState(interaction)
        }
        func sentOne(_ name: String) -> Signal<[MediaSenderContainer], NoError> { .single([MediaSenderContainer(path: folder.path, caption: name)]) }
        submit(film(), .single([]))
        submit(film(), sentOne("sent before the end"))
        XCTAssertTrue(wait { messages(context, "sent before the end") == 2 })
        end()
        XCTAssertNil(ChatRecordingState.kept(in: .peer(friend), context: context))
        let unsent = (1 ... 10).map { film(from: Double($0) / 10) }
        submit(unsent[0], sentOne("kept instead"))
        unsent.dropFirst().forEach { submit($0, .never()) }
        end()
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(messages(context, "kept instead"), 0)
        for recording in unsent.reversed() {
            let kept = try XCTUnwrap(ChatRecordingState.kept(in: .peer(friend), context: context))
            XCTAssertEqual(kept.pendingTrimRange, recording.pendingTrimRange)
            kept.restore()
            XCTAssertTrue(wait { ChatRecordingState.kept(in: .peer(friend), context: context)?.pendingTrimRange != recording.pendingTrimRange })
        }

        func assertOnlyTheUnsentOneComesBack() throws {
            RunLoop.main.run(until: Date().addingTimeInterval(1))
            let left = try XCTUnwrap(ChatRecordingState.kept(in: .peer(friend), context: context), "it is found behind the free places")
            XCTAssertEqual(left.pendingTrimRange, 0.2 ..< 1.5)
            left.restore()
            XCTAssertTrue(wait { ChatRecordingState.kept(in: .peer(friend), context: context) == nil }, "it comes back once and the sent ones leave no copy")
        }
        _ = context.account.postbox.transaction { _ in Thread.sleep(forTimeInterval: 5) }.start()
        submit(film(), sentOne("sent after the end"))
        submit(film(from: 0.2), .never())
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        end()
        XCTAssertNotNil(ChatRecordingState.kept(in: .peer(friend), context: context), "the message isn't stored yet")
        XCTAssertTrue(wait { messages(context, "sent after the end") == 1 })
        try assertOnlyTheUnsentOneComesBack()

        let late = Promise<[EngineMessage.Id?]>()
        for _ in 1 ... 2 {
            _ = (film().keptUntilSent(sentOne("late"), in: .peer(friend), context: context) |> mapToSignal { $0[0].enqueuing(late.get() |> take(1)) }).start()
        }
        submit(film(from: 0.2), .never())
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        end()
        late.set(.single([EngineMessage.Id(peerId: friend, namespace: 0, id: 1)]))
        try assertOnlyTheUnsentOneComesBack()

        let slow: Signal<[EngineMessage.Id?], NoError> = .single([EngineMessage.Id(peerId: friend, namespace: 0, id: 1)]) |> delay(1.5, queue: Queue())
        _ = (film().keptUntilSent(sentOne("slow"), in: .peer(friend), context: context) |> mapToSignal { $0[0].enqueuing(slow) }).start()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        end()
        XCTAssertNil(ChatRecordingState.kept(in: .peer(friend), context: context), "sent while the app was quitting")

        var refused: [EngineMessage.Id?] = []
        _ = (film().keptUntilSent(sentOne("refused"), in: .peer(friend), context: context) |> mapToSignal { $0[0].enqueuing(.single([nil])) }).start(next: { refused = $0 })
        XCTAssertTrue(wait { refused.count == 1 && ChatRecordingState.kept(in: .peer(friend), context: context) != nil })
        ChatRecordingState.kept(in: .peer(friend), context: context)?.restore()
        XCTAssertTrue(wait { ChatRecordingState.kept(in: .peer(friend), context: context) == nil })

        interaction.update { $0.withRecordingState(film()) }
        end()
        XCTAssertNotNil(ChatRecordingState.kept(in: .peer(friend), context: context))
        let video = try XCTUnwrap(ChatRecordingState.kept(in: .peer(friend), context: context) as? ChatRecordingVideoState)
        video.start()
        video.restore()
        XCTAssertEqual((read(video.pipeline.pausedInfo |> filter { $0 != nil } |> take(1)) ?? nil).flatMap { FileManager.default.contents(atPath: $0.path) }, Data([7]))
        XCTAssertEqual([video.pendingTrimRange, video.isOneTime && video.isResting ? 0 ..< 1 : nil], [0.5 ..< 1.5, 0 ..< 1])
        XCTAssertTrue(wait { ChatRecordingState.kept(in: .peer(friend), context: context) == nil })
        interaction.update { $0.withRecordingState(record()) }
        end()
        let kept = try XCTUnwrap(ChatRecordingState.kept(in: .peer(friend), context: context))
        kept.restore()
        XCTAssertEqual(try XCTUnwrap(read(kept.previewData) ?? nil).duration, 1, accuracy: 0.01)
        XCTAssertTrue(wait { ChatRecordingState.kept(in: .peer(friend), context: context) == nil })
        interaction.update { $0.withRecordingState(record()) }

        type("typed before the switch")
        _ = start.app?.shared.accountManager.transaction { $0.updateRecord(context.account.id) { _ in nil } }.start()
        XCTAssertTrue(wait { start.app?.context !== context })
        XCTAssertEqual(stored(context).draft?.text, "typed before the switch")

        XCTAssertNil(start.app?.main)
        let written = Atomic(value: false)
        Postbox.sharedQueue.justDispatch { Thread.sleep(forTimeInterval: 0.2) }
        PendingChatRemovals.get(context).schedule(peerId: friend, text: "") { [friend] in context.engine.peers.removePeerChat(peerId: friend, reportChatSpam: false) |> ignoreValues |> afterCompleted { _ = written.swap(true) } }
        end()
        XCTAssertTrue(written.with { $0 })
        XCTAssertEqual(messages(context, "sent before the end"), 0)
        XCTAssertTrue(wait { !FileManager.default.fileExists(atPath: context.engine.resources.mediaBasePath) }, "signing out leaves no recording")
        start.finish()
    }
}
