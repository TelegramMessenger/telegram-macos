import Foundation
import TGUIKit
import TelegramUtils
import LoomCore
import LoomTelegram

private var appVersionComponents: (shortVersion: String?, buildNumber: String?, channel: String) {
    let info = Bundle.main.infoDictionary
    let channel: String
    #if STABLE
    channel = "Stable"
    #elseif APP_STORE
    channel = "AppStore"
    #elseif ALPHA
    channel = "Alpha"
    #else
    channel = "Beta"
    #endif
    return (
        (info?["CFBundleShortVersionString"]).map { String(describing: $0) },
        (info?["CFBundleVersion"]).map { String(describing: $0) },
        channel
    )
}

public var APP_VERSION_STRING: String {
    let version = appVersionComponents
    return "\(version.shortVersion ?? "1").\(version.buildNumber ?? "0") \(version.channel)"
}

public enum AboutLoomLibrary {
    private static let yearFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy"
        return formatter
    }()

    public static func state() -> [String: Value] {
        let version = appVersionComponents
        return ["info": .record([
            "name": .string(appName),
            "shortVersion": version.shortVersion.map(Value.string) ?? .null,
            "buildNumber": version.buildNumber.map(Value.string) ?? .null,
            "channel": .string(version.channel),
            "year": .string(yearFormatter.string(from: Date())),
        ])]
    }

    public static func make() -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.about])
        libraries.implementAction("about.copyVersion") { _, _ in
            copyToClipboard(APP_VERSION_STRING)
        }
        return libraries
    }
}
