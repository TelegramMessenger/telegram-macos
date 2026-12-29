import FoundationUtils
import TelegramCore
import SwiftSignalKit

public struct LaunchAppConfiguration {
    private let entry: EnginePreferencesEntry?
    public let value: AppConfiguration?

    public init(entry: EnginePreferencesEntry?) {
        self.entry = entry
        self.value = entry?.get(AppConfiguration.self)
    }

    public init(value: AppConfiguration) {
        self.entry = nil
        self.value = value
    }

    public static func takeMatching(_ entry: EnginePreferencesEntry?, from initial: inout LaunchAppConfiguration?) -> AppConfiguration? {
        defer { initial = nil }
        guard let entry, let initial, initial.entry == entry else { return nil }
        return initial.value
    }

    private final class Observation {
        private var launch: LaunchAppConfiguration?
        private var previous: ContentSettings?
        private var revision = 0

        private let walletAvailability: ValuePromise<Bool>?
        private let updateConfiguration: (AppConfiguration) -> Void
        private let updateContentSettings: (ContentSettings) -> Void

        init(
            _ launch: LaunchAppConfiguration?,
            walletAvailability: ValuePromise<Bool>?,
            updateConfiguration: @escaping (AppConfiguration) -> Void,
            updateContentSettings: @escaping (ContentSettings) -> Void
        ) {
            self.launch = launch
            self.walletAvailability = walletAvailability
            self.updateConfiguration = updateConfiguration
            self.updateContentSettings = updateContentSettings
        }

        func receive(_ entry: EnginePreferencesEntry?) {
            let configuration = takeMatching(entry, from: &launch) ?? entry?.get(AppConfiguration.self) ?? .defaultValue
            revision += 1
            let current = revision
            updateConfiguration(configuration)
            guard revision == current else { return }
            walletAvailability?.set(configuration.isWalletAvailable)
            guard revision == current else { return }
            let settings = ContentSettings(
                ignoreContentRestrictionReasons: Set(configuration.stringValues("ignore_restriction_reasons") ?? []),
                addContentRestrictionReasons: configuration.stringValues("restriction_add_platforms") ?? []
            )
            if settings != previous {
                previous = settings
                updateContentSettings(settings)
            }
        }
    }

    public static func observe(
        _ entries: Signal<EnginePreferencesEntry?, NoError>,
        initial: LaunchAppConfiguration?,
        walletAvailability: ValuePromise<Bool>? = nil,
        updateConfiguration: @escaping (AppConfiguration) -> Void,
        updateContentSettings: @escaping (ContentSettings) -> Void
    ) -> Disposable {
        let observer = Observation(
            initial,
            walletAvailability: walletAvailability,
            updateConfiguration: updateConfiguration,
            updateContentSettings: updateContentSettings
        )
        return entries.start(next: observer.receive)
    }
}

public extension AppConfiguration {
    private func configurationValue(_ key: String) -> JSON? {
        guard case let .dictionary(values)? = data else { return nil }
        return values[key]
    }

    fileprivate func stringValues(_ key: String) -> [String]? {
        guard case let .array(values)? = configurationValue(key) else { return nil }
        var result: [String] = []
        result.reserveCapacity(values.count)
        for value in values {
            guard case let .string(string) = value else { return nil }
            result.append(string)
        }
        return result
    }

    var diceEmojis: [String]? {
        stringValues("emojies_send_dice")?.map(\.withoutColorizer)
    }

    var affiliateStartPrefixes: [String] {
        let prefixes = stringValues("starref_start_param_prefixes") ?? []
        return prefixes.isEmpty ? ["_tgr_"] : prefixes
    }

    func getGeneralValue(_ key: String, orElse defaultValue: Int32) -> Int32 {
        guard case let .number(value)? = configurationValue(key) else { return defaultValue }
        return Int32(exactly: value.rounded(.towardZero)) ?? defaultValue
    }

    func getExactInt32Value(_ key: String, orElse defaultValue: Int32) -> Int32 {
        guard case let .number(value)? = configurationValue(key) else { return defaultValue }
        return Int32(exactly: value) ?? defaultValue
    }

    var groupProfileIconLevel: Int32 {
        getExactInt32Value("group_profile_bg_icon_level_min", orElse: 7)
    }

    var channelAutotranslationLevel: Int32 {
        getExactInt32Value("channel_autotranslation_level_min", orElse: 3)
    }

    var channelRestrictAdsLevel: Int32 {
        getExactInt32Value("channel_restrict_sponsored_level_min", orElse: 50)
    }

    func getGeneralValueDouble(_ key: String, orElse defaultValue: Double) -> Double {
        guard case let .number(value)? = configurationValue(key) else { return defaultValue }
        return value
    }

    func getStringValue(_ key: String, orElse defaultValue: String) -> String {
        guard case let .string(value)? = configurationValue(key) else { return defaultValue }
        return value
    }

    func getBoolValue(_ key: String, orElse defaultValue: Bool) -> Bool {
        guard case let .bool(value)? = configurationValue(key) else { return defaultValue }
        return value
    }

    var isWalletAvailable: Bool {
        getBoolValue("wallet_available", orElse: false)
    }

    /// `rich_message_posting`: 'enabled' | 'premium' | 'disabled'. When 'disabled' the rich text editor UI is
    /// hidden everywhere (attach menu, composer expand button, paste-into-editor).
    var isRichTextEditorEnabled: Bool {
        return getStringValue("rich_message_posting", orElse: "enabled") != "disabled"
    }
}
