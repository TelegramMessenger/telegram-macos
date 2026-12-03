import Darwin
import Foundation
import SpeechNative

public struct SpeechWord: Codable, Equatable, Sendable {
    public let text: String
    public let start: Double
    public let end: Double
    public let join: Bool

    public init(text: String, start: Double, end: Double, join: Bool) {
        self.text = text
        self.start = start
        self.end = end
        self.join = join
    }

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
            return lang.map(SpeechEvent.language)
        case "eou":
            guard let at = at, let p = p else { return nil }
            return .endOfUtterance(at: at, probability: p)
        default:
            return nil
        }
    }
}

public final class SpeechSession {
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

    public func push(_ pcm: ArraySlice<Float>) -> [SpeechEvent] {
        return pcm.withUnsafeBufferPointer { buffer in
            return decode(tinyasr_session_push(handle, buffer.baseAddress, buffer.count))
        }
    }

    public func finish() -> [SpeechEvent] {
        return decode(tinyasr_session_finish(handle))
    }

    private func decode(_ json: UnsafePointer<CChar>?) -> [SpeechEvent] {
        guard let json = json, let events = try? decoder.decode([NativeSpeechEvent].self, from: nativeJSON(json)) else {
            return []
        }
        return events.compactMap(\.event)
    }
}

public final class SpeechRecognizer: @unchecked Sendable {
    private let handle: OpaquePointer
    private static let beam: UInt32 = ProcessInfo.processInfo.activeProcessorCount <= 4 ? 2 : 4

    internal init?(model: URL, vad: URL) {
        guard let modelBytes = try? Data(contentsOf: model, options: .mappedIfSafe),
              let vadBytes = try? Data(contentsOf: vad, options: .mappedIfSafe),
              let handle = modelBytes.withUnsafeBytes({ modelBuffer in
                  vadBytes.withUnsafeBytes { vadBuffer in
                      tinyasr_load(modelBuffer.bindMemory(to: UInt8.self).baseAddress, modelBuffer.count,
                                   vadBuffer.bindMemory(to: UInt8.self).baseAddress, vadBuffer.count, nil, 0)
                  }
              }) else {
            return nil
        }
        self.handle = handle
    }

    deinit {
        tinyasr_free(handle)
    }

    public func session(route: SpeechRoute) -> SpeechSession? {
        guard let start = route.languages.first else { return nil }
        return route.languages.joined(separator: ",").withCString { languages in
            start.withCString { start in
                tinyasr_session_new(handle, languages, start, nil, Self.beam).map {
                    SpeechSession(recognizer: self, handle: $0)
                }
            }
        }
    }

    public func transcribe(_ pcm: [Float], route: SpeechRoute, onWords: ([SpeechWord], Float) -> Bool) -> Bool {
        guard !pcm.isEmpty else { return true }
        let file = route.languages.joined(separator: ",").withCString { languages in
            pcm.withUnsafeBufferPointer {
                tinyasr_file_new(handle, $0.baseAddress, $0.count, languages, Self.beam)
            }
        }
        guard let file = file else { return false }
        defer { tinyasr_file_free(file) }
        let decoder = JSONDecoder()
        while let json = tinyasr_file_next(file) {
            guard let words = try? decoder.decode([SpeechWord].self, from: nativeJSON(json)),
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
        guard let bytes = try? Data(contentsOf: url, options: .mappedIfSafe),
              let handle = bytes.withUnsafeBytes({ buffer in
                  tinylid_load(buffer.bindMemory(to: UInt8.self).baseAddress, buffer.count)
              }) else { return nil }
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
        let status = speech.withUnsafeBufferPointer { samples in
            output.withUnsafeMutableBufferPointer { probabilities in
                tinylid_predict(handle, samples.baseAddress, min(samples.count, 30 * 16_000), 16_000, 0, probabilities.baseAddress)
            }
        }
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

private func nativeJSON(_ json: UnsafePointer<CChar>) -> Data {
    return Data(bytes: json, count: strlen(json))
}

internal func validateSpeechVAD(_ file: URL) -> Bool {
    guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return false }
    return data.withUnsafeBytes { buffer in
        telegram_speech_validate_vad(buffer.bindMemory(to: UInt8.self).baseAddress, buffer.count)
    }
}
