import AVFoundation
import AppKit
import Carbon.HIToolbox
import HarnessCore
import QuartzCore
import Security
import Speech
import SwiftUI

enum DictationPageEngineStatus: Equatable {
    case checking
    case ready
    case downloading(Double)
    case unsupported(String)
    case unavailable(String)
    case whisperOnly
}

enum DictationWhisperStatus: Equatable {
    case unknown
    case installed
    case notInstalled
    case agentStopped
}

enum DictationTinyStatus: Equatable {
    case unknown
    case notInstalled
    case agentStopped
    case starting
    case ready(String)
    case unavailable
}

struct DictationChoice: Identifiable, Hashable {
    let id: String
    let title: String
}

struct DictationPageStatus: Equatable {
    var engine = DictationPageEngineStatus.checking
    var whisper = DictationWhisperStatus.unknown
    var tiny = DictationTinyStatus.unknown
    var microphones: [DictationChoice] = []
    var languages: [DictationChoice] = []
    var notched = false
    var engineLanguages: String?
}

struct DictationPageProviders {
    var engine: @MainActor () -> DictationPageEngineStatus = { .checking }
    var whisper: @MainActor () -> DictationWhisperStatus = { .unknown }
    var tiny: @MainActor () -> DictationTinyStatus = { .unknown }
    var microphones: @MainActor () -> [DictationChoice] = { [] }
    var languages: @MainActor () -> [DictationChoice] = { [] }
    var engineLanguages: @MainActor () -> String? = { nil }
    var speechRecognitionNeeded: @MainActor () -> Bool = { ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 26 }
    var isDictating: @MainActor () -> Bool = { false }
    var installWhisper: @MainActor () -> Void = {}
    var installTiny: @MainActor (Bool) -> Void = { _ in }
    var retryTiny: @MainActor () -> Void = {}
    var startAgent: @MainActor () -> Void = {}
}

@MainActor
final class DictationSettingsStore: ObservableObject {
    static let shared = DictationSettingsStore()
    static let pollInterval: TimeInterval = 0.25

    @Published private(set) var settings: DictationSettings
    @Published private(set) var permissions: DictationPermissionStatus
    @Published private(set) var status = DictationPageStatus()
    @Published private(set) var systemShortcuts: [ShortcutBinding] = []
    @Published var accessibilityStale = false

    var providers = DictationPageProviders() {
        didSet { refresh() }
    }
    var setRecorderActive: (Bool) -> Void = { _ in }
    var onChange: (DictationSettings) -> Void = { _ in }
    var log: (String) -> Void = { _ in }

    let url: URL
    private let launchPreflight = CGPreflightPostEventAccess()
    private let requirement = DictationSettingsStore.designatedRequirement()
    private var tracker = DictationStalePermissionTracker()
    private var resetting = false
    private var timer: Timer?
    private var watchers = 0
    private var observer: NSObjectProtocol?

    init(url: URL = HarnessPaths().dictation) {
        self.url = url
        settings = DictationSettings.load(from: url)
        permissions = DictationPermissionStatus(microphone: .needsRequest, accessibility: .needsSettings)
        permissions = readPermissions()
        if MacAccess.isTrusted {
            saveRequirement()
        } else if DictationPermissions.staleAtLaunch(savedRequirement: settings.onboarding.designatedRequirement, currentRequirement: requirement, trusted: false) {
            tracker.markStale(at: CACurrentMediaTime())
            accessibilityStale = true
        }
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refresh()
            }
        }
    }

    var badge: Int {
        settings.enabled ? permissions.missing.count : 0
    }

    @discardableResult
    func update(_ change: (inout DictationSettings) -> Void) -> Bool {
        var next = settings
        change(&next)
        guard next != settings else { return true }
        settings = next
        let saved = (try? next.save(to: url)) != nil
        onChange(next)
        return saved
    }

    func binding<Value>(_ keyPath: WritableKeyPath<DictationSettings, Value>) -> Binding<Value> {
        Binding(
            get: { self.settings[keyPath: keyPath] },
            set: { value in self.update { $0[keyPath: keyPath] = value } }
        )
    }

    func appear() {
        watchers += 1
        refresh()
        systemShortcuts = Self.symbolicHotKeys()
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshPermissions()
            }
        }
    }

    func disappear() {
        watchers = max(0, watchers - 1)
        guard watchers == 0 else { return }
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        refreshPermissions()
        refreshStatus()
    }

    func refreshPermissions() {
        let permissions = readPermissions()
        if permissions != self.permissions {
            self.permissions = permissions
        }
        let trusted = MacAccess.isTrusted
        if trusted {
            saveRequirement()
        }
        let focus = trusted || !tracker.isWaiting ? DictationSettingsFocus() : SystemSettingsOpener.focus()
        let stale = !resetting && tracker.poll(at: CACurrentMediaTime(), untrusted: !trusted, focus: focus)
        if stale != accessibilityStale {
            accessibilityStale = stale
        }
    }

    func refreshStatus() {
        let status = DictationPageStatus(
            engine: providers.engine(),
            whisper: providers.whisper(),
            tiny: providers.tiny(),
            microphones: providers.microphones(),
            languages: providers.languages(),
            notched: NSScreen.screens.contains { $0.safeAreaInsets.top > 0 },
            engineLanguages: providers.engineLanguages()
        )
        if status != self.status {
            self.status = status
        }
    }

    func readPermissions() -> DictationPermissionStatus {
        DictationPermissionStatus(
            microphone: DictationPermissions.microphone(authorizationStatus: AVCaptureDevice.authorizationStatus(for: .audio).rawValue),
            accessibility: DictationPermissions.accessibility(trusted: MacAccess.isTrusted, postEventPreflight: launchPreflight),
            speechRecognition: providers.speechRecognitionNeeded() ? DictationPermissions.speechRecognition(authorizationStatus: SFSpeechRecognizer.authorizationStatus().rawValue) : nil
        )
    }

    func allow(_ kind: DictationPermissionKind) {
        guard !providers.isDictating() else { return }
        switch kind {
        case .microphone:
            if permissions.microphone == .needsRequest {
                AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
                    Task { @MainActor in self?.refresh() }
                }
            } else {
                PermissionGuide.shared.show(.microphone)
            }
        case .accessibility:
            if accessibilityStale {
                fixAccessibility()
                return
            }
            if Bundle.main.bundleURL.pathExtension != "app" {
                MacAccess.prompt()
            }
            PermissionGuide.shared.show(.accessibility)
            tracker.noteAsked(at: CACurrentMediaTime())
        case .speechRecognition:
            if permissions.speechRecognition == .needsRequest {
                SFSpeechRecognizer.requestAuthorization { [weak self] _ in
                    Task { @MainActor in self?.refresh() }
                }
            } else {
                SystemSettingsOpener.open(.speechRecognition)
            }
        }
    }

    func fixAccessibility() {
        guard !resetting else { return }
        resetting = true
        accessibilityStale = false
        let bundleIdentifier = Bundle.main.bundleIdentifier ?? "org.telegram.agent-harness"
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Self.resetAccessibility(bundleIdentifier: bundleIdentifier)
            Task { @MainActor [weak self] in
                self?.finishReset(result.outcome, detail: result.detail)
            }
        }
    }

    private func finishReset(_ outcome: DictationTCCResetOutcome, detail: String) {
        resetting = false
        if outcome == .failed {
            log("tccutil reset Accessibility failed: \(detail)")
        }
        tracker.noteAsked(at: CACurrentMediaTime())
        if !MacAccess.isTrusted {
            MacAccess.prompt()
            PermissionGuide.shared.show(.accessibility)
        }
        refresh()
    }

    nonisolated static func resetAccessibility(bundleIdentifier: String) -> (outcome: DictationTCCResetOutcome, detail: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: DictationPermissions.tccutil)
        process.arguments = DictationPermissions.tccutilArguments(bundleIdentifier: bundleIdentifier)
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return (.failed, error.localizedDescription)
        }
        let data = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let detail = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (DictationTCCResetOutcome.classify(code: process.terminationStatus, stderr: detail), "exit \(process.terminationStatus) \(detail)")
    }

    private func saveRequirement() {
        guard let requirement, settings.onboarding.designatedRequirement != requirement else { return }
        update { $0.onboarding.designatedRequirement = requirement }
    }

    nonisolated static func designatedRequirement() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var requirement: SecRequirement?
        guard SecCodeCopyDesignatedRequirement(staticCode, [], &requirement) == errSecSuccess, let requirement else { return nil }
        var text: CFString?
        guard SecRequirementCopyString(requirement, [], &text) == errSecSuccess else { return nil }
        return text as String?
    }

    static func symbolicHotKeys() -> [ShortcutBinding] {
        var hotKeys: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&hotKeys) == noErr, let entries = hotKeys?.takeRetainedValue() as? [[String: Any]] else {
            return []
        }
        return entries.compactMap { entry in
            ShortcutValidation.symbolicHotKey(
                keyCode: (entry[kHISymbolicHotKeyCode as String] as? Int) ?? -1,
                carbonModifiers: (entry[kHISymbolicHotKeyModifiers as String] as? Int) ?? 0,
                enabled: (entry[kHISymbolicHotKeyEnabled as String] as? Bool) ?? false
            )
        }
    }
}
