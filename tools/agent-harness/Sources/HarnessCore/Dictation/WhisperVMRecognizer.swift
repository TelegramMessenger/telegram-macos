import Foundation

public final class WhisperVMRecognizer: DictationRecognizer, @unchecked Sendable {
    public typealias Transcribe = (Data, [String], TimeInterval) -> Result<HarnessTranscript, HarnessFailure>

    public static let maximumBytes = 25 * 1024 * 1024
    public static let minimumTimeout: TimeInterval = 20

    public let kind = DictationEngineKind.whisper
    public let languages: [String]
    private let transcribe: Transcribe
    private let lock = NSLock()
    private var samples: [Float] = []
    private var cancelled = false
    private var preferred: String?

    public init(languages: [String], transcribe: @escaping Transcribe) {
        self.languages = languages
        self.transcribe = transcribe
    }

    public static func languages(locale: String?, extra: [String]) -> [String] {
        var result: [String] = []
        for code in [locale.flatMap { Locale(identifier: $0).language.languageCode?.identifier }].compactMap({ $0 }) + extra where !code.isEmpty && !result.contains(code) {
            result.append(code)
        }
        return result
    }

    public static func timeout(samples: Int) -> TimeInterval {
        max(minimumTimeout, 0.5 * Double(samples) / DictationAudioFormat.sampleRate)
    }

    public func prepare(locale: Locale) async throws {
        let code = locale.language.languageCode?.identifier
        lock.withLock { preferred = code }
    }

    public func begin() {
        lock.withLock {
            samples = []
            cancelled = false
        }
    }

    public func append(_ samples: [Float]) {
        lock.withLock {
            self.samples += samples
        }
    }

    public func finish() async throws -> String {
        let clip = lock.withLock { samples }
        let wav = DictationClip.wav(clip)
        guard wav.count <= Self.maximumBytes else {
            throw DictationRecognitionError.failed("The dictation is too long for Whisper.")//TODOLANG
        }
        let languages = lock.withLock { () -> [String] in
            guard let preferred, !preferred.isEmpty else { return self.languages }
            return [preferred] + self.languages.filter { $0 != preferred }
        }
        let transcribe = transcribe
        let timeout = Self.timeout(samples: clip.count)
        let result = await Task.detached(priority: .userInitiated) {
            transcribe(wav, languages, timeout)
        }.value
        if lock.withLock({ cancelled }) {
            throw CancellationError()
        }
        switch result {
        case .success(let transcript):
            return DictationText.clean(transcript.text)
        case .failure(let failure):
            throw DictationRecognitionError.failed(failure.message)
        }
    }

    public func cancel() async {
        lock.withLock {
            cancelled = true
            samples = []
        }
    }
}
