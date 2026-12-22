import Foundation
import LiveCaptionsStreams
import TinyASR

public final class CaptionModels: CaptionStreamModels, @unchecked Sendable {
    let handle: OpaquePointer
    public let languages: [String]

    public init(recognizer: [UInt8], voiceDetector: [UInt8], threads: Int) throws {
        var reason = [CChar](repeating: 0, count: 256)
        let loaded = tinyasr_load(recognizer, recognizer.count, voiceDetector, voiceDetector.count, &reason, reason.count)
        guard let loaded else {
            throw CaptionRecognizerError.loadFailed(String(cString: reason))
        }
        self.handle = loaded
        tinyasr_use_dispatch(loaded, UInt32(max(1, threads)))
        self.languages = (0 ..< tinyasr_lang_count(loaded)).compactMap { index in
            tinyasr_lang(loaded, index).map { String(cString: $0) }
        }
    }

    deinit {
        tinyasr_free(handle)
    }

    public func openDecoder(languages: [String]) -> CaptionStreamDecoder? {
        return CaptionSession(models: self, languages: languages)
    }
}

private func captionClock() -> Double {
    return ProcessInfo.processInfo.systemUptime
}

public final class CaptionSession: CaptionStreamDecoder {
    public static let leadInSamples = 3_200

    private let models: CaptionModels
    private let handle: OpaquePointer

    public init?(models: CaptionModels, languages: [String], startLanguage: String? = nil, beam: Int = 0) {
        let joined = languages.filter { models.languages.contains($0) }.joined(separator: ",")
        guard let opened = tinyasr_session_new(models.handle, joined, startLanguage, captionClock, UInt32(max(0, beam)), 0) else {
            return nil
        }
        self.models = models
        self.handle = opened
        let silence = [Float](repeating: 0, count: CaptionSession.leadInSamples)
        _ = tinyasr_session_push(opened, silence, silence.count)
    }

    deinit {
        tinyasr_session_free(handle)
    }

    public func pushRaw(_ samples: [Float]) -> Data {
        guard !samples.isEmpty else {
            return Data()
        }
        return CaptionSession.raw(tinyasr_session_push(handle, samples, samples.count).map { String(cString: $0) })
    }

    public func finishRaw() -> Data {
        return CaptionSession.raw(tinyasr_session_finish(handle).map { String(cString: $0) })
    }

    private static func raw(_ json: String?) -> Data {
        guard let json, json.utf8.count > 2 else {
            return Data()
        }
        return Data(json.utf8)
    }
}
