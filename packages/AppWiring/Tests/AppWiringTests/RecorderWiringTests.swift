import AppAnalytics
import AppWiring
import ChatCore
import ChatHistoryModel
import ChatModeTypes
import InputDataUI
import OnDeviceSpeech
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMedia
import XCTest
@testable import MediaRecorder

final class RecorderWiringTests: WiringTestCase {
    func testARecordingThatCouldNotBeStoredIsToldOnEverySystem() throws {
        let context = try account()
        var told: [String] = []
        let previous = AlertsLoomScreens.makeAlert
        AlertsLoomScreens.makeAlert = { told.append($0.data.info); return nil }
        defer { AlertsLoomScreens.makeAlert = previous }
        AppHooks.installMediaRecorder()
        MediaRecorderHooks.recordingNotStored(context, nil)
        MediaRecorderHooks.videoNotStored(context, 4.2, true)
        waitUntil("Both warnings are shown") { told.count == 2 }
        XCTAssertFalse(told.contains(""))
        XCTAssertNotEqual(told[0], told[1])
    }

    func testARecordingIsKeptUntilItIsUploadedAndQueued() throws {
        let context = try account(), chat = ChatInteraction(chatLocation: .peer(context.peerId), context: context), box = context.account.postbox.mediaBox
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
            waitUntil("The message has the recording") { media.flatMap { box.completedResourcePath($0.resource) }.map(MediaBoxContent.read(path:)) == sound }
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
