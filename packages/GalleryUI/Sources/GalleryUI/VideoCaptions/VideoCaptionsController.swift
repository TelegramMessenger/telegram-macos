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
private struct VideoCaptionsRecognition: VideoCaptionsSpeech {
    private let models = SpeechModels.shared

    var changes: Signal<Void, NoError> { models.changes }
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

protocol VideoCaptionSession: AnyObject {}

@available(macOS 10.15, *)
final class VideoCaptionsController: VideoCaptionSession {
    private static let history = VideoCaptionsHistory<SpeechRoute>()
    private let session: VideoCaptionsSession<VideoCaptionsRecognition>

    var clock: (() -> (MediaPlayerStatus, CGFloat)?)? {
        didSet {
            session.clock = clock.map { clock in
                {
                    clock().map { status, width in
                        var isPlaying = false
                        if case .playing = status.status { isPlaying = true }
                        return VideoCaptionsClock(timestamp: status.timestamp, generationTimestamp: status.generationTimestamp,
                                                  rate: Double(status.baseRate), isPlaying: isPlaying, width: width)
                    }
                }
            }
        }
    }
    var display: ((VideoCaptionCue?) -> Void)? {
        didSet { session.display = display }
    }
    var notify: ((String) -> Void)? {
        didSet { session.notify = notify }
    }

    init(engine: TelegramEngine, file: FileMediaReference, duration: Double, requested: Bool) {
        let reader = VideoCaptionsReader(engine: engine, file: file, hls: HLSVideoContent.minimizedHLSQuality(file: file, initialQuality: .quality(0)))
        session = VideoCaptionsSession(
            speech: VideoCaptionsRecognition(), history: Self.history, id: [AnyHashable(engine.account.id), AnyHashable(file.media.fileId)],
            duration: duration, requested: requested,
            line: { text, fontSize in
                let line = LoomCoreTextBackend.line(text, font: .boldSystemFont(ofSize: fontSize))
                return VideoCaptionLine(width: Double(line.width), offset: { Double(line.offset(at: $0)) })
            },
            samples: { reader.samples(range: $0) })
    }

    func start() {
        session.start()
    }
}
