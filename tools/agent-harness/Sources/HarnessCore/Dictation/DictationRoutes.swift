import AVFoundation
import Foundation

public enum DictationRoute: Equatable, Sendable {
    case status
    case diagnostics(Bool)
    case start
    case stop
    case cancel
    case press(down: Bool)
    case feed(path: String)
    case snapshot(path: String)
    case clip(path: String)
    case key(action: String, key: String?)
    case fly(words: [String], from: [Double], to: [Double], intensity: Double, speed: Double)
    case caret
    case duck(DictationDuckReport)
    case duckCues(after: Int, wait: Double)

    public static let prefix = "/v1/dictation"

    public static func handles(_ path: String) -> Bool {
        path == prefix || path.hasPrefix(prefix + "/")
    }

    public static func parse(method: String, path: String, body: Data, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Result<DictationRoute, DictationRouteError> {
        let object: [String: Any]
        if body.isEmpty || body.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) {
            object = [:]
        } else if let parsed = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] {
            object = parsed
        } else {
            return .failure(DictationRouteError(status: 400, message: "expected a json object"))
        }
        switch (method, path) {
        case ("GET", prefix + "/status"):
            return .success(.status)
        case ("POST", prefix + "/diagnostics"):
            guard let on = object["on"] as? Bool else {
                return .failure(DictationRouteError(status: 400, message: "expected {\"on\": true|false}"))
            }
            return .success(.diagnostics(on))
        case ("POST", prefix + "/start"):
            return .success(.start)
        case ("POST", prefix + "/stop"):
            return .success(.stop)
        case ("POST", prefix + "/cancel"):
            return .success(.cancel)
        case ("POST", prefix + "/press"):
            switch object["action"] as? String {
            case "down":
                return .success(.press(down: true))
            case "up":
                return .success(.press(down: false))
            default:
                return .failure(DictationRouteError(status: 400, message: "expected {\"action\": \"down\"|\"up\"}"))
            }
        case ("POST", prefix + "/feed"):
            guard let path = object["path"] as? String, !path.isEmpty else {
                return .failure(DictationRouteError(status: 400, message: "expected {\"path\": \"/path/to/audio\"}"))
            }
            return .success(.feed(path: (path as NSString).expandingTildeInPath))
        case ("GET", prefix + "/caret"):
            return .success(.caret)
        case ("POST", prefix + "/duck"):
            guard let report = DictationDuckReport.parse(object, now: now) else {
                return .failure(DictationRouteError(status: 400, message: "expected {\"pid\": 1, \"shown\": true, \"open\": false, \"mouth\": [x, y], \"screen\": [x, y, width, height]}"))
            }
            return .success(.duck(report))
        case ("POST", prefix + "/duck/cues"):
            guard let after = (object["after"] as? NSNumber)?.intValue else {
                return .failure(DictationRouteError(status: 400, message: "expected {\"after\": -1, \"wait\": 20}"))
            }
            return .success(.duckCues(after: after, wait: min(max((object["wait"] as? NSNumber)?.doubleValue ?? 0, 0), DictationDuckBoard.longestWait)))
        case ("POST", prefix + "/fly"):
            if let words = object["words"] as? [String], words.isEmpty {
                return .success(.fly(words: [], from: [], to: [], intensity: 0, speed: min(max(object["speed"] as? Double ?? 1, 0.05), 1)))
            }
            guard let words = object["words"] as? [String], !words.isEmpty, let from = object["from"] as? [Double], from.count == 2, let to = object["to"] as? [Double], to.count == 3 else {
                return .failure(DictationRouteError(status: 400, message: "expected {\"words\": [\"a\"], \"from\": [x, y], \"to\": [x, y, height], \"intensity\": 0.5}"))
            }
            return .success(.fly(words: words, from: from, to: to, intensity: object["intensity"] as? Double ?? 0.5, speed: min(max(object["speed"] as? Double ?? 1, 0.05), 1)))
        case ("POST", prefix + "/key"):
            guard let action = object["action"] as? String, ["down", "up", "chord", "arrow"].contains(action) else {
                return .failure(DictationRouteError(status: 400, message: "expected {\"action\": \"down\"|\"up\"|\"chord\"|\"arrow\", \"key\": \"left\"}"))
            }
            return .success(.key(action: action, key: object["key"] as? String))
        case ("POST", prefix + "/clip"):
            guard let path = object["path"] as? String, !path.isEmpty else {
                return .failure(DictationRouteError(status: 400, message: "expected {\"path\": \"/path/to/clip.wav\"}"))
            }
            return .success(.clip(path: (path as NSString).expandingTildeInPath))
        case ("POST", prefix + "/snapshot"):
            guard let path = object["path"] as? String, !path.isEmpty else {
                return .failure(DictationRouteError(status: 400, message: "expected {\"path\": \"/path/to/image.png\"}"))
            }
            return .success(.snapshot(path: (path as NSString).expandingTildeInPath))
        default:
            return .failure(DictationRouteError(status: 404, message: "no such dictation route"))
        }
    }
}

public struct DictationRouteError: Error, Equatable, Sendable {
    public var status: Int
    public var message: String

    public init(status: Int, message: String) {
        self.status = status
        self.message = message
    }

    public var json: [String: Any] {
        ["error": message]
    }
}

public final class DictationRouteHook: @unchecked Sendable {
    private let lock = NSLock()
    private var handlerValue: ((DictationRoute) -> (Int, [String: Any])?)?

    public init() {
    }

    public var handler: ((DictationRoute) -> (Int, [String: Any])?)? {
        get { lock.withLock { handlerValue } }
        set { lock.withLock { handlerValue = newValue } }
    }

    public func respond(method: String, path: String, body: Data) -> (Int, [String: Any]) {
        let parsed = DictationRoute.parse(method: method, path: path, body: body)
        switch parsed {
        case .success(.duck(let report)):
            DictationDuckBoard.shared.record(report)
            return (200, ["ok": true])
        case .success(.duckCues(let after, let wait)):
            let (sequence, cues) = DictationDuckBoard.shared.cues(after: after, wait: wait)
            return (200, ["sequence": sequence, "cues": cues.map(\.json)])
        case .failure(let error) where method == "POST" && path.hasPrefix(DictationRoute.prefix + "/duck"):
            return (error.status, error.json)
        default:
            break
        }
        guard let handler else {
            return (404, ["error": "dictation is not available"])
        }
        switch parsed {
        case .success(let route):
            return handler(route) ?? (404, ["error": "dictation is not available"])
        case .failure(let error):
            return (error.status, error.json)
        }
    }
}

public final class DictationDiagnostics: @unchecked Sendable {
    public static let lifetime: TimeInterval = 30 * 60

    private let lock = NSLock()
    private let now: () -> Date
    private var until: Date?
    private var transcriptValue: String?
    private var clipValue: [Float]?

    public init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    public var isOn: Bool {
        lock.withLock { activeLocked() }
    }

    public var expiresAt: Date? {
        lock.withLock { activeLocked() ? until : nil }
    }

    @discardableResult
    public func set(_ on: Bool) -> Date? {
        lock.withLock {
            transcriptValue = nil
            clipValue = nil
            until = on ? now().addingTimeInterval(Self.lifetime) : nil
            return until
        }
    }

    public func note(transcript: String) {
        lock.withLock {
            if activeLocked() {
                transcriptValue = transcript
            }
        }
    }

    public var transcript: String? {
        lock.withLock { activeLocked() ? transcriptValue : nil }
    }

    public func note(clip: [Float]) {
        lock.withLock {
            if activeLocked() {
                clipValue = clip
            }
        }
    }

    public var clip: [Float]? {
        lock.withLock { activeLocked() ? clipValue : nil }
    }

    private func activeLocked() -> Bool {
        guard let until else {
            return false
        }
        if now() < until {
            return true
        }
        self.until = nil
        transcriptValue = nil
        clipValue = nil
        return false
    }
}

public enum DictationPressInputs {
    public static func inputs(for binding: ShortcutBinding, down: Bool) -> [DictationInput] {
        let flags = modifierFlags(binding.modifiers)
        guard let code = binding.keyCode else {
            return [.flags(down ? flags : 0)]
        }
        if down {
            return (flags == 0 ? [] : [.flags(flags)]) + [.key(code: code, down: true, flags: flags)]
        }
        return [.key(code: code, down: false, flags: flags)] + (flags == 0 ? [] : [.flags(0)])
    }

    public static func modifierFlags(_ modifiers: ShortcutModifiers) -> UInt64 {
        var flags: UInt64 = 0
        func add(_ side: ModifierSide?, _ general: UInt64, _ left: UInt64, _ right: UInt64) {
            switch side {
            case nil:
                return
            case .left?, .either?:
                flags |= general | left
            case .right?:
                flags |= general | right
            case .both?:
                flags |= general | left | right
            }
        }
        add(modifiers.control, ShortcutFlags.control, ShortcutFlags.leftControl, ShortcutFlags.rightControl)
        add(modifiers.option, ShortcutFlags.option, ShortcutFlags.leftOption, ShortcutFlags.rightOption)
        add(modifiers.shift, ShortcutFlags.shift, ShortcutFlags.leftShift, ShortcutFlags.rightShift)
        add(modifiers.command, ShortcutFlags.command, ShortcutFlags.leftCommand, ShortcutFlags.rightCommand)
        if modifiers.fn {
            flags |= ShortcutFlags.function
        }
        return flags
    }
}

public struct DictationStatusReport: Equatable, Sendable {
    public var enabled = false
    public var readiness = "off"
    public var onboardingStep = ""
    public var tapsLive = false
    public var microphone = DictationMicrophoneStats()
    public var engine: String?
    public var fallback: String?
    public var locales: [String] = []
    public var lastLanguage: String?
    public var lastOutcome: String?
    public var lastReason: String?
    public var lastCharacters: Int?
    public var sessions = 0
    public var sessionPhase = "idle"
    public var diagnostics = false
    public var hudFramesDrawn = 0
    public var hudFramesSkipped = 0
    public var hudInFlight = 0
    public var hudReveals = 0
    public var menuRecordings = 0

    public init() {
    }

    public func json(transcript: String?) -> [String: Any] {
        func value<T>(_ optional: T?) -> Any {
            optional.map { $0 as Any } ?? NSNull()
        }
        var json: [String: Any] = [
            "enabled": enabled,
            "readiness": readiness,
            "onboardingStep": onboardingStep,
            "tapsLive": tapsLive,
            "hudFramesDrawn": hudFramesDrawn,
            "hudFramesSkipped": hudFramesSkipped,
            "hudInFlight": hudInFlight,
            "hudReveals": hudReveals,
            "menuRecordings": menuRecordings,
            "micRunning": microphone.running,
            "micDevice": value(microphone.device),
            "micFormat": value(microphone.format),
            "micStarts": microphone.starts,
            "micRestarts": microphone.restarts,
            "micRebuilds": microphone.rebuilds,
            "micGaps": microphone.gaps,
            "configChanges": microphone.configChanges,
            "engine": value(engine),
            "fallback": value(fallback),
            "locales": locales,
            "lastLanguage": value(lastLanguage),
            "lastOutcome": value(lastOutcome),
            "lastReason": value(lastReason),
            "lastCharacters": value(lastCharacters),
            "sessions": sessions,
            "sessionPhase": sessionPhase,
            "diagnostics": diagnostics
        ]
        if diagnostics {
            json["lastTranscript"] = value(transcript)
        }
        return json
    }

    public static func readinessName(_ readiness: DictationReadiness) -> String {
        switch readiness {
        case .off:
            return "off"
        case .ready:
            return "ready"
        case .needsSetup(let items):
            return "needsSetup:" + items.map(\.rawValue).joined(separator: ",")
        case .degraded(let degradation):
            return "degraded:\(degradation)"
        }
    }

    public static func phase(_ machine: DictationSessionMachine) -> String {
        if let capture = machine.capture {
            switch capture.phase {
            case .armed:
                return "armed"
            case .recording:
                return "recording"
            case .finishing:
                return "finishing"
            }
        }
        if machine.jobs.contains(where: { $0.phase == .inserting }) {
            return "inserting"
        }
        return machine.jobs.isEmpty ? "idle" : "transcribing"
    }

    public static func reason(_ outcome: DictationSessionOutcome) -> String? {
        switch outcome {
        case .failed(let reason), .inserted(.failed(let reason)), .inserted(.skipped(let reason)):
            return reason
        default:
            return nil
        }
    }
}

public enum DictationFeedPlan {
    public static let chunk = 1_600
    public static let preRoll = 500 * DictationClock.millisecond
    public static let trailing = 400 * DictationClock.millisecond
    public static let maximumDuration = 60 * DictationClock.second

    public static func chunks(_ samples: [Float]) -> [[Float]] {
        stride(from: 0, to: samples.count, by: chunk).map { Array(samples[$0..<min($0 + chunk, samples.count)]) }
    }

    public static func silence(_ duration: UInt64) -> [[Float]] {
        chunks([Float](repeating: 0, count: DictationAudioFormat.samples(nanoseconds: duration)))
    }

    public static func decode(path: String) -> Result<[Float], DictationRouteError> {
        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
        } catch {
            return .failure(DictationRouteError(status: 422, message: "can't read the audio file: \(error.localizedDescription)"))
        }
        let format = file.processingFormat
        guard format.sampleRate > 0, file.length > 0 else {
            return .failure(DictationRouteError(status: 422, message: "the audio file is empty"))
        }
        guard Double(file.length) / format.sampleRate <= Double(maximumDuration / DictationClock.second) else {
            return .failure(DictationRouteError(status: 413, message: "the audio file is longer than 60 s"))
        }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)), let resampler = DictationResampler(input: format) else {
            return .failure(DictationRouteError(status: 422, message: "the audio format isn't supported"))
        }
        do {
            try file.read(into: buffer)
        } catch {
            return .failure(DictationRouteError(status: 422, message: "can't read the audio file: \(error.localizedDescription)"))
        }
        let samples = resampler.convert(buffer)
        guard !samples.isEmpty else {
            return .failure(DictationRouteError(status: 422, message: "the audio file has no samples"))
        }
        return .success(samples)
    }
}
