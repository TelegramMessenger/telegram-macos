import Foundation

public struct DictationSettingsDelta: Equatable, Sendable {
    public var enabled = false
    public var gesture = false
    public var engine = false
    public var microphone = false
    public var session = false
    public var sounds = false
    public var hud = false
    public var hudTurnedOff = false
    public var pasting = false

    public init() {
    }

    public static func between(_ old: DictationSettings, _ new: DictationSettings) -> DictationSettingsDelta {
        var delta = DictationSettingsDelta()
        delta.enabled = old.enabled != new.enabled
        delta.gesture = old.gestureConfiguration != new.gestureConfiguration
        delta.engine = old.engine != new.engine || old.locale != new.locale || old.whisperLanguages != new.whisperLanguages
        delta.microphone = old.microphone != new.microphone || old.avoidBluetoothMicrophone != new.avoidBluetoothMicrophone || old.releaseMicrophoneWhileIdle != new.releaseMicrophoneWhileIdle
        delta.session = DictationSessionOptions(settings: old) != DictationSessionOptions(settings: new)
        delta.sounds = old.sounds != new.sounds || old.soundVolume != new.soundVolume
        delta.hud = old.hudPosition != new.hudPosition || old.hudPlacement != new.hudPlacement || old.processingLook != new.processingLook
        delta.hudTurnedOff = old.hudPosition != .hidden && new.hudPosition == .hidden
        delta.pasting = old.restoreClipboard != new.restoreClipboard || old.copyOnly != new.copyOnly || old.typesAsYouSpeak != new.typesAsYouSpeak || old.cleanUp != new.cleanUp
        return delta
    }

    public var isEmpty: Bool {
        self == DictationSettingsDelta()
    }
}

public struct DictationEngineProbe: Equatable, Sendable {
    public var kind: DictationEngineKind
    public var available: Bool
    public var locale: String?
    public var readiness: DictationEngineReadiness

    public init(kind: DictationEngineKind, available: Bool, locale: String?, readiness: DictationEngineReadiness) {
        self.kind = kind
        self.available = available
        self.locale = locale
        self.readiness = readiness
    }
}

public enum DictationEngineSurvey {
    public static func kinds(osMajor: Int) -> [DictationEngineKind] {
        osMajor >= 26 ? [.dictationTranscriber, .speechTranscriber] : [.speechRecognizer]
    }

    public static func analyzerKind(explicit: String?, dictationSupports: Bool) -> DictationEngineKind {
        guard let explicit, !explicit.isEmpty else {
            return .dictationTranscriber
        }
        return dictationSupports ? .dictationTranscriber : .speechTranscriber
    }

    public static func statusLine(_ plan: DictationEnginePlan, explicit: String?, display: Locale = .current) -> String? {
        guard let primary = plan.primary, primary.isLive, !plan.locales.isEmpty else {
            return nil
        }
        let names = DictationLanguageCandidates.title(plan.locales, in: display)
        if primary == .tinyasr {
            return CoreL10n.tr("dictation.survey.tiny", CoreL10n.argument(names))//TODOLANG
        }
        if explicit?.isEmpty == false {
            return names
        }
        return CoreL10n.tr("dictation.survey.automatic", CoreL10n.argument(names))//TODOLANG
    }

    public static func downloadKey(_ kind: DictationEngineKind, locale: String) -> String {
        "\(kind.rawValue):\(locale)"
    }

    public static func options(_ probes: [DictationEngineProbe], downloads: [String: Double] = [:], probeFailed: Bool = false) -> [DictationEngineOption] {
        probes.map { probe in
            guard probe.available, let locale = probe.locale else {
                return DictationEngineOption(kind: probe.kind, locale: probe.locale, readiness: .unsupported(DictationEnginePlan.appleUnavailable))
            }
            var readiness = probe.readiness
            if readiness != .ready, let progress = downloads[downloadKey(probe.kind, locale: locale)] {
                readiness = .downloading(progress)
            }
            if probe.kind == .speechRecognizer, readiness == .ready, probeFailed {
                readiness = .unsupported(LegacySpeechRecognizer.dictationOff)
            }
            return DictationEngineOption(kind: probe.kind, locale: locale, readiness: readiness)
        }
    }

    public static func downloadCandidate(_ options: [DictationEngineOption]) -> DictationEngineOption? {
        let ready = options.filter { $0.readiness.isReady }
        guard ready.count < DictationLanguageCandidates.parallel, ready.allSatisfy({ $0.kind == .dictationTranscriber }) else {
            return nil
        }
        let readyLanguages = Set(ready.compactMap { $0.locale.map(DictationLanguageText.languageCode(of:)) })
        return options.first { option in
            guard option.kind != .speechRecognizer, let locale = option.locale, !readyLanguages.contains(DictationLanguageText.languageCode(of: locale)), ready.isEmpty || option.kind == .dictationTranscriber else {
                return false
            }
            switch option.readiness {
            case .needsDownload, .downloading:
                return true
            case .ready, .needsPermission, .unsupported:
                return false
            }
        }
    }

    public static func whisperEligible(harness: Bool, installed: Bool, running: Bool) -> Bool {
        harness && installed && running
    }
}

public enum DictationMenuStatus {
    public static func line(readiness: DictationReadiness, settings: DictationSettings, recording: Bool) -> String {
        if recording {
            return CoreL10n.tr("dictationControllerRules.dictation.listening")//TODOLANG
        }
        switch readiness {
        case .off:
            return CoreL10n.tr("dictationControllerRules.dictation.off")//TODOLANG
        case .needsSetup(let items):
            switch items.first {
            case .microphone?:
                return CoreL10n.tr("dictationControllerRules.dictation.needs.microphone.access")//TODOLANG
            case .accessibility?:
                return CoreL10n.tr("dictationControllerRules.dictation.needs.accessibility.access")//TODOLANG
            case .speechRecognition?:
                return CoreL10n.tr("dictationControllerRules.dictation.needs.speech.recognition")//TODOLANG
            case .engine?, nil:
                return CoreL10n.tr("dictationControllerRules.dictation.needs.a.speech.engine")//TODOLANG
            }
        case .degraded(.tapFailure):
            return CoreL10n.tr("dictationControllerRules.dictation.the.shortcut.didn.t.start")//TODOLANG
        case .degraded(.secureInput):
            return CoreL10n.tr("dictationControllerRules.dictation.a.password.field.is.blocking.the.shortcut")//TODOLANG
        case .ready:
            return CoreL10n.tr("dictationControllerRules.dictation.to.talk", CoreL10n.argument(verb(settings.effectiveMode)), CoreL10n.argument(settings.shortcut.display))//TODOLANG
        }
    }

    public static func verb(_ mode: DictationShortcutMode) -> String {
        switch mode {
        case .holdOrDoubleTap, .hold:
            return CoreL10n.tr("dictation.verb.hold")//TODOLANG
        case .tap:
            return CoreL10n.tr("dictation.verb.tap")//TODOLANG
        case .doubleTap:
            return CoreL10n.tr("dictation.verb.doubleTap")//TODOLANG
        }
    }
}

public enum DictationRelaunchDecision: Equatable, Sendable {
    case wait
    case banner
    case ask
    case relaunch
}

public enum DictationRelaunchGate {
    public static let interval: TimeInterval = 120
    public static let confirmation: TimeInterval = 2 * DictationEventTap.healthInterval + 1
    public static let busyRetry: TimeInterval = 2

    public static func decide(failedFor: TimeInterval, busy: Bool, agentRunning: Bool, lastRelaunch: Date?, now: Date, bundled: Bool) -> DictationRelaunchDecision {
        guard bundled, allows(lastRelaunch: lastRelaunch, now: now) else {
            return .banner
        }
        guard failedFor >= confirmation, !busy else {
            return .wait
        }
        return agentRunning ? .ask : .relaunch
    }

    public static func allows(lastRelaunch: Date?, now: Date) -> Bool {
        guard let lastRelaunch else {
            return true
        }
        return now.timeIntervalSince(lastRelaunch) >= interval || now < lastRelaunch
    }

    public static func arguments(pid: Int32, bundlePath: String) -> [String] {
        ["-c", "pid=$1; shift; while kill -0 \"$pid\" 2>/dev/null; do sleep 0.1; done; exec /usr/bin/open \"$@\"", "teleharness-relaunch", String(pid), bundlePath]
    }
}

public enum DictationTryHint: Equatable, Sendable {
    case holdLonger
    case louder
    case failed
    case typing
    case success

    public static func from(_ outcome: DictationSessionOutcome) -> DictationTryHint? {
        switch outcome {
        case .discarded:
            return .holdLonger
        case .silent, .empty:
            return .louder
        case .cancelled:
            return nil
        case .failed:
            return .failed
        case .inserted(let insert):
            switch insert {
            case .pasted, .typed, .copied:
                return .success
            case .skipped, .failed:
                return .failed
            }
        }
    }

    public var text: String {
        switch self {
        case .holdLonger:
            return CoreL10n.tr("dictationControllerRules.hold.the.shortcut.a.little.longer.while.you")//TODOLANG
        case .louder:
            return CoreL10n.tr("dictationControllerRules.dictator.didn.t.hear.any.words.try.again")//TODOLANG
        case .failed:
            return CoreL10n.tr("dictationControllerRules.that.didn.t.work.try.again")//TODOLANG
        case .typing:
            return CoreL10n.tr("dictationControllerRules.typing.what.you.said")//TODOLANG
        case .success:
            return CoreL10n.tr("dictationControllerRules.it.types.wherever.your.cursor.is.in.any")//TODOLANG
        }
    }
}

public struct DictationJournalEntry: Equatable, Sendable {
    public var outcome: DictationSessionOutcome
    public var engine: DictationEngineKind?
    public var held: UInt64?
    public var waited: UInt64?
    public var characters: Int?
    public var language: String?

    public init(outcome: DictationSessionOutcome, engine: DictationEngineKind? = nil, held: UInt64? = nil, waited: UInt64? = nil, characters: Int? = nil, language: String? = nil) {
        self.outcome = outcome
        self.engine = engine
        self.held = held
        self.waited = waited
        self.characters = characters
        self.language = language.map(DictationLanguageText.languageCode(of:))
    }

    public var outcomeName: String {
        switch outcome {
        case .discarded:
            return "discarded"
        case .cancelled:
            return "cancelled"
        case .silent:
            return "silent"
        case .empty:
            return "empty"
        case .failed:
            return "failed"
        case .inserted(let insert):
            switch insert {
            case .pasted:
                return "pasted"
            case .typed:
                return "typed"
            case .copied:
                return "copied"
            case .skipped:
                return "skipped"
            case .failed:
                return "paste-failed"
            }
        }
    }

    public var line: String {
        var parts = ["dictation", outcomeName]
        if let engine {
            parts.append("engine=\(engine.title)")
        }
        if let held {
            parts.append("held=\(Self.seconds(held))")
        }
        if let waited {
            parts.append("waited=\(Self.seconds(waited))")
        }
        if let characters {
            parts.append("chars=\(characters)")
        }
        if let language, !language.isEmpty {
            parts.append("lang=\(language)")
        }
        switch outcome {
        case .failed(let reason), .inserted(.failed(let reason)), .inserted(.skipped(let reason)):
            parts.append("reason=\"\(reason)\"")
        default:
            break
        }
        return parts.joined(separator: " ")
    }

    static func seconds(_ nanoseconds: UInt64) -> String {
        String(format: "%.2fs", Double(nanoseconds) / Double(DictationClock.second))
    }
}
