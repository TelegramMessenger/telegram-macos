import Foundation
import Postbox
import TelegramCore

struct LaunchLocalization {
    private let entry: PreferencesEntry?
    let settings: LocalizationSettings?

    init(_ entry: PreferencesEntry?) {
        self.settings = entry?.get(LocalizationSettings.self)
        self.entry = settings == nil ? nil : entry
    }

    func settings(for entry: PreferencesEntry) -> LocalizationSettings? {
        if self.entry == entry {
            return settings
        }
        return entry.get(LocalizationSettings.self)
    }
}

struct LocalizationEntryFingerprint: Equatable {
    let count: Int
    let hash: Int
}

final class AppliedLocalization {
    private var launch: LaunchLocalization?
    private var fingerprint: LocalizationEntryFingerprint?

    init(_ launch: LaunchLocalization) {
        self.launch = launch
    }

    func update(_ entry: PreferencesEntry, fingerprint: LocalizationEntryFingerprint) -> LocalizationSettings? {
        guard self.fingerprint != fingerprint else {
            return nil
        }
        let decoded: LocalizationSettings?
        if let launch {
            decoded = launch.settings(for: entry)
        } else {
            decoded = entry.get(LocalizationSettings.self)
        }
        guard let settings = decoded else {
            return nil
        }
        let changed = launch?.settings != settings
        launch = nil
        self.fingerprint = fingerprint
        return changed ? settings : nil
    }
}

struct ColdStartStrings: Codable, Equatable {
    struct Language: Codable, Equatable {
        var code: String
        var customPluralizationCode: String?
    }

    static let fileName = "cold-start-strings.json"
    static let formatVersion = 1
    static let maxFileSize = 128 * 1024

    static let keyPrefixes: [String] = [
        "AppDelegate.",
        "ColdStart.",
        "CrashRecovery.",
        "DeviceKeyRecovery.",
    ]

    static let keys: Set<String> = [
        "Telegram.UpgradeDatabase.Title",
        "Telegram.UpgradeDatabase.Text",
        "Opmize.DatabaseView.KeepOpen",
        "Passcode.EnterPasscodePlaceholder",
        "Passcode.Lost.Description",
        "Passcode.Or",
        "Passcode.UseTouchId",
        "Passcode.LockController.CheckingPasscode",
        "Passlock.EnterYourPasscode",
        "VoiceOver.Common.Unlock",
        "InApp.Links.OpenLink",
        "InApp.Links.OpenLinkTitle",
        "Alert.OK",
        "Alert.Cancel",
        "Modal.OK",
    ]

    private static let prefixStartMask = keyPrefixes.reduce(UInt64(0)) { $0 | keyStartBit($1) }
    private static let keyStartMask = keys.reduce(UInt64(0)) { $0 | keyStartBit($1) }

    @inline(__always)
    private static func keyStartBit(_ key: String) -> UInt64 {
        var bytes = key.utf8.makeIterator()
        guard let first = bytes.next(), first < 128, let second = bytes.next(), second < 128 else { return .max }
        return 1 &<< (first ^ (second << 2))
    }

    private static let pluralSuffixes = ["_zero", "_one", "_two", "_few", "_many", "_other"]
    private static let suffixEndMask = pluralSuffixes.reduce(UInt64(0)) { $0 | suffixEndBit($1) }

    private static func suffixEndBit(_ key: String) -> UInt64 {
        guard let last = key.utf8.last, last < 128 else { return .max }
        return 1 &<< last
    }

    var version: Int
    var primary: Language
    var secondary: Language?
    var localizedName: String
    var strings: [String: String]

    static func isColdStartKey(_ key: String, pluralStem: Bool = false) -> Bool {
        let bit = keyStartBit(key)
        if bit & prefixStartMask != 0, keyPrefixes.contains(where: { key.hasPrefix($0) && (pluralStem || key != $0) }) {
            return true
        }
        guard bit & keyStartMask != 0 else { return false }
        if keys.contains(key) { return true }
        if pluralStem || suffixEndMask & suffixEndBit(key) == 0 { return false }
        for suffix in pluralSuffixes where key.hasSuffix(suffix) {
            if keys.contains(String(key.dropLast(suffix.count))) {
                return true
            }
        }
        return false
    }

    private static func launchStrings(_ localization: Localization) -> [String: String] {
        var strings: [String: String] = [:]
        for entry in localization.entries {
            switch entry {
            case let .string(key, value):
                if isColdStartKey(key) {
                    strings[key] = value
                }
            case let .pluralizedString(key, zero, one, two, few, many, other):
                guard isColdStartKey(key, pluralStem: true) else {
                    continue
                }
                strings[key + "_zero"] = zero
                strings[key + "_one"] = one
                strings[key + "_two"] = two
                strings[key + "_few"] = few
                strings[key + "_many"] = many
                strings[key + "_other"] = other
            }
        }
        return strings.filter { !$0.value.isEmpty }
    }

    init?(settings: LocalizationSettings) {
        let primary = settings.primaryComponent
        let secondary = settings.secondaryComponent
        guard !primary.languageCode.isEmpty else {
            return nil
        }
        if primary.languageCode == "en" && (secondary == nil || secondary?.languageCode == "en") {
            return nil
        }
        let strings: [String: String]
        if let secondary {
            var fallback = Self.launchStrings(secondary.localization)
            fallback.merge(Self.launchStrings(primary.localization)) { _, value in value }
            strings = fallback
        } else {
            strings = Self.launchStrings(primary.localization)
        }
        guard !strings.isEmpty else {
            return nil
        }
        self.version = Self.formatVersion
        self.primary = Language(code: primary.languageCode, customPluralizationCode: primary.customPluralizationCode)
        self.secondary = secondary.map { Language(code: $0.languageCode, customPluralizationCode: $0.customPluralizationCode) }
        self.localizedName = primary.localizedName
        self.strings = strings
    }

    var localizationSettings: LocalizationSettings {
        let entries = strings.map { LocalizationEntry.string(key: $0.key, value: $0.value) }
        let primaryComponent = LocalizationComponent(languageCode: primary.code, localizedName: localizedName, localization: Localization(version: 0, entries: entries), customPluralizationCode: primary.customPluralizationCode)
        let secondaryComponent = secondary.map { LocalizationComponent(languageCode: $0.code, localizedName: localizedName, localization: Localization(version: 0, entries: []), customPluralizationCode: $0.customPluralizationCode) }
        return LocalizationSettings(primaryComponent: primaryComponent, secondaryComponent: secondaryComponent)
    }

    static func fileURL(in directory: URL) -> URL {
        return directory.appendingPathComponent(fileName, isDirectory: false)
    }

    static func decode(_ data: Data) -> ColdStartStrings? {
        guard data.count <= maxFileSize, var value = try? JSONDecoder().decode(ColdStartStrings.self, from: data) else {
            return nil
        }
        guard value.version == formatVersion, !value.primary.code.isEmpty else {
            return nil
        }
        for (key, string) in value.strings where string.isEmpty || !isColdStartKey(key) {
            value.strings.removeValue(forKey: key)
        }
        guard !value.strings.isEmpty else {
            return nil
        }
        return value
    }

    func encoded() -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(self), data.count <= ColdStartStrings.maxFileSize else {
            return nil
        }
        return data
    }

    private static func storedData(at url: URL) -> Data? {
        let descriptor = open(url.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            return nil
        }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_size > 0, info.st_size <= maxFileSize else {
            return nil
        }
        if #available(macOS 10.15.4, *) {
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
            guard let data = try? handle.read(upToCount: Int(info.st_size)), data.count == info.st_size else {
                return nil
            }
            return data
        }
        return try? Data(contentsOf: url)
    }

    static func load(from directory: URL) -> ColdStartStrings? {
        guard let data = storedData(at: fileURL(in: directory)) else {
            return nil
        }
        return decode(data)
    }

    @discardableResult
    static func store(_ value: ColdStartStrings?, in directory: URL) -> Bool {
        guard let value, let data = value.encoded() else {
            remove(from: directory)
            return value == nil
        }
        let url = fileURL(in: directory)
        if let existing = storedData(at: url), existing == data {
            return true
        }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            remove(from: directory)
            return false
        }
    }

    static func remove(from directory: URL) {
        let path = fileURL(in: directory).path
        if unlink(path) != 0 && errno != ENOENT {
            try? FileManager.default.removeItem(atPath: path)
        }
    }
}
