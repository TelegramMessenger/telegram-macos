import ApplicationServices
import AVFoundation
import Foundation
import Speech

extension DictationPermissionState {
    public static func microphone(_ status: AVAuthorizationStatus) -> DictationPermissionState {
        switch status {
        case .authorized:
            return .ready
        case .notDetermined:
            return .needsRequest
        case .denied, .restricted:
            return .needsSettings
        @unknown default:
            return .needsSettings
        }
    }

    public static func speech(_ status: SFSpeechRecognizerAuthorizationStatus) -> DictationPermissionState {
        switch status {
        case .authorized:
            return .ready
        case .notDetermined:
            return .needsRequest
        case .denied, .restricted:
            return .needsSettings
        @unknown default:
            return .needsSettings
        }
    }

    public static func accessibility(trusted: Bool, postEventPreflight: Bool) -> DictationPermissionState {
        trusted || postEventPreflight ? .ready : .needsSettings
    }
}

public enum DictationEngineStatus: Equatable, Sendable {
    case ready
    case downloading(Double)
    case unsupported(String)
    case whisperOnly

    public var usable: Bool {
        switch self {
        case .ready, .whisperOnly:
            return true
        case .downloading, .unsupported:
            return false
        }
    }

    public static func from(_ plan: DictationEnginePlan, apple: [DictationEngineOption]) -> DictationEngineStatus {
        switch plan.primary {
        case .whisper?:
            return .whisperOnly
        case .some:
            return .ready
        case nil:
            if let downloading = apple.lazy.compactMap({ option -> Double? in
                if case .downloading(let fraction) = option.readiness {
                    return fraction
                }
                return nil
            }).first {
                return .downloading(downloading)
            }
            return .unsupported(plan.unavailableReason ?? DictationEnginePlan.appleUnavailable)
        }
    }
}

public enum DictationSetupItem: String, Equatable, Sendable {
    case microphone
    case accessibility
    case speechRecognition
    case engine
}

public enum DictationDegradation: Equatable, Sendable {
    case secureInput
    case tapFailure

    public var message: String {
        switch self {
        case .secureInput:
            return CoreL10n.tr("dictationSetup.a.password.field.is.blocking.the.dictation.shortcut")//TODOLANG
        case .tapFailure:
            return CoreL10n.tr("dictationSetup.dictator.s.shortcut.didn.t.start")//TODOLANG
        }
    }
}

public enum DictationReadiness: Equatable, Sendable {
    case off
    case needsSetup([DictationSetupItem])
    case ready
    case degraded(DictationDegradation)

    public var tapsAllowed: Bool {
        switch self {
        case .ready, .degraded:
            return true
        case .off, .needsSetup:
            return false
        }
    }

    public var statusLine: String {
        switch self {
        case .off:
            return CoreL10n.tr("dictationControllerRules.dictation.off")//TODOLANG
        case .needsSetup(let items) where items.first == .microphone:
            return CoreL10n.tr("dictationControllerRules.dictation.needs.microphone.access")//TODOLANG
        case .needsSetup(let items) where items.first == .accessibility:
            return CoreL10n.tr("dictationControllerRules.dictation.needs.accessibility.access")//TODOLANG
        case .needsSetup:
            return CoreL10n.tr("dictationSetup.dictation.needs.setup")//TODOLANG
        case .ready, .degraded:
            return CoreL10n.tr("dictationSetup.dictation.hold.to.talk")//TODOLANG
        }
    }
}

public struct DictationSetupSnapshot: Equatable, Sendable {
    public var microphone: DictationPermissionState
    public var accessibility: DictationPermissionState
    public var speechRecognition: DictationPermissionState?
    public var engine: DictationEngineStatus

    public init(microphone: DictationPermissionState, accessibility: DictationPermissionState, speechRecognition: DictationPermissionState?, engine: DictationEngineStatus) {
        self.microphone = microphone
        self.accessibility = accessibility
        self.speechRecognition = speechRecognition
        self.engine = engine
    }

    public var missing: [DictationSetupItem] {
        var items: [DictationSetupItem] = []
        if microphone != .ready {
            items.append(.microphone)
        }
        if accessibility != .ready {
            items.append(.accessibility)
        }
        if !engine.usable {
            if let speechRecognition, speechRecognition != .ready {
                items.append(.speechRecognition)
            }
            items.append(.engine)
        }
        return items
    }

    public var isReady: Bool {
        missing.isEmpty
    }

    public func readiness(enabled: Bool, tapsLive: Bool, tapFailure: Bool, secureInput: Bool) -> DictationReadiness {
        guard enabled else {
            return .off
        }
        let missing = missing
        guard missing.isEmpty else {
            return .needsSetup(missing)
        }
        if tapFailure || !tapsLive {
            return .degraded(.tapFailure)
        }
        if secureInput {
            return .degraded(.secureInput)
        }
        return .ready
    }
}

public struct DictationSetup {
    public var microphone: () -> AVAuthorizationStatus
    public var accessibilityTrusted: () -> Bool
    public var postEventPreflight: () -> Bool
    public var speechRecognition: () -> SFSpeechRecognizerAuthorizationStatus
    public var usesSpeechRecognizer: () -> Bool

    public init(microphone: @escaping () -> AVAuthorizationStatus, accessibilityTrusted: @escaping () -> Bool, postEventPreflight: @escaping () -> Bool, speechRecognition: @escaping () -> SFSpeechRecognizerAuthorizationStatus, usesSpeechRecognizer: @escaping () -> Bool) {
        self.microphone = microphone
        self.accessibilityTrusted = accessibilityTrusted
        self.postEventPreflight = postEventPreflight
        self.speechRecognition = speechRecognition
        self.usesSpeechRecognizer = usesSpeechRecognizer
    }

    public static func live(usesSpeechRecognizer: @escaping () -> Bool) -> DictationSetup {
        DictationSetup(
            microphone: { AVCaptureDevice.authorizationStatus(for: .audio) },
            accessibilityTrusted: { AXIsProcessTrusted() },
            postEventPreflight: { CGPreflightPostEventAccess() },
            speechRecognition: { SFSpeechRecognizer.authorizationStatus() },
            usesSpeechRecognizer: usesSpeechRecognizer
        )
    }

    public func snapshot(engine: DictationEngineStatus) -> DictationSetupSnapshot {
        DictationSetupSnapshot(
            microphone: .microphone(microphone()),
            accessibility: .accessibility(trusted: accessibilityTrusted(), postEventPreflight: postEventPreflight()),
            speechRecognition: usesSpeechRecognizer() ? .speech(speechRecognition()) : nil,
            engine: engine
        )
    }
}
