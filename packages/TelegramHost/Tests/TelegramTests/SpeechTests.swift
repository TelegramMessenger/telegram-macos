import ApiCredentials
import ChatCore
import ChatHistoryModel
import ChatInputPanel
@testable import ChatUI
import Foundation
import InputDataUI
import InputTextView
import MediaRecorder
@testable import OnDeviceSpeech
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import XCTest

private final class PanelWithoutViews: ChatVoiceTranscriptionPanelHost {
    let transcriptionEditor: InputEditingSession? = nil

    func updateTranscriptionLevel(_ level: CGFloat) {}
    func animateTranscriptionButton(from origin: ChatDictationButtonOrigin) {}
    func hideTranscriptionView(animated: Bool) {}
    func showDictationEnhanceLoom(_ loom: ChatDictationEnhanceLoom) -> Bool { false }
    func hideDictationEnhanceLoom(_ loom: ChatDictationEnhanceLoom, animated: Bool) {}
    func showTranscriptionAura(context: any AccountContextProtocol) -> ChatVoiceTranscriptionLoom? { nil }
}

extension AccountMediaTests {
    private static let corpus = ProcessInfo.processInfo.environment["ON_DEVICE_SPEECH_CORPUS"].map { URL(fileURLWithPath: $0) }
    private static let said = "and so my fellow americans ask not what your country can do for you ask what you can do for your country"

    static func storeSpeechModels(in root: URL) throws {
        ApiEnvironment.ownFolder = root
        defer { ApiEnvironment.ownFolder = nil }
        let folder = SpeechModels.storageDirectory(profile: ApiEnvironment.isolatedTestProfile), version = SpeechModels(directory: folder).libraryVersion
        var installed: [String: Int64] = [:]
        let entries = try [("silero_vad.onnx", ["silero-vad"]), ("tinylid.bin", ["tinylid"]), ("en-ru-uk.tzf", ["en", "ru", "uk"])].map { name, languages in
            let entry = SpeechModelEntry(document: file(name, LocalFileMediaResource(fileId: .random(in: 1 ... .max)), "application/octet-stream"), languages: languages, version: 1, codes: languages)
            if let corpus {
                try FileManager.default.copyItem(at: corpus.appendingPathComponent(name), to: folder.appendingPathComponent("\(entry.key)-\(entry.id).model"))
                installed[entry.key] = entry.id
            }
            return entry
        }
        try JSONEncoder().encode(SpeechCatalog(version: version, appBuild: "", lastSuccess: Date(), entries: entries)).write(to: folder.appendingPathComponent("catalog.json"))
        try JSONEncoder().encode(installed).write(to: folder.appendingPathComponent("installed.json"))
        _ = SpeechModels.shared
    }

    private func recording() throws -> URL {
        guard let recording = Self.corpus?.appendingPathComponent("en-jfk.ogg") else { throw XCTSkip("ON_DEVICE_SPEECH_CORPUS is not set") }
        guard FileManager.default.fileExists(atPath: recording.path) else { throw XCTSkip("en-jfk.ogg is not in the corpus") }
        return recording
    }

    private func words(_ text: String) -> String { text.lowercased().split { !$0.isLetter }.joined(separator: " ") }

    func testSpeechIsReadyOnceAnAccountIsOpen() throws {
        try needs("MediaDecodeService")
        XCTAssertTrue(Self.wait(10) { SpeechModels.shared.isAvailable })
        XCTAssertTrue(ChatVoiceTranscription.isLiveDictationSupported)
    }

    func testAVoiceMessageBecomesTextOnTheComputer() throws {
        try needs("MediaDecodeService")
        let path = try recording().path
        let sent = Self.send("speech", LocalFileReferenceMediaResource(localFilePath: path, randomId: 21), "audio/ogg").start()
        defer { sent.dispose() }
        var found: Message?
        XCTAssertTrue(Self.wait { found = self.message("speech"); return found != nil })
        let message = try XCTUnwrap(found), file = try XCTUnwrap(message.media.first as? TelegramMediaFile)
        let voice = file.withUpdatedAttributes([.Audio(isVoice: true, duration: 11, title: nil, performer: nil, waveform: nil)])
        var transcript: LocalVoiceTranscript?, hasEnded = false
        let work = (locallyTranscribeVoiceMessage(account: Self.account, message: message, file: voice, localOnly: false) |> deliverOnMainQueue).start(next: { update in
            if case let .complete(value) = update { transcript = value }
        }, completed: { hasEnded = true })
        defer { work.dispose() }
        XCTAssertTrue(Self.wait { hasEnded })
        XCTAssertEqual(words(transcript?.text ?? ""), Self.said)
        XCTAssertEqual(transcript?.words.count, Self.said.split(separator: " ").count)
        XCTAssertEqual(LocalVoiceTranscript.stored(in: try XCTUnwrap(self.message("speech")), resourceId: voice.resource.id.stringRepresentation), transcript)
    }

    func testARecordingBecomesTextBeforeItIsSent() throws {
        let recording = try recording()
        guard RecordedOpusReader(path: recording.path) != nil else { throw XCTSkip("nothing reads Opus here") }
        let context = showAccount(), panel = PanelWithoutViews()
        InputDataUIHooks.install(InputDataUIHooks(mainWindow: { context.window }))
        let chat = ChatInteraction(chatLocation: .peer(Self.friend), context: context)
        let transcription = ChatVoiceTranscription(chatInteraction: chat, panelHost: panel)
        var closings = 0
        transcription.start(analyticsContext: chat.captureAnalyticsContext(sourcePeerId: Self.friend), journey: nil, audio: .clip(try Data(contentsOf: recording), trimRange: nil), closeRecorder: { closings += 1; return true })
        XCTAssertTrue(transcription.isActive)
        XCTAssertTrue(Self.wait { !transcription.isActive })
        XCTAssertEqual(closings, 1)
        XCTAssertEqual(words(chat.presentation.effectiveInput.inputText), Self.said)
    }

    func testTheHelperOfTheLiveCaptionsLiesBesideTheProgram() throws {
        try needs("MediaDecodeService")
        XCTAssertTrue(CallCaptionsService.isAvailable)
        guard let corpus = Self.corpus else { return }
        let service = CallCaptionsService()
        var last = CallCaptionsService.LoadState.loading
        let (client, states) = service.acquire(recognizer: corpus.appendingPathComponent("en-ru-uk.tzf"), voiceDetector: corpus.appendingPathComponent("silero_vad.onnx"))
        let watch = states.start(next: { last = $0 })
        defer { watch.dispose() }
        XCTAssertNotNil(client)
        XCTAssertTrue(Self.wait { last != .loading })
        XCTAssertEqual(last, .ready)
    }
}
