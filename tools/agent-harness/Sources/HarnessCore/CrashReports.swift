import Foundation

public struct HarnessCrashReports {
    public static let processName = "Dictator"
    public static let processNames = [processName, "Teleharness"]
    public static let bundleIdentifier = "org.telegram.agent-harness"
    public static let telegramBundleIdentifier = "ru.keepcoder.Telegram"
    public static let maximumReports = 5
    static let handledKey = "crashReports.handledUntil"

    public let directory: URL
    let defaults: UserDefaults

    public init(directory: URL = DiagnosticsBundle.defaultReportDirectories[0], defaults: UserDefaults = .standard, now: Date = Date()) {
        self.directory = directory
        self.defaults = defaults
        if defaults.object(forKey: HarnessCrashReports.handledKey) == nil {
            defaults.set(now.timeIntervalSince1970, forKey: HarnessCrashReports.handledKey)
        }
    }

    public func pending() -> [URL] {
        let handled = defaults.double(forKey: HarnessCrashReports.handledKey)
        guard let items = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else {
            return []
        }
        var found: [(url: URL, date: Date)] = []
        for item in items where item.pathExtension == "ips" && HarnessCrashReports.processNames.contains(where: { item.lastPathComponent.hasPrefix($0 + "-") }) {
            guard let date = (try? item.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, date.timeIntervalSince1970 > handled, HarnessCrashReports.isCrash(item) else {
                continue
            }
            found.append((item, date))
        }
        return found.sorted { $0.date > $1.date }.prefix(HarnessCrashReports.maximumReports).map(\.url)
    }

    public func markHandled(_ reports: [URL]) {
        let newest = reports.compactMap { (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSince1970 }.max()
        guard let newest else {
            return
        }
        defaults.set(max(defaults.double(forKey: HarnessCrashReports.handledKey), newest), forKey: HarnessCrashReports.handledKey)
    }

    static func isCrash(_ url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url), let newline = data.firstIndex(of: UInt8(ascii: "\n")) else {
            return false
        }
        guard let header = (try? JSONSerialization.jsonObject(with: data[data.startIndex ..< newline])) as? [String: Any], header["bug_type"] as? String == "309" else {
            return false
        }
        guard let body = (try? JSONSerialization.jsonObject(with: data[data.index(after: newline)...])) as? [String: Any], let procPath = body["procPath"] as? String else {
            return false
        }
        return (body["bundleInfo"] as? [String: Any])?["CFBundleIdentifier"] as? String == bundleIdentifier && processNames.contains(URL(fileURLWithPath: procPath).lastPathComponent)
    }
}
