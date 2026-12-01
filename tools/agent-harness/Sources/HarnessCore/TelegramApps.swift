import CoreServices
import Foundation

public struct TelegramApp: Equatable {
    public let url: URL
    public let bundleIdentifier: String
    public let version: String
    public let build: String
    public let isHarness: Bool

    public init(url: URL, bundleIdentifier: String, version: String, build: String, isHarness: Bool) {
        self.url = url
        self.bundleIdentifier = bundleIdentifier
        self.version = version
        self.build = build
        self.isHarness = isHarness
    }

    public var title: String {
        if bundleIdentifier == "com.tdesktop.Telegram" {
            return "Telegram Desktop"
        }
        guard bundleIdentifier == TelegramApps.bundleIdentifier else {
            return url.deletingPathExtension().lastPathComponent
        }
        return version.isEmpty ? "Telegram" : "Telegram \(version)"
    }
}

public enum TelegramAppProblem: Equatable {
    case notInstalled(others: [TelegramApp])
    case wrongBuildRunning(TelegramApp, harness: TelegramApp?)
    case refused(TelegramApp)
}

public enum TelegramApps {
    public static let bundleIdentifier = "ru.keepcoder.Telegram"
    public static let otherBundleIdentifiers = ["com.tdesktop.Telegram", "org.telegram.desktop"]
    public static let harnessMarker = "Contents/Resources/LocalAgent_LocalAgent.bundle"
    public static let downloadChannel = "kjhqwekjfh"

    public static var allBundleIdentifiers: [String] {
        return [bundleIdentifier] + otherBundleIdentifiers
    }

    public static var downloadWebURL: URL {
        return URL(string: "https://t.me/\(downloadChannel)")!
    }

    public static var downloadAppURL: URL {
        return URL(string: "tg://resolve?domain=\(downloadChannel)")!
    }

    public static func app(at url: URL, fileManager: FileManager = .default) -> TelegramApp? {
        guard let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")) as? [String: Any], let identifier = info["CFBundleIdentifier"] as? String else {
            return nil
        }
        let build = info["CFBundleVersion"] as? String ?? ""
        let version = info["CFBundleShortVersionString"] as? String ?? ""
        let harness = identifier == bundleIdentifier && (fileManager.fileExists(atPath: url.appendingPathComponent(harnessMarker).path) || isHarnessBuildNumber(build))
        return TelegramApp(url: url.standardizedFileURL, bundleIdentifier: identifier, version: version, build: build, isHarness: harness)
    }

    public static func isHarnessBuildNumber(_ build: String) -> Bool {
        let parts = build.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 2 && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }
    }

    public static func installed(fileManager: FileManager = .default) -> [TelegramApp] {
        var seen = Set<String>()
        var apps: [TelegramApp] = []
        for identifier in allBundleIdentifiers {
            guard let urls = LSCopyApplicationURLsForBundleIdentifier(identifier as CFString, nil)?.takeRetainedValue() as? [URL] else {
                continue
            }
            for url in urls where isUsable(url) {
                guard let app = app(at: url, fileManager: fileManager), seen.insert(app.url.path).inserted else {
                    continue
                }
                apps.append(app)
            }
        }
        return apps
    }

    static func isUsable(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        return !path.contains("/.Trash/") && !path.contains("/.Trashes/")
    }

    public static func problem(installed: [TelegramApp], running: [TelegramApp], refused: [TelegramApp], connected: Bool) -> TelegramAppProblem? {
        guard !connected else {
            return nil
        }
        let harness = installed.first { $0.isHarness }
        if let refusedApp = refused.first(where: { $0.bundleIdentifier == bundleIdentifier }) {
            return refusedApp.isHarness ? .refused(refusedApp) : .wrongBuildRunning(refusedApp, harness: harness)
        }
        let runningTelegram = running.filter { $0.bundleIdentifier == bundleIdentifier }
        if !runningTelegram.isEmpty, !runningTelegram.contains(where: { $0.isHarness }) {
            return .wrongBuildRunning(runningTelegram[0], harness: harness)
        }
        if harness == nil, !running.contains(where: { $0.isHarness }) {
            return .notInstalled(others: installed)
        }
        return nil
    }
}
