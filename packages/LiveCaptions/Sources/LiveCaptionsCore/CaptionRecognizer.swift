import Foundation
import LiveCaptions
import TinyASR

public enum CaptionRecognizerError: Error, Equatable {
    case loadFailed(String)
}

public final class CaptionModels: @unchecked Sendable {
    let handle: OpaquePointer
    public let languages: [String]
    public let chunkMs: Int

    public init(recognizer: Data, voiceDetector: Data, threads: Int) throws {
        var reason = [CChar](repeating: 0, count: 256)
        let loaded: OpaquePointer? = recognizer.withUnsafeBytes { asr in
            voiceDetector.withUnsafeBytes { vad in
                tinyasr_load(asr.bindMemory(to: UInt8.self).baseAddress, asr.count, vad.bindMemory(to: UInt8.self).baseAddress, vad.count, &reason, reason.count)
            }
        }
        guard let loaded else {
            throw CaptionRecognizerError.loadFailed(String(cString: reason))
        }
        self.handle = loaded
        tinyasr_use_dispatch(loaded, UInt32(max(1, threads)))
        self.languages = (0 ..< tinyasr_lang_count(loaded)).compactMap { index in
            tinyasr_lang(loaded, index).map { String(cString: $0) }
        }
        self.chunkMs = Int(tinyasr_chunk_ms(loaded))
    }

    deinit {
        tinyasr_free(handle)
    }

    public static var libraryVersion: Int {
        return Int(tinyasr_version())
    }
}

private func captionClock() -> Double {
    return ProcessInfo.processInfo.systemUptime
}

public final class CaptionSession {
    public static let sampleRate = 16_000
    public static let leadInSamples = 3_200

    private let models: CaptionModels
    private let handle: OpaquePointer

    public init?(models: CaptionModels, languages: [String], startLanguage: String? = nil, beam: Int = 0) {
        let joined = languages.filter { models.languages.contains($0) }.joined(separator: ",")
        guard let opened = tinyasr_session_new(models.handle, joined, startLanguage, captionClock, UInt32(max(0, beam))) else {
            return nil
        }
        self.models = models
        self.handle = opened
        let silence = [Float](repeating: 0, count: CaptionSession.leadInSamples)
        _ = silence.withUnsafeBufferPointer { tinyasr_session_push(opened, $0.baseAddress, $0.count) }
    }

    deinit {
        tinyasr_session_free(handle)
    }

    public var language: String? {
        return tinyasr_session_lang(handle).map { String(cString: $0) }
    }

    public func push(_ samples: UnsafeBufferPointer<Float>) -> [CaptionEvent] {
        return CaptionEvent.decodeList(pushRaw(samples))
    }

    public func pushRaw(_ samples: UnsafeBufferPointer<Float>) -> Data {
        guard samples.count > 0 else {
            return Data()
        }
        return CaptionSession.raw(tinyasr_session_push(handle, samples.baseAddress, samples.count))
    }

    public func finishRaw() -> Data {
        return CaptionSession.raw(tinyasr_session_finish(handle))
    }

    public func push(_ samples: [Float]) -> [CaptionEvent] {
        return samples.withUnsafeBufferPointer { push($0) }
    }

    public func finish() -> [CaptionEvent] {
        return CaptionEvent.decodeList(finishRaw())
    }

    private static func raw(_ json: UnsafePointer<CChar>?) -> Data {
        guard let json else {
            return Data()
        }
        let length = strlen(json)
        guard length > 2 else {
            return Data()
        }
        return Data(bytes: json, count: length)
    }
}
