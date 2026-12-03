import Foundation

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

    private static let pluralSuffixes = ["_zero", "_one", "_two", "_few", "_many", "_other"]

    var version: Int
    var primary: Language
    var secondary: Language?
    var localizedName: String
    var strings: [String: String]

    static func isColdStartKey(_ key: String) -> Bool {
        if keys.contains(key) {
            return true
        }
        if keyPrefixes.contains(where: { key.hasPrefix($0) && key.count > $0.count }) {
            return true
        }
        for suffix in pluralSuffixes where key.hasSuffix(suffix) {
            if keys.contains(String(key.dropLast(suffix.count))) {
                return true
            }
        }
        return false
    }

    init?(primary: Language, secondary: Language?, localizedName: String, primaryStrings: [String: String], secondaryStrings: [String: String]) {
        guard !primary.code.isEmpty else {
            return nil
        }
        if primary.code == "en" && (secondary == nil || secondary?.code == "en") {
            return nil
        }
        var strings: [String: String] = [:]
        for (key, value) in secondaryStrings where !value.isEmpty && ColdStartStrings.isColdStartKey(key) {
            strings[key] = value
        }
        for (key, value) in primaryStrings where !value.isEmpty && ColdStartStrings.isColdStartKey(key) {
            strings[key] = value
        }
        guard !strings.isEmpty else {
            return nil
        }
        self.version = ColdStartStrings.formatVersion
        self.primary = primary
        self.secondary = secondary
        self.localizedName = localizedName
        self.strings = strings
    }

    static func fileURL(in directory: URL) -> URL {
        return directory.appendingPathComponent(fileName)
    }

    static func decode(_ data: Data) -> ColdStartStrings? {
        guard data.count <= maxFileSize, var value = try? JSONDecoder().decode(ColdStartStrings.self, from: data) else {
            return nil
        }
        guard value.version == formatVersion, !value.primary.code.isEmpty else {
            return nil
        }
        value.strings = value.strings.filter { !$0.value.isEmpty && isColdStartKey($0.key) }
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

    static func load(from directory: URL) -> ColdStartStrings? {
        let path = fileURL(in: directory).path
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path), (attributes[.type] as? FileAttributeType) == .typeRegular, let size = (attributes[.size] as? NSNumber)?.intValue, size <= maxFileSize else {
            return nil
        }
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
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
        if let existing = try? Data(contentsOf: url), existing == data {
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
