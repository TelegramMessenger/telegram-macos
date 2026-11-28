import Foundation

public enum DictationShortcutMode: String, Codable, CaseIterable, Sendable {
    case holdOrDoubleTap
    case hold
    case tap
    case doubleTap

    public var toggle: Bool {
        self == .tap
    }

    public var doubleTapLock: Bool {
        self != .hold
    }

    public var doubleTapOnly: Bool {
        self == .doubleTap
    }

    public var title: String {
        switch self {
        case .holdOrDoubleTap:
            return CoreL10n.tr("dictationSettings.hold.or.double.tap")//TODOLANG
        case .hold:
            return CoreL10n.tr("dictationSettings.hold")//TODOLANG
        case .tap:
            return CoreL10n.tr("dictationSettings.tap")//TODOLANG
        case .doubleTap:
            return CoreL10n.tr("dictationSettings.double.tap")//TODOLANG
        }
    }

    public var caption: String {
        switch self {
        case .holdOrDoubleTap:
            return CoreL10n.tr("dictationSettings.hold.to.talk.or.double.tap.to.talk")//TODOLANG
        case .hold:
            return CoreL10n.tr("dictationSettings.hold.to.talk.let.go.to.paste")//TODOLANG
        case .tap:
            return CoreL10n.tr("dictationSettings.tap.to.talk.hands.free.tap.again.to")//TODOLANG
        case .doubleTap:
            return CoreL10n.tr("dictationSettings.double.tap.to.talk.hands.free.tap.again")//TODOLANG
        }
    }

    public func unavailableReason(for binding: ShortcutBinding) -> String? {
        guard self == .doubleTap, binding.keyCode == nil else {
            return nil
        }
        var example = binding
        example.keyCode = ShortcutKeys.space
        example.keyLabel = "Space"
        return CoreL10n.tr("dictationSettings.needs.a.shortcut.with.a.key.like", CoreL10n.argument(example.display))//TODOLANG
    }

    public func effective(for binding: ShortcutBinding) -> DictationShortcutMode {
        self == .doubleTap && binding.keyCode == nil ? .holdOrDoubleTap : self
    }
}

public enum DictationEngineChoice: String, Codable, CaseIterable, Sendable {
    case automatic
    case apple
    case whisper
    case tinyasr
}

public enum DictationHUDPosition: String, Codable, CaseIterable, Sendable {
    case top
    case bottom
    case hidden
}

public enum DictationHUDPlacement: String, Codable, CaseIterable, Sendable {
    case below
    case menuBar
    case notch
}

public enum DictationProcessingLook: String, Codable, CaseIterable, Sendable {
    case flow
    case pulse
    case sweep
}

public enum DictationOnboardingStep: String, Codable, CaseIterable, Sendable {
    case intro
    case permissions
    case speech
    case tryIt
    case ready
}

public struct DictationOnboarding: Equatable, Codable, Sendable {
    public var complete = false
    public var step = DictationOnboardingStep.intro
    public var relaunchAt: Date?
    public var resumeConsumed = false
    public var designatedRequirement: String?

    public init() {
    }

    enum CodingKeys: String, CodingKey {
        case complete
        case step
        case relaunchAt
        case resumeConsumed
        case designatedRequirement
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = DictationOnboarding()
        complete = container.lenient(Bool.self, .complete) ?? defaults.complete
        step = container.lenientRaw(DictationOnboardingStep.self, .step) ?? defaults.step
        relaunchAt = container.lenient(Date.self, .relaunchAt)
        resumeConsumed = container.lenient(Bool.self, .resumeConsumed) ?? defaults.resumeConsumed
        designatedRequirement = container.lenient(String.self, .designatedRequirement)
    }
}

public struct DictationSettings: Equatable, Codable, Sendable {
    public var enabled = false
    public var shortcut = ShortcutBinding.option
    public var mode = DictationShortcutMode.holdOrDoubleTap
    public var tapOrHold = false
    public var cancel = ShortcutBinding.cancelDefault
    public var engine = DictationEngineChoice.automatic
    public var locale: String?
    public var whisperLanguages: [String] = []
    public var microphone: String?
    public var avoidBluetoothMicrophone = true
    public var releaseMicrophoneWhileIdle = true
    public var sounds = true
    public var soundVolume = 0.5
    public var hudPosition = DictationHUDPosition.top
    public var hudPlacement = DictationHUDPlacement.below
    public var processingLook = DictationProcessingLook.flow
    public var restoreClipboard = true
    public var copyOnly = false
    public var onboarding = DictationOnboarding()
    public var lastDetectedLanguage: String?
    public var typeAsYouSpeak: Bool?
    public var cleanUp = false
    public var muteOtherAudio = false

    public init() {
    }

    public var typesAsYouSpeak: Bool {
        typeAsYouSpeak ?? true
    }

    public var typesLive: Bool {
        typesAsYouSpeak && !cleanUp
    }

    enum CodingKeys: String, CodingKey {
        case enabled
        case shortcut
        case mode
        case tapOrHold
        case cancel
        case engine
        case locale
        case whisperLanguages
        case microphone
        case avoidBluetoothMicrophone
        case releaseMicrophoneWhileIdle = "microphoneOnlyWhileDictating"
        case sounds
        case soundVolume
        case hudPosition
        case hudPlacement
        case processingLook
        case restoreClipboard
        case copyOnly
        case onboarding
        case lastDetectedLanguage
        case typeAsYouSpeak
        case cleanUp
        case muteOtherAudio
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = DictationSettings()
        enabled = container.lenient(Bool.self, .enabled) ?? defaults.enabled
        shortcut = container.lenient(ShortcutBinding.self, .shortcut) ?? defaults.shortcut
        mode = container.lenientRaw(DictationShortcutMode.self, .mode) ?? defaults.mode
        tapOrHold = container.lenient(Bool.self, .tapOrHold) ?? defaults.tapOrHold
        cancel = container.lenient(ShortcutBinding.self, .cancel) ?? defaults.cancel
        engine = container.lenientRaw(DictationEngineChoice.self, .engine) ?? defaults.engine
        locale = container.lenient(String.self, .locale)
        whisperLanguages = container.lenient([String].self, .whisperLanguages) ?? defaults.whisperLanguages
        microphone = container.lenient(String.self, .microphone)
        avoidBluetoothMicrophone = container.lenient(Bool.self, .avoidBluetoothMicrophone) ?? defaults.avoidBluetoothMicrophone
        releaseMicrophoneWhileIdle = container.lenient(Bool.self, .releaseMicrophoneWhileIdle) ?? defaults.releaseMicrophoneWhileIdle
        sounds = container.lenient(Bool.self, .sounds) ?? defaults.sounds
        soundVolume = min(max(container.lenient(Double.self, .soundVolume) ?? defaults.soundVolume, 0), 1)
        hudPosition = container.lenientRaw(DictationHUDPosition.self, .hudPosition) ?? defaults.hudPosition
        hudPlacement = container.lenientRaw(DictationHUDPlacement.self, .hudPlacement) ?? defaults.hudPlacement
        processingLook = container.lenientRaw(DictationProcessingLook.self, .processingLook) ?? defaults.processingLook
        restoreClipboard = container.lenient(Bool.self, .restoreClipboard) ?? defaults.restoreClipboard
        copyOnly = container.lenient(Bool.self, .copyOnly) ?? defaults.copyOnly
        onboarding = container.lenient(DictationOnboarding.self, .onboarding) ?? defaults.onboarding
        lastDetectedLanguage = container.lenient(String.self, .lastDetectedLanguage)
        typeAsYouSpeak = container.lenient(Bool.self, .typeAsYouSpeak)
        cleanUp = container.lenient(Bool.self, .cleanUp) ?? defaults.cleanUp
        muteOtherAudio = container.lenient(Bool.self, .muteOtherAudio) ?? defaults.muteOtherAudio
    }

    public var effectiveMode: DictationShortcutMode {
        mode.effective(for: shortcut)
    }

    public var gestureConfiguration: DictationGesture.Configuration {
        DictationGesture.Configuration(binding: shortcut, mode: effectiveMode, tapOrHold: tapOrHold, cancel: cancel)
    }

    public static func load(from url: URL, journal: Journal? = nil) -> DictationSettings {
        StateFile.load(DictationSettings.self, from: url, dates: true, journal: journal) ?? DictationSettings()
    }

    public func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(self)
        try data.write(to: url, options: .atomic)
        chmod(url.path, 0o600)
    }
}

extension KeyedDecodingContainer {
    fileprivate func lenient<T: Decodable>(_ type: T.Type, _ key: Key) -> T? {
        (try? decodeIfPresent(type, forKey: key)) ?? nil
    }

    fileprivate func lenientRaw<T: RawRepresentable>(_ type: T.Type, _ key: Key) -> T? where T.RawValue == String {
        lenient(String.self, key).flatMap(T.init(rawValue:))
    }
}
