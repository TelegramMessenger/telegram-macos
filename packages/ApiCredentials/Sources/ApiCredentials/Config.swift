import Foundation

public final class ApiEnvironment {
    public static var apiId:Int32 {
        return Int32(ProcessInfo.processInfo.environment["TELEGRAM_API_ID"] ?? "") ?? 9
    }
    public static var apiHash:String {
        return ProcessInfo.processInfo.environment["TELEGRAM_API_HASH"] ?? ""
    }
    
    public static var bundleId: String { return "ru.keepcoder.Telegram" }
    public static var teamId: String { return "6N38VWS5BX" }
    
    private static let groupContainerLock = NSLock()
    private static var resolvedGroupContainer: URL?
    public static var ownFolder: URL?

    public static var containerURL: URL? {
        guard let containerUrl = legacyContainerURL?.appendingPathComponent(prefix) else { return nil }
        try? FileManager.default.createDirectory(at: containerUrl, withIntermediateDirectories: true, attributes: nil)
        return containerUrl
    }
    
    public static func migrate(preserving groupDirectories: Set<String> = []) {
        guard isolatedTestProfile == nil else { return }
        if let containerURL = containerURL, let legacy = legacyContainerURL, let sequence = FileManager.default.enumerator(atPath: legacy.path) {
            let contents = try? FileManager.default.contentsOfDirectory(at: containerURL, includingPropertiesForKeys: nil, options: [])
            if let contents = contents, !contents.isEmpty {
                return
            }
            for value in sequence {
                if let value = value as? String {
                    if groupDirectories.contains(value) {
                        sequence.skipDescendants()
                    } else if !prefixList.contains(value) && !value.hasPrefix("debug-") {
                        try? FileManager.default.moveItem(at: legacy.appendingPathComponent(value), to: containerURL.appendingPathComponent(value))
                    }
                }
            }
        }
    }
    
    public static var legacyContainerURL: URL? {
        if let ownFolder { return ownFolder }
        groupContainerLock.lock()
        defer { groupContainerLock.unlock() }
        if resolvedGroupContainer == nil {
            #if canImport(Darwin)
            resolvedGroupContainer = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
            #else
            resolvedGroupContainer = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent(group, isDirectory: true)
            #endif
        }
        return resolvedGroupContainer
    }
    
    public static var group: String {
        return teamId + "." + bundleId
    }
    
    public static func appData(certificateDigest: String?) -> Data {
        let dict:[String: String] = ["bundleId": bundleId, "data": certificateDigest ?? ""]
        return try! JSONSerialization.data(withJSONObject: dict, options: [])
    }
    public static var language: String {
        return "macos"
    }
    
    public static var isolatedTestProfile: String? {
        guard Configuration.value(for: .source) == "DEBUG", let value = ProcessInfo.processInfo.environment["TG_ISOLATED_PROFILE"], !value.isEmpty, value.count <= 32 else {
            return nil
        }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-")
        guard value.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            return nil
        }
        return value
    }

    public static func removeFreshLoginFolders() {
        guard isolatedTestProfile == nil, let legacy = legacyContainerURL else {
            return
        }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: legacy.path)) ?? []
        for name in names where name.hasPrefix("debug-fresh") {
            try? FileManager.default.removeItem(at: legacy.appendingPathComponent(name))
        }
    }

    public static var keychainScope: String? {
        let prefix = ApiEnvironment.prefix
        return prefix == "debug" || prefix.hasPrefix("debug-") ? prefix : nil
    }

    public static var prefixList:[String] {
        return ["debug", "stable", "appstore", "beta"]
    }
    
    public static var prefix: String {
        var prefix: String = ""
        switch Configuration.value(for: .source) {
        case "DEBUG":
            if let profile = isolatedTestProfile {
                prefix = "debug-" + profile
            } else {
                prefix = "debug"
            }
        case "STABLE":
            prefix = "stable"
        case "APP_STORE":
            prefix = "appstore"
        default:
            prefix = "beta"
        }
        return prefix
    }
    
    public static var version: String {
        var suffix: String = ""
        
        suffix = Configuration.value(for: .source) ?? "DEBUG"
        let shortVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? ""
        return "\(shortVersion) \(suffix)"
    }
}
