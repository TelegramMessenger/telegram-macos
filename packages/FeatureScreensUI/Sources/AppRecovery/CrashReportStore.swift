import Foundation
import SwiftSignalKit

public let crashReportsBotUsername = "macos_stable_updater_bot"

public struct CrashReport: Equatable {
    public let url: URL, date: Date
    public let incidentId, appVersion, buildVersion: String
}

public final class CrashReportStore {
    private static let rescanDelays: [Double] = [0, 15, 45, 120, 300]
    static let maxReports = 5
    public static var systemReports: URL {
        #if os(macOS)
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Logs/DiagnosticReports")
        #else
        (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory).appendingPathComponent("Telegram Crash Reports", isDirectory: true)
        #endif
    }

    private let directory: URL
    private let executablePath, anonymizedExecutablePath: String, processNames: [String], bundleIdentifier: String?
    private let handledKey: String, defaults: UserDefaults
    private let queue = Queue(name: "org.telegram.crashReports")
    private let reportsPromise = ValuePromise<[CrashReport]>([], ignoreRepeated: true)
    private var started = false
    public init(handledKey: String, directory: URL = CrashReportStore.systemReports, executablePath: String = Bundle.main.executablePath ?? "", homeDirectory: String = NSHomeDirectory(), defaults: UserDefaults = .standard, now: Date = Date()) {
        (self.directory, self.executablePath) = (directory, executablePath)
        self.anonymizedExecutablePath = Self.anonymized(executablePath, homeDirectory: homeDirectory)
        self.processNames = [URL(fileURLWithPath: executablePath).lastPathComponent]
        self.bundleIdentifier = nil
        self.handledKey = handledKey
        self.defaults = defaults
        if defaults.object(forKey: handledKey) == nil { defaults.set(now.timeIntervalSince1970, forKey: handledKey) }
    }

    public init(handledKey: String, processName: String, formerNames: [String] = [], bundleIdentifier: String, directory: URL = CrashReportStore.systemReports, defaults: UserDefaults = .standard, now: Date = Date()) {
        self.directory = directory
        self.executablePath = ""
        self.anonymizedExecutablePath = ""
        self.processNames = [processName] + formerNames
        (self.bundleIdentifier, self.handledKey, self.defaults) = (bundleIdentifier, handledKey, defaults)
        if defaults.object(forKey: handledKey) == nil { defaults.set(now.timeIntervalSince1970, forKey: handledKey) }
    }

    static func anonymized(_ executablePath: String, homeDirectory: String) -> String {
        #if os(Windows)
        let path = executablePath.replacingOccurrences(of: "\\", with: "/"), home = homeDirectory.replacingOccurrences(of: "\\", with: "/")
        let isAtHome = path.lowercased().hasPrefix(home.lowercased() + "/")
        #else
        #if os(Linux)
        let linked = URL(fileURLWithPath: homeDirectory).resolvingSymlinksInPath().path
        let home = executablePath.hasPrefix(linked + "/") ? linked : homeDirectory
        #else
        let home = homeDirectory
        #endif
        let path = executablePath
        let isAtHome = path.hasPrefix(home + "/")
        #endif
        #if os(Linux)
        let elsewhere = URL(fileURLWithPath: executablePath).lastPathComponent
        #else
        let elsewhere = executablePath
        #endif
        return isAtHome && !home.isEmpty ? "/Users/USER" + path.dropFirst(home.count) : elsewhere
    }

    public var reports: Signal<[CrashReport], NoError> {
        self.queue.async {
            guard !self.started else { return }
            self.started = true
            for delay in CrashReportStore.rescanDelays { self.queue.after(delay, { [weak self] in self?.rescan() }) }
        }
        return self.reportsPromise.get()
    }

    public func markHandled(_ reports: [CrashReport]) {
        guard let newest = reports.map({ $0.date }).max() else { return }
        self.queue.async {
            let handled = self.defaults.double(forKey: self.handledKey)
            self.defaults.set(max(handled, newest.timeIntervalSince1970), forKey: self.handledKey)
            self.rescan()
        }
    }
    public func rescan() { self.reportsPromise.set(self.scan()) }
    public func scan() -> [CrashReport] {
        let handled = self.defaults.double(forKey: self.handledKey)
        guard let contents = try? FileManager.default.contentsOfDirectory(at: self.directory, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else {
            return []
        }
        var reports: [CrashReport] = []
        for url in contents where url.pathExtension == "ips" && self.processNames.contains(where: { url.lastPathComponent.hasPrefix($0 + "-") }) {
            guard let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, date.timeIntervalSince1970 > handled else {
                continue
            }
            if let report = self.parse(url: url, date: date) { reports.append(report) }
        }
        reports.sort(by: { $0.date > $1.date })
        return Array(reports.prefix(CrashReportStore.maxReports))
    }

    private func parse(url: URL, date: Date) -> CrashReport? {
        guard let data = try? Data(contentsOf: url), let newline = data.firstIndex(of: UInt8(ascii: "\n")) else { return nil }
        guard let header = (try? JSONSerialization.jsonObject(with: data[data.startIndex ..< newline])) as? [String: Any], header["bug_type"] as? String == "309" else {
            return nil
        }
        guard let body = (try? JSONSerialization.jsonObject(with: data[data.index(after: newline)...])) as? [String: Any], let procPath = body["procPath"] as? String else {
            return nil
        }
        if let bundleIdentifier = self.bundleIdentifier {
            guard (body["bundleInfo"] as? [String: Any])?["CFBundleIdentifier"] as? String == bundleIdentifier, self.processNames.contains(URL(fileURLWithPath: procPath).lastPathComponent) else {
                return nil
            }
        } else if procPath != self.executablePath && procPath != self.anonymizedExecutablePath { return nil }
        return CrashReport(url: url, date: date, incidentId: header["incident_id"] as? String ?? url.lastPathComponent, appVersion: header["app_version"] as? String ?? "", buildVersion: header["build_version"] as? String ?? "")
    }
}
