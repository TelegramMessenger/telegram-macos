import Foundation

public enum DictationEngineKind: String, Codable, CaseIterable, Sendable {
    case speechTranscriber
    case dictationTranscriber
    case speechRecognizer
    case whisper
    case tinyasr

    public var isApple: Bool {
        self != .whisper && self != .tinyasr
    }

    public var isLive: Bool {
        self != .whisper
    }

    public var title: String {
        switch self {
        case .speechTranscriber:
            return "SpeechTranscriber"
        case .dictationTranscriber:
            return "DictationTranscriber"
        case .speechRecognizer:
            return "SFSpeechRecognizer"
        case .whisper:
            return "Whisper"
        case .tinyasr:
            return "tinyasr"
        }
    }
}

public enum DictationRecognitionError: Error, Equatable, Sendable {
    case noSpeech
    case unavailable(String)
    case permissionUndetermined
    case timedOut
    case failed(String)
    case truncated(String)

    public var message: String {
        switch self {
        case .noSpeech:
            return "Dictator didn't hear any words."//TODOLANG
        case .unavailable(let reason):
            return reason
        case .permissionUndetermined:
            return "Speech Recognition isn't allowed yet."//TODOLANG
        case .timedOut:
            return "Transcribing took too long."//TODOLANG
        case .failed(let reason):
            return reason
        case .truncated:
            return TinyAsrStream.cutShort
        }
    }

    public var localizedMessage: String {
        Self.localizedReason(message)
    }

    public static func localizedReason(_ reason: String) -> String {
        switch reason {
        case "Dictator didn't hear any words.":
            return CoreL10n.tr("dictation.error.noSpeech")
        case "Speech Recognition isn't allowed yet.":
            return CoreL10n.tr("dictation.error.permission")
        case "Transcribing took too long.":
            return CoreL10n.tr("dictation.error.timeout")
        case "Install Whisper and start the agent to use Whisper.":
            return CoreL10n.tr("dictation.error.whisperUnavailable")
        case "This Mac can't transcribe your language.":
            return CoreL10n.tr("dictation.error.appleUnavailable")
        case "Install tinyasr and start the agent to use tinyasr.":
            return CoreL10n.tr("dictation.error.tinyUnavailable")
        case "tinyasr has no model for your language.":
            return CoreL10n.tr("dictation.error.tinyLanguage")
        case "The speech model is still downloading.":
            return CoreL10n.tr("dictation.error.downloading")
        case "The speech model isn't downloaded yet.":
            return CoreL10n.tr("dictation.error.notDownloaded")
        case "Speech Recognition is off. Turn it on in System Settings › Privacy & Security.":
            return CoreL10n.tr("dictation.error.speechOff")
        case "Turn on Dictation in System Settings › Keyboard for transcripts.":
            return CoreL10n.tr("dictation.error.dictationOff")
        case "The microphone stopped.":
            return CoreL10n.tr("dictation.error.microphoneStopped")
        case "The microphone isn't available.":
            return CoreL10n.tr("dictation.error.microphoneUnavailable")
        case "The microphone stopped working. Check that it's connected, then try again.":
            return CoreL10n.tr("dictation.error.microphoneFailed")
        case "tinyasr isn't running in the VM yet.":
            return CoreL10n.tr("dictation.error.tinyNotRunning")
        case "tinyasr gave an answer Dictator doesn't understand.":
            return CoreL10n.tr("dictation.error.tinyAnswer")
        case "The agent isn't running. Start it in Dictator.":
            return CoreL10n.tr("dictation.error.agentNotRunning")
        case "tinyasr stopped listening before the dictation ended.":
            return CoreL10n.tr("dictation.error.tinyTruncated")
        case "tinyasr has no model for this language.":
            return CoreL10n.tr("dictation.error.tinyNoModel")
        case "tinyasr took too long.":
            return CoreL10n.tr("dictation.error.tinyTimeout")
        case "tinyasr stopped taking audio.":
            return CoreL10n.tr("dictation.error.tinyAudio")
        case "The dictation is too long for Whisper.":
            return CoreL10n.tr("dictation.error.whisperLong")
        default:
            return reason
        }
    }

}

public struct DictationTranscriptUpdate: Equatable, Sendable {
    public var committed: String
    public var volatile: String
    public var confidence: Double?
    public var language: String?
    public var decided: Bool

    public init(committed: String = "", volatile: String = "", confidence: Double? = nil, language: String? = nil, decided: Bool = true) {
        self.committed = committed
        self.volatile = volatile
        self.confidence = confidence
        self.language = language
        self.decided = decided
    }

    public var text: String {
        DictationLanguageText.join(committed, volatile)
    }
}

public typealias DictationUpdateHandler = @Sendable (DictationTranscriptUpdate) -> Void

public protocol DictationRecognizer: AnyObject {
    var kind: DictationEngineKind { get }
    var onUpdate: DictationUpdateHandler? { get set }
    var detectedLanguage: String? { get }
    func prepare(locale: Locale) async throws
    func begin()
    func append(_ samples: [Float])
    func finish() async throws -> String
    func cancel() async
}

extension DictationRecognizer {
    public var onUpdate: DictationUpdateHandler? {
        get { nil }
        set {}
    }

    public var detectedLanguage: String? {
        nil
    }
}

public final class DictationUpdateRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var handler: DictationUpdateHandler?

    public init() {
    }

    public var value: DictationUpdateHandler? {
        get { lock.withLock { handler } }
        set { lock.withLock { handler = newValue } }
    }

    public func send(_ update: DictationTranscriptUpdate) {
        value?(update)
    }
}

public enum DictationAudioFormat {
    public static let sampleRate: Double = 16_000
    public static let samplesPerMillisecond = 16

    public static func samples(nanoseconds: UInt64) -> Int {
        Int((Double(nanoseconds) * sampleRate / 1e9).rounded())
    }

    public static func nanoseconds(samples: Int) -> UInt64 {
        UInt64((Double(samples) * 1e9 / sampleRate).rounded())
    }
}

public enum DictationLocalePicker {
    public static let fallbackIdentifier = "en-US"

    public static func pick(preferred: String?, supported: [Locale], equivalent: Locale?, current: Locale = .current) -> Locale? {
        if let preferred, !preferred.isEmpty {
            let wanted = Locale(identifier: preferred).language.maximalIdentifier
            if let match = supported.first(where: { $0.language.maximalIdentifier == wanted }) {
                return match
            }
        }
        let identifiers = supported.map { $0.identifier(.bcp47) }
        if let equivalent, let index = identifiers.firstIndex(of: equivalent.identifier(.bcp47)) {
            return supported[index]
        }
        let language = current.language.languageCode
        let region = current.region
        let sameLanguage = supported.filter { $0.language.languageCode == language }
        if let match = sameLanguage.first(where: { $0.region == region }) ?? sameLanguage.first {
            return match
        }
        return supported.first { $0.identifier(.bcp47) == fallbackIdentifier }
    }
}

public enum DictationEngineReadiness: Equatable, Sendable {
    case ready
    case downloading(Double)
    case needsDownload
    case needsPermission
    case unsupported(String)

    public var isReady: Bool {
        self == .ready
    }
}

public struct DictationEngineOption: Equatable, Sendable {
    public var kind: DictationEngineKind
    public var locale: String?
    public var readiness: DictationEngineReadiness

    public init(kind: DictationEngineKind, locale: String?, readiness: DictationEngineReadiness) {
        self.kind = kind
        self.locale = locale
        self.readiness = readiness
    }
}

public struct DictationEnginePlan: Equatable, Sendable {
    public var choice: DictationEngineChoice
    public var primary: DictationEngineKind?
    public var locale: String?
    public var fallback: DictationEngineKind?
    public var unavailableReason: String?
    public var locales: [String]

    public init(choice: DictationEngineChoice = .automatic, primary: DictationEngineKind? = nil, locale: String? = nil, fallback: DictationEngineKind? = nil, unavailableReason: String? = nil, locales: [String]? = nil) {
        self.choice = choice
        self.primary = primary
        self.locale = locale
        self.fallback = fallback
        self.unavailableReason = unavailableReason
        self.locales = locales ?? locale.map { [$0] } ?? []
    }

    public static func readyLocales(_ apple: [DictationEngineOption], kind: DictationEngineKind) -> [String] {
        var result: [String] = []
        for option in apple where option.kind == kind && option.readiness.isReady {
            guard let locale = option.locale, !result.contains(where: { DictationLanguageText.languageCode(of: $0) == DictationLanguageText.languageCode(of: locale) }) else {
                continue
            }
            result.append(locale)
        }
        return Array(result.prefix(DictationLanguageCandidates.parallel))
    }

    public static let whisperUnavailable = "Install Whisper and start the agent to use Whisper."//TODOLANG
    public static let appleUnavailable = "This Mac can't transcribe your language."//TODOLANG
    public static let tinyUnavailable = "Install tinyasr and start the agent to use tinyasr."//TODOLANG
    public static let tinyLanguageUnavailable = "tinyasr has no model for your language."//TODOLANG
    public static let tinyPreferred = ["ru", "uk"]

    public static func tinyLocales(_ apple: [DictationEngineOption], languages: [String]) -> [String] {
        var result: [String] = []
        for option in apple {
            guard let locale = option.locale else {
                continue
            }
            let code = DictationLanguageText.languageCode(of: locale)
            if languages.contains(code), !result.contains(where: { DictationLanguageText.languageCode(of: $0) == code }) {
                result.append(locale)
            }
        }
        return Array(result.prefix(DictationLanguageCandidates.parallel))
    }

    static func wanted(_ apple: [DictationEngineOption]) -> [String] {
        var result: [String] = []
        for option in apple {
            if let code = option.locale.map(DictationLanguageText.languageCode(of:)), !result.contains(code) {
                result.append(code)
            }
        }
        return result
    }

    public static func choose(_ choice: DictationEngineChoice, apple: [DictationEngineOption], whisperEligible: Bool, tiny: [String]? = nil) -> DictationEnginePlan {
        let ready = apple.first { $0.kind.isApple && $0.readiness.isReady }
        let tinyLocales = tiny.map { Self.tinyLocales(apple, languages: $0) } ?? []
        switch choice {
        case .tinyasr:
            guard tiny != nil else {
                return DictationEnginePlan(choice: choice, unavailableReason: tinyUnavailable)
            }
            guard let first = tinyLocales.first else {
                return DictationEnginePlan(choice: choice, unavailableReason: tinyLanguageUnavailable)
            }
            return DictationEnginePlan(choice: choice, primary: .tinyasr, locale: first, locales: tinyLocales)
        case .whisper:
            return whisperEligible
                ? DictationEnginePlan(choice: choice, primary: .whisper)
                : DictationEnginePlan(choice: choice, unavailableReason: whisperUnavailable)
        case .apple:
            if let ready {
                return DictationEnginePlan(choice: choice, primary: ready.kind, locale: ready.locale, locales: readyLocales(apple, kind: ready.kind))
            }
            return DictationEnginePlan(choice: choice, unavailableReason: reason(apple))
        case .automatic:
            let languages = wanted(apple)
            if let tiny, let first = languages.first, tinyPreferred.contains(first), languages.allSatisfy(tiny.contains), let locale = tinyLocales.first {
                return DictationEnginePlan(choice: choice, primary: .tinyasr, locale: locale, fallback: ready?.kind ?? (whisperEligible ? .whisper : nil), locales: tinyLocales)
            }
            if let ready {
                return DictationEnginePlan(choice: choice, primary: ready.kind, locale: ready.locale, fallback: whisperEligible ? .whisper : nil, locales: readyLocales(apple, kind: ready.kind))
            }
            if whisperEligible {
                return DictationEnginePlan(choice: choice, primary: .whisper, locale: apple.first?.locale)
            }
            return DictationEnginePlan(choice: choice, unavailableReason: reason(apple))
        }
    }

    static func reason(_ apple: [DictationEngineOption]) -> String {
        for option in apple {
            switch option.readiness {
            case .downloading:
                return "The speech model is still downloading."//TODOLANG
            case .needsDownload:
                return "The speech model isn't downloaded yet."//TODOLANG
            case .needsPermission:
                return "Speech Recognition is off. Turn it on in System Settings › Privacy & Security."//TODOLANG
            case .unsupported(let reason):
                return reason
            case .ready:
                continue
            }
        }
        return appleUnavailable
    }
}

public enum DictationFallbackDecision: Equatable, Sendable {
    case accept(String)
    case discard
    case retry(DictationEngineKind)
    case fail(DictationRecognitionError)
}

public enum DictationFallback {
    public static let retryLevel: Float = -40
    public static let retryVoicedSeconds = 0.5

    public static func decide(engine: DictationEngineKind, result: Result<String, DictationRecognitionError>, loudestDBFS: Float, plan: DictationEnginePlan, retried: Bool, voicedSeconds: Double? = nil) -> DictationFallbackDecision {
        let backup = backup(engine: engine, plan: plan, retried: retried)
        switch result {
        case .success(let text):
            let cleaned = DictationText.clean(text)
            if !cleaned.isEmpty {
                return .accept(cleaned)
            }
            return emptyDecision(backup: backup, loudestDBFS: loudestDBFS, voicedSeconds: voicedSeconds, plan: plan)
        case .failure(.noSpeech):
            return emptyDecision(backup: backup, loudestDBFS: loudestDBFS, voicedSeconds: voicedSeconds, plan: plan)
        case .failure(.permissionUndetermined):
            return backup.map { .retry($0) } ?? .fail(.permissionUndetermined)
        case .failure(.truncated(let text)):
            if let backup {
                return .retry(backup)
            }
            let cleaned = DictationText.clean(text)
            return cleaned.isEmpty ? .fail(.truncated(text)) : .accept(cleaned)
        case .failure(let error):
            return backup.map { .retry($0) } ?? .fail(error)
        }
    }

    static func backup(engine: DictationEngineKind, plan: DictationEnginePlan, retried: Bool) -> DictationEngineKind? {
        guard !retried, let fallback = plan.fallback, fallback != engine else {
            return nil
        }
        if engine.isApple {
            return fallback == .whisper ? fallback : nil
        }
        return engine == .tinyasr ? fallback : nil
    }

    static func emptyDecision(backup: DictationEngineKind?, loudestDBFS: Float, voicedSeconds: Double?, plan: DictationEnginePlan) -> DictationFallbackDecision {
        let voiced = voicedSeconds.map { $0 >= retryVoicedSeconds } ?? true
        guard let backup, plan.choice == .automatic, loudestDBFS >= retryLevel, voiced else {
            return .discard
        }
        return .retry(backup)
    }
}
