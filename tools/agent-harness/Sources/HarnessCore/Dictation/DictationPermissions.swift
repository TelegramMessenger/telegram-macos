import Foundation

public enum DictationPermissionState: String, Equatable, Sendable {
    case ready
    case needsRequest
    case needsSettings
    case needsRestart

    public var grantable: Bool {
        self == .needsRequest || self == .needsSettings
    }
}

public enum DictationPermissionKind: String, CaseIterable, Sendable {
    case microphone
    case accessibility
    case speechRecognition
}

public struct DictationPermissionStatus: Equatable, Sendable {
    public var microphone: DictationPermissionState
    public var accessibility: DictationPermissionState
    public var speechRecognition: DictationPermissionState?

    public init(microphone: DictationPermissionState, accessibility: DictationPermissionState, speechRecognition: DictationPermissionState? = nil) {
        self.microphone = microphone
        self.accessibility = accessibility
        self.speechRecognition = speechRecognition
    }

    public var missing: [DictationPermissionKind] {
        var kinds: [DictationPermissionKind] = []
        if microphone != .ready { kinds.append(.microphone) }
        if accessibility != .ready { kinds.append(.accessibility) }
        if let speechRecognition, speechRecognition != .ready { kinds.append(.speechRecognition) }
        return kinds
    }

    public func ready(engineReady: Bool) -> Bool {
        microphone == .ready && accessibility == .ready && engineReady
    }
}

public enum DictationPermissions {
    public static let microphoneSettingsURL = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Microphone"
    public static let accessibilitySettingsURL = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility"
    public static let speechSettingsURL = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_SpeechRecognition"
    public static let tccutil = "/usr/bin/tccutil"
    public static let staleReturnDelay: TimeInterval = 2
    public static let staleSideBySideDelay: TimeInterval = 6

    public static func microphone(authorizationStatus: Int) -> DictationPermissionState {
        switch authorizationStatus {
        case 0:
            return .needsRequest
        case 3:
            return .ready
        default:
            return .needsSettings
        }
    }

    public static func speechRecognition(authorizationStatus: Int) -> DictationPermissionState {
        microphone(authorizationStatus: authorizationStatus)
    }

    public static func accessibility(trusted: Bool, postEventPreflight: Bool) -> DictationPermissionState {
        trusted || postEventPreflight ? .ready : .needsSettings
    }

    public static func settingsURL(_ kind: DictationPermissionKind) -> String {
        switch kind {
        case .microphone:
            return microphoneSettingsURL
        case .accessibility:
            return accessibilitySettingsURL
        case .speechRecognition:
            return speechSettingsURL
        }
    }

    public static func legacySettingsURL(_ kind: DictationPermissionKind) -> String {
        switch kind {
        case .microphone:
            return "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        case .accessibility:
            return "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case .speechRecognition:
            return "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition"
        }
    }

    public static func listName(_ kind: DictationPermissionKind, osMajor: Int) -> String {
        switch kind {
        case .accessibility:
            return osMajor >= 27 ? CoreL10n.tr("dictationPermissions.device.control.and.data.access") : CoreL10n.tr("dictationPermissions.accessibility")//TODOLANG
        case .microphone:
            return CoreL10n.tr("dictationPermissions.microphone")//TODOLANG
        case .speechRecognition:
            return CoreL10n.tr("dictationPermissions.speech.recognition")//TODOLANG
        }
    }

    public static func draggable(_ kind: DictationPermissionKind) -> Bool {
        kind == .accessibility
    }

    public static func guideText(_ kind: DictationPermissionKind, appName: String, osMajor: Int) -> String {
        let list = listName(kind, osMajor: osMajor)
        if draggable(kind) {
            return CoreL10n.tr("dictationPermissions.drag.into.the.list.above", CoreL10n.argument(appName), CoreL10n.argument(list))//TODOLANG
        }
        return CoreL10n.tr("dictationPermissions.switch.on.in.the.list.above", CoreL10n.argument(appName), CoreL10n.argument(list))//TODOLANG
    }

    public static func tccutilArguments(bundleIdentifier: String) -> [String] {
        ["reset", "Accessibility", bundleIdentifier]
    }

    public static func staleAtLaunch(savedRequirement: String?, currentRequirement: String?, trusted: Bool) -> Bool {
        guard !trusted, let savedRequirement, let currentRequirement else {
            return false
        }
        return savedRequirement != currentRequirement
    }
}

public enum DictationTCCResetOutcome: Equatable, Sendable {
    case cleared
    case nothingToClear
    case failed

    public static func classify(code: Int32?, stderr: String) -> DictationTCCResetOutcome {
        if code == 0 {
            return .cleared
        }
        if code == 64 || stderr.contains("-10814") || stderr.contains("No such bundle identifier") {
            return .nothingToClear
        }
        return .failed
    }
}

public struct DictationSettingsFocus: Equatable, Sendable {
    public var settingsOpen: Bool
    public var settingsFrontmost: Bool
    public var teleharnessActive: Bool

    public init(settingsOpen: Bool = false, settingsFrontmost: Bool = false, teleharnessActive: Bool = false) {
        self.settingsOpen = settingsOpen
        self.settingsFrontmost = settingsFrontmost
        self.teleharnessActive = teleharnessActive
    }
}

public struct DictationStalePermissionTracker: Equatable, Sendable {
    private var askedAt: TimeInterval?
    private var sawSettings = false
    private var returnedAt: TimeInterval?
    private var stale = false

    public init() {
    }

    public var isWaiting: Bool {
        askedAt != nil
    }

    public mutating func noteAsked(at now: TimeInterval) {
        askedAt = now
        sawSettings = false
        returnedAt = nil
        stale = false
    }

    public mutating func markStale(at now: TimeInterval) {
        if askedAt == nil {
            askedAt = now
        }
        stale = true
    }

    public mutating func clear() {
        self = DictationStalePermissionTracker()
    }

    public mutating func poll(at now: TimeInterval, untrusted: Bool, focus: DictationSettingsFocus) -> Bool {
        guard untrusted else {
            clear()
            return false
        }
        guard let askedAt else {
            return false
        }
        if stale {
            return true
        }
        if focus.settingsOpen && (focus.settingsFrontmost || !focus.teleharnessActive) {
            sawSettings = true
            returnedAt = nil
            return false
        }
        if sawSettings {
            let returned = returnedAt ?? now
            returnedAt = returned
            if now - returned >= DictationPermissions.staleReturnDelay {
                stale = true
            }
        } else if focus.teleharnessActive && now - askedAt >= DictationPermissions.staleSideBySideDelay {
            stale = true
        }
        return stale
    }
}

extension ShortcutValidation {
    public static let carbonCommand = 1 << 8
    public static let carbonShift = 1 << 9
    public static let carbonOption = 1 << 11
    public static let carbonControl = 1 << 12

    public static func symbolicHotKey(keyCode: Int, carbonModifiers: Int, enabled: Bool) -> ShortcutBinding? {
        guard enabled, (0 ..< 0xFFFF).contains(keyCode) else {
            return nil
        }
        let modifiers = ShortcutModifiers(
            control: carbonModifiers & carbonControl != 0 ? .either : nil,
            option: carbonModifiers & carbonOption != 0 ? .either : nil,
            shift: carbonModifiers & carbonShift != 0 ? .either : nil,
            command: carbonModifiers & carbonCommand != 0 ? .either : nil
        )
        let code = UInt16(keyCode)
        return ShortcutBinding(modifiers: modifiers, keyCode: code, keyLabel: ShortcutKeys.label(code: code, characters: nil) ?? "")
    }
}
