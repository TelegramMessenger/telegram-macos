import Foundation

public struct DiagnosticsBundle {
    public static let maximumReports = 10
    public static let reportAge: TimeInterval = 14 * 24 * 3600
    public static let reportPrefixes = ["Dictator", "Teleharness", "AgentHarness", "Telegram"]
    public static let reportExtensions: Set<String> = ["ips", "hang", "diag", "crash", "spin"]
    public static let redactedValue = "[redacted]"
    static let secretSuffixes = ["key", "token", "secret", "password", "credential", "credentials", "cookie", "cookies"]
    static let secretWords = ["password", "passwd", "apikey", "api_key", "authorization", "bearer", "privatekey", "private_key", "secret"]
    static let secretPrefixes = ["sk-", "xai-", "ghp_", "gho_", "github_pat_", "glpat-", "AIza", "Bearer ", "eyJ"]

    public static var defaultReportDirectories: [URL] {
        return [
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports", isDirectory: true),
            URL(fileURLWithPath: "/Library/Logs/DiagnosticReports", isDirectory: true)
        ]
    }

    public let paths: HarnessPaths
    public var summary: [String: Any]
    public var reportDirectories: [URL]
    public var now: Date

    public init(paths: HarnessPaths, summary: [String: Any], reportDirectories: [URL] = DiagnosticsBundle.defaultReportDirectories, now: Date = Date()) {
        self.paths = paths
        self.summary = summary
        self.reportDirectories = reportDirectories
        self.now = now
    }

    public static func fileName(now: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmm"
        return "Dictator-diagnostics-\(formatter.string(from: now)).zip"
    }

    public static func reports(in directories: [URL], now: Date) -> [URL] {
        var found: [(url: URL, date: Date)] = []
        for directory in directories {
            guard let items = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey], options: [.skipsHiddenFiles]) else {
                continue
            }
            for item in items {
                let name = item.lastPathComponent
                guard reportPrefixes.contains(where: { name.hasPrefix($0) }), reportExtensions.contains(item.pathExtension.lowercased()) else {
                    continue
                }
                let values = try? item.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
                guard values?.isRegularFile == true, let date = values?.contentModificationDate, now.timeIntervalSince(date) <= reportAge else {
                    continue
                }
                found.append((item, date))
            }
        }
        return found.sorted { $0.date > $1.date }.prefix(maximumReports).map(\.url)
    }

    public static func isSecretKey(_ key: String) -> Bool {
        let lowered = key.lowercased()
        if lowered == "hotkey" {
            return false
        }
        return secretSuffixes.contains { lowered.hasSuffix($0) } || secretWords.contains { lowered.contains($0) }
    }

    public static func looksSecret(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count >= 20 && secretPrefixes.contains { trimmed.hasPrefix($0) }
    }

    public static func redacted(_ value: Any) -> Any {
        if let object = value as? [String: Any] {
            var result: [String: Any] = [:]
            for (key, item) in object {
                result[key] = isSecretKey(key) ? redactedValue : redacted(item)
            }
            return result
        }
        if let array = value as? [Any] {
            return array.map(redacted)
        }
        if let string = value as? String, looksSecret(string) {
            return redactedValue
        }
        return value
    }

    public static func redactedJSON(_ data: Data) -> Data? {
        guard let object = try? JSONSerialization.jsonObject(with: data) else {
            return nil
        }
        return try? JSONSerialization.data(withJSONObject: redacted(object), options: [.prettyPrinted, .sortedKeys])
    }

    public static func entryCount(_ data: Data) -> Int? {
        guard let object = try? JSONSerialization.jsonObject(with: data) else {
            return nil
        }
        if let array = object as? [Any] {
            return array.count
        }
        if let dictionary = object as? [String: Any] {
            if dictionary.count == 1, let array = dictionary.values.first as? [Any] {
                return array.count
            }
            return dictionary.count
        }
        return nil
    }

    public var copiedFiles: [(source: URL, name: String)] {
        var files: [(URL, String)] = []
        for (source, name) in [(paths.journal, "journal.log"), (Journal.previous(paths.journal), "journal.1.log"), (paths.console, "vm-console.log"), (paths.previousConsole, "vm-console.previous.log")] where FileManager.default.fileExists(atPath: source.path) {
            files.append((source, name))
        }
        for report in DiagnosticsBundle.reports(in: reportDirectories, now: now) {
            files.append((report, "reports/" + report.lastPathComponent))
        }
        return files
    }

    public func write(to directory: URL) throws -> URL {
        let manager = FileManager.default
        let name = DiagnosticsBundle.fileName(now: now)
        let staging = directory.appendingPathComponent((name as NSString).deletingPathExtension, isDirectory: true)
        try? manager.removeItem(at: staging)
        try manager.createDirectory(at: staging.appendingPathComponent("reports", isDirectory: true), withIntermediateDirectories: true)
        defer {
            try? manager.removeItem(at: staging)
        }
        var included: [String] = []
        for (source, relative) in copiedFiles {
            if (try? manager.copyItem(at: source, to: staging.appendingPathComponent(relative))) != nil {
                included.append(relative)
            }
        }
        for (source, relative) in [(paths.config, "config.json"), (paths.dictation, "dictation.json")] {
            guard let data = try? Data(contentsOf: source), let clean = DiagnosticsBundle.redactedJSON(data) else {
                continue
            }
            try clean.write(to: staging.appendingPathComponent(relative))
            included.append(relative)
        }
        var summary = self.summary
        var counts: [String: Any] = [:]
        for (key, source) in [("pendingRequests", paths.pendingRequests), ("backgroundTasks", paths.backgroundTasks)] {
            counts[key] = (try? Data(contentsOf: source)).flatMap(DiagnosticsBundle.entryCount) ?? 0
        }
        summary["counts"] = counts
        summary["createdAt"] = ISO8601DateFormatter().string(from: now)
        summary["included"] = included + ["summary.json"]
        let data = try JSONSerialization.data(withJSONObject: DiagnosticsBundle.redacted(summary), options: [.prettyPrinted, .sortedKeys])
        try data.write(to: staging.appendingPathComponent("summary.json"))
        let archive = directory.appendingPathComponent(name)
        try? manager.removeItem(at: archive)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--norsrc", "--noextattr", "--keepParent", staging.path, archive.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw HarnessFailure("couldn't make the diagnostics archive (ditto exited with \(process.terminationStatus))")
        }
        return archive
    }

    public static func machine() -> [String: Any] {
        func value(_ name: String) -> String? {
            var size = 0
            guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else {
                return nil
            }
            var buffer = [CChar](repeating: 0, count: size)
            guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else {
                return nil
            }
            return String(cString: buffer)
        }
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let free = (try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
        var result: [String: Any] = [
            "macOS": ProcessInfo.processInfo.operatingSystemVersionString,
            "model": value("hw.model") ?? "",
            "chip": value("machdep.cpu.brand_string") ?? "",
            "memoryGB": Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824,
            "locale": Locale.current.identifier,
            "timeZone": TimeZone.current.identifier
        ]
        if let free {
            result["freeDiskGB"] = Double(free) / 1_000_000_000
        }
        return result
    }
}
