import Foundation
import LoomUI
import MediaPlayerCore
import OnDeviceSpeech
import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramMedia

extension SpeechRoute: VideoCaptionsRoute {}

@available(macOS 10.15, *)
struct VideoCaptionsRecognition: VideoCaptionsSpeech {
    private let models = SpeechModels.shared

    var changes: Signal<Void, NoError> { combineLatest(models.changes, SpeechRecognizer.foregroundSpeech) |> map { _ in () } }
    var hasLanguageModel: Bool { models.hasCaptionLanguageModel }
    var isInterrupted: Bool { SpeechRecognizer.foregroundSpeechActive }

    func language(of samples: [Float], explicit: Bool) async -> String? {
        await models.languageID(samples, wait: explicit, explicit: explicit)?.language()
    }

    func route(language: String) -> SpeechRoute? {
        models.callCaptionRoute(language: language)
    }

    func downloadProgress(for route: SpeechRoute) -> Signal<Double?, NoError> {
        models.callCaptionDownloadProgress(for: route)
    }

    func load(_ route: SpeechRoute, explicit: Bool) async -> SpeechRecognizer? {
        if explicit { return await models.load(route, explicit: true) }
        return await models.loadIfInstalled(route)
    }

    func transcribe(_ samples: [Float], route: SpeechRoute, with model: SpeechRecognizer, onWords: ([VideoCaptionsPiece]) -> Bool) -> Bool {
        model.transcribeVideo(samples, route: route) { words, _ in
            onWords(words.map { VideoCaptionsPiece(word: CaptionWord(text: $0.text, start: $0.start, end: $0.end), join: $0.join) })
        }
    }
}

private let captionsHistory = VideoCaptionsHistory<SpeechRoute>()

protocol VideoCaptionSession: AnyObject {
    func update()
}

@available(macOS 10.15, *)
extension VideoCaptionsSession: VideoCaptionSession where Speech == VideoCaptionsRecognition {
    convenience init(engine: TelegramEngine, file: FileMediaReference, duration: Double, requested: Bool) {
        let reader = VideoCaptionsReader(engine: engine, file: file, hls: HLSVideoContent.minimizedHLSQuality(file: file, initialQuality: .quality(0)))
        self.init(
            speech: VideoCaptionsRecognition(), history: captionsHistory, id: [AnyHashable(engine.account.id), AnyHashable(file.media.fileId)],
            duration: duration, requested: requested,
            line: { text, fontSize in
                let line = LoomCoreTextBackend.line(text, font: .boldSystemFont(ofSize: fontSize))
                return VideoCaptionLine(width: Double(line.width), offset: { Double(line.offset(at: $0)) })
            },
            samples: { reader.samples(range: $0) })
    }
}
