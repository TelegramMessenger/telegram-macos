import Foundation
#if os(Windows)
import CrashSignalMarker
#endif

let isCrashReportArmed: Bool = {
    #if os(Windows)
    guard let report = try? NextCrashReport(folder: CrashReportStore.systemReports, executablePath: Bundle.main.executablePath ?? "", homeDirectory: NSHomeDirectory(), info: Bundle.main.infoDictionary ?? [:]) else { return false }
    return armCrashReport(report.file.path, report.beginning) != 0
    #else
    return false
    #endif
}()

struct NextCrashReport {
    let file: URL, beginning: String

    init(folder: URL, executablePath: String, homeDirectory: String, info: [String: Any]) throws {
        let name = URL(fileURLWithPath: executablePath).lastPathComponent, incident = UUID().uuidString
        let version = info["CFBundleShortVersionString"] as? String ?? "", build = info["CFBundleVersion"] as? String ?? "", identifier = info["CFBundleIdentifier"] as? String ?? ""
        let header = ["app_name": name, "app_version": version, "build_version": build, "bundleID": identifier, "bug_type": "309", "incident_id": incident, "os_version": ProcessInfo.processInfo.operatingSystemVersionString]
        let body: [String: Any] = [
            "procName": name, "procPath": CrashReportStore.anonymized(executablePath, homeDirectory: homeDirectory),
            "bundleInfo": ["CFBundleIdentifier": identifier, "CFBundleShortVersionString": version, "CFBundleVersion": build],
        ]
        let parts = try [header, body].map { String(decoding: try JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]), as: UTF8.self) }
        (file, beginning) = (folder.appendingPathComponent("\(name)-\(incident).ips"), parts[0] + "\n" + parts[1].dropLast())
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        Self.removeOldReports(of: name, in: folder)
    }

    private static func removeOldReports(of name: String, in folder: URL) {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []
        let reports = files.filter { $0.pathExtension == "ips" && $0.lastPathComponent.hasPrefix(name + "-") }.map { file in
            let values = try? file.resourceValues(forKeys: keys)
            return (file: file, date: values?.fileSize == 0 ? .distantPast : values?.contentModificationDate ?? .distantPast)
        }
        for old in reports.sorted(by: { $0.date > $1.date }).dropFirst(CrashReportStore.maxReports) { try? FileManager.default.removeItem(at: old.file) }
    }
}
