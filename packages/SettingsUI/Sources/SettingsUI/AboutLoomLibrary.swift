import Cocoa
import TGUIKit
import TelegramUtils
import LoomCore
import LoomTelegram

public var APP_VERSION_STRING: String {
    var vText = "\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? "1").\(Bundle.main.infoDictionary?["CFBundleVersion"] ?? "0")"
    #if STABLE
    vText += " Stable"
    #elseif APP_STORE
    vText += " AppStore"
    #elseif ALPHA
    vText += " Alpha"
    #else
    vText += " Beta"
    #endif
    return vText
}

public enum AboutLoomLibrary {
    private static let yearFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy"
        return formatter
    }()

    public static func state() -> [String: Value] {
        ["info": .record([
            "name": .string(appName),
            "version": .string(APP_VERSION_STRING),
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
