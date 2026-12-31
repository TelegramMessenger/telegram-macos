import AppAnalytics
import AppWiring
import ChatCore
import ChatHistoryModel; import ChatInputPanel
import ChatModeTypes
import InputDataUI
import OnDeviceSpeech
import SwiftSignalKit
import TelegramCore
import TelegramMedia
import XCTest
@testable import MediaRecorder

private final class FinishedRecording: ChatRecordingState { override var data: Signal<[MediaSenderContainer], NoError> { .single([]) } }

final class RecorderWiringTests: WiringTestCase {
    func testARecordingThatCouldNotBeStoredIsToldOnEverySystem() throws {
        let context = try account()
        var told: [String] = []
        let previous = LoomAsk.presentProvider
        LoomAsk.presentProvider = { _, spec, _, _, _, _, _, _ in told.append(LoomAsk.bounded(spec)["text"]?.text ?? "") }
        defer { LoomAsk.presentProvider = previous }
        AppHooks.installMediaRecorder()
        MediaRecorderHooks.recordingNotStored(context, nil)
        MediaRecorderHooks.videoNotStored(context, 4.2, true)
        waitUntil("Both warnings are shown") { told.count == 2 }
        XCTAssertFalse(told.contains(""))
        XCTAssertNotEqual(told[0], told[1])
    }

    func testAScheduledRecordingStaysUntilItsTimeIsChosen() throws {
        watch("app.date_picker", asModal: true)
        AppHooks.installMediaRecorder()
        let context = try account(), chat = ChatInteraction(chatLocation: .peer(context.peerId), context: context, mode: .scheduled), recording = FinishedRecording(autohold: true)
        var times: [Date?] = []
        chat.sendRecordingMediaWithAnalytics = { times.append($3?.date) }
        chat.update { $0.withRecordingState(recording) }
        chat.sendRecording(recording, via: .keyboard)
        XCTAssertTrue(chat.presentation.recordingState === recording && times.isEmpty)
        try XCTUnwrap(OpenedScreen.opened.last?.native("selected", as: ((Date, Int32?) -> Void).self))(.distantFuture, nil)
        waitUntil("The recording is scheduled") { chat.presentation.recordingState == nil && times == [.distantFuture] }
    }

    func testAScheduledPollAndPlaceStayUntilTheirTimeIsChosen() throws {
        watch("app.date_picker", asModal: true)
        let context = try account(), chat = ChatInteraction(chatLocation: .peer(context.peerId), context: context, mode: .scheduled)
        var times: [Date?] = [], isClosed = false, isConfirmed = false
        chat.sendMedias = { _, _, _, _, _, schedule, _, _, _ in times.append(schedule?.date) }
        func choose() throws { try XCTUnwrap(OpenedScreen.opened.last?.native("selected", as: ((Date, Int32?) -> Void).self))(.distantFuture, nil) }
        chat.sendPoll(TelegramMediaDice(emoji: "🎲", value: nil), caption: ChatTextInputState()) { isClosed = true }
        XCTAssertTrue(!isClosed && times.isEmpty)
        try choose()
        XCTAssertTrue(isClosed && times == [.distantFuture])
        chat.confirmLocationSend(analyticsContext: Analytics.shared.unresolvedContext()) { isConfirmed = true }
        XCTAssertFalse(isConfirmed)
        try choose()
        XCTAssertTrue(isConfirmed && chat.locationSchedule?.date == .distantFuture)
    }

    func testARecordingIsKeptUntilItIsUploadedAndQueued() throws {
        let context = try account(), chat = ChatInteraction(chatLocation: .peer(context.peerId), context: context), resources = context.engine.resources
        let sound = Data("sound".utf8), file = try folder().appendingPathComponent("recording"), isKept = { FileManager.default.fileExists(atPath: file.path) }
        for (id, (isVideo, isUploadedFirst)) in zip(Int64(1)..., [(false, true), (true, true), (false, false), (true, false)]) {
            var uploaded = {}, waiting: [MediaSenderContainer] = [], media: TelegramMediaFile?
            chat.sendMedia = { waiting = $0 }
            try sound.write(to: file)
            func record() {
                let upload = PreUploadManager(file.path, id: id) { uploaded = $1; return EmptyDisposable }
                let voice = VoiceSenderContainer(data: RecordedAudioData(duration: 4, waveform: nil, id: id, path: file.path), id: id, isOneTime: isVideo, fileOwner: upload)
                let video = VideoMessageSenderContainer(path: file.path, duration: 4, size: CGSize(width: 8, height: 8), id: id, isOneTime: isVideo, fileOwner: upload)
                chat.submitRecording(.single([isVideo ? video : voice]), analyticsContext: Analytics.shared.unresolvedContext(), request: nil)
            }
            record()
            if isUploadedFirst { uploaded() }
            let queueing = Sender.generateMedia(for: try XCTUnwrap(waiting.first), account: context.account, isSecretRelated: false).start(next: { media = $0.0 as? TelegramMediaFile })
            waitUntil("The message has the recording") { media.flatMap { resources.completedResourceStoragePath(id: EngineMediaResource($0.resource).id) }.map(EngineMediaBoxContent.read(path:)) == sound }
            queueing.dispose()
            XCTAssertEqual((media?.resource as? LocalFileMediaResource)?.fileId == id, !isVideo, "Only a view-once message is uploaded anew")
            waiting = []
            if !isUploadedFirst {
                settle()
                XCTAssertTrue(isKept(), "The upload still reads the recording")
                uploaded()
            }
            waitUntil("The recording is removed") { !isKept() }
        }
    }

    func testAnUploadIsNotAwaitedOnTheQueueOfTheMessages() {
        let queue = Queue(), asked = expectation(description: "The upload may start")
        queue.async { _ = telegramAccountAuxiliaryMethods.fetchResourceMediaReferenceHash(LocalFileMediaResource(fileId: 1)).start(completed: { queue.isCurrent() ? () : asked.fulfill() }) }
        wait(for: [asked], timeout: 5)
    }
}
