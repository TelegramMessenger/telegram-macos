import Foundation
import SpeechNative
@preconcurrency import SwiftSignalKit

public struct SpeechWord: Codable, Equatable, Sendable {
    public let text: String
    public let start: Double
    public let end: Double
    public let join: Bool

    private enum CodingKeys: String, CodingKey {
        case text, start, end, join
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        text = try fields.decode(String.self, forKey: .text)
        start = try fields.decode(Double.self, forKey: .start)
        end = try fields.decode(Double.self, forKey: .end)
        join = try fields.decodeIfPresent(Bool.self, forKey: .join) ?? false
    }

    public static func text(_ words: [SpeechWord]) -> String {
        var result = ""
        for word in words {
            if !result.isEmpty && !word.join {
                result += " "
            }
            result += word.text
        }
        return result
    }
}

public enum SpeechEvent: Sendable {
    case commit([SpeechWord])
    case partial(open: [SpeechWord], tail: [SpeechWord])
    case language(String)
    case endOfUtterance(at: Double, probability: Float)
}

private struct NativeSpeechEvent: Decodable {
    let type: String
    let words: [SpeechWord]?
    let open: [SpeechWord]?
    let tail: [SpeechWord]?
    let lang: String?
    let at: Double?
    let p: Float?

    var event: SpeechEvent? {
        switch type {
        case "commit":
            return words.map(SpeechEvent.commit)
        case "partial":
            return .partial(open: open ?? [], tail: tail ?? [])
        case "language":
            return lang.flatMap(speechLanguageCode).map(SpeechEvent.language)
        case "eou":
            guard let at = at, let p = p else { return nil }
            return .endOfUtterance(at: at, probability: p)
        default:
            return nil
        }
    }
}

private final class ForegroundSpeech {
    private static let lock = NSLock()
    private static var count = 0
    static let changes = ValuePromise(false, ignoreRepeated: true)

    static var active: Bool { lock.withLock { count > 0 } }

    init() { Self.add(1) }

    deinit { Self.add(-1) }

    private static func add(_ change: Int) {
        lock.withLock { count += change }
        changes.set(active)
    }
}

public final class SpeechSession {
    private let activity = ForegroundSpeech()
    private let recognizer: SpeechRecognizer
    private let handle: OpaquePointer
    private let decoder = JSONDecoder()

    fileprivate init(recognizer: SpeechRecognizer, handle: OpaquePointer) {
        self.recognizer = recognizer
        self.handle = handle
    }

    deinit {
        tinyasr_session_free(handle)
    }

    static func decode(_ json: Data?, decoder: JSONDecoder = JSONDecoder()) -> [SpeechEvent] {
        guard let json = json, let events = try? decoder.decode([NativeSpeechEvent].self, from: json) else {
            return []
        }
        return events.compactMap(\.event)
    }

    public func push(_ pcm: ArraySlice<Float>) -> [SpeechEvent] {
        let samples = Array(pcm)
        return Self.decode(tinyasr_session_push(handle, samples, samples.count).flatMap { pointer in
            String(validatingUTF8: pointer).map { Data($0.utf8) }
        }, decoder: decoder)
    }

    public func finish() -> [SpeechEvent] {
        return Self.decode(tinyasr_session_finish(handle).flatMap { pointer in
            String(validatingUTF8: pointer).map { Data($0.utf8) }
        }, decoder: decoder)
    }
}

public final class SpeechRecognizer: @unchecked Sendable {
    private let handle: OpaquePointer
    private let codes: [String]
    private static let beam: UInt32 = ProcessInfo.processInfo.activeProcessorCount <= 4 ? 2 : 4
    private static let threads: UInt32 = UInt32(max(1, min(4, ProcessInfo.processInfo.activeProcessorCount / 2)))

    internal init?(model: URL, vad: URL) {
        guard let handle = telegram_speech_load_recognizer(model.path, vad.path) else {
            return nil
        }
        codes = (0..<tinyasr_lang_count(handle)).compactMap { index in
            tinyasr_lang(handle, index).flatMap { String(validatingUTF8: $0) }
        }
        tinyasr_set_threads(handle, Self.threads)
        self.handle = handle
    }

    deinit {
        tinyasr_free(handle)
    }

    public func session(route: SpeechRoute) -> SpeechSession? {
        let selected = route.recognitionCodes(in: codes)
        guard let start = selected.first else { return nil }
        return selected.joined(separator: ",").withCString { languages in
            start.withCString { start in
                tinyasr_session_new(handle, languages, start, nil, Self.beam).map {
                    SpeechSession(recognizer: self, handle: $0)
                }
            }
        }
    }

    public func transcribe(_ pcm: [Float], route: SpeechRoute, onWords: ([SpeechWord], Float) -> Bool) -> Bool {
        withExtendedLifetime(ForegroundSpeech()) {
            recognize(pcm, route: route, onWords: onWords)
        }
    }

    public static var foregroundSpeechActive: Bool { ForegroundSpeech.active }
    public static var foregroundSpeech: Signal<Bool, NoError> { ForegroundSpeech.changes.get() }

    public func transcribeVideo(_ pcm: [Float], route: SpeechRoute, onWords: ([SpeechWord], Float) -> Bool) -> Bool {
        guard !ForegroundSpeech.active else { return false }
        return recognize(pcm, route: route, onWords: onWords)
    }

    private func recognize(_ pcm: [Float], route: SpeechRoute, onWords: ([SpeechWord], Float) -> Bool) -> Bool {
        guard !pcm.isEmpty else { return true }
        let selected = route.recognitionCodes(in: codes)
        guard !selected.isEmpty else { return false }
        let file = selected.joined(separator: ",").withCString { languages in
            tinyasr_file_new(handle, pcm, pcm.count, languages, Self.beam)
        }
        guard let file = file else { return false }
        defer { tinyasr_file_free(file) }
        let decoder = JSONDecoder()
        while let json = tinyasr_file_next(file).map({ pointer in
            Data((String(validatingUTF8: pointer) ?? "").utf8)
        }) {
            guard let words = try? decoder.decode([SpeechWord].self, from: json),
                  onWords(words, tinyasr_file_progress(file)) else {
                return false
            }
        }
        return true
    }
}

internal final class SpeechLanguageModel: @unchecked Sendable {
    private let handle: OpaquePointer
    private let languages: [String?]

    init?(url: URL) {
        guard let handle = telegram_speech_load_language_model(url.path) else { return nil }
        self.handle = handle
        languages = (0..<tinylid_num_languages(handle)).map {
            tinylid_language(handle, $0).flatMap { String(validatingUTF8: $0) }
        }
    }

    deinit {
        tinylid_free(handle)
    }

    func predict(_ speech: [Float]) -> SpeechLanguageVerdict? {
        var output = [Float](repeating: 0, count: languages.count)
        let status = tinylid_predict(handle, speech, min(speech.count, 30 * 16_000), 16_000, 0, &output)
        guard status == 0 else { return nil }
        var probabilities: [String: Float] = [:]
        for (language, probability) in zip(languages, output) {
            if let language = language, probability.isFinite {
                probabilities[language] = probability
            }
        }
        return SpeechLanguageVerdict(probabilities: probabilities, speechSeconds: Double(speech.count) / 16_000)
    }
}

internal func validateSpeechVAD(_ file: URL) -> Bool {
    return telegram_speech_validate_vad_file(file.path)
}
