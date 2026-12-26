import Foundation
import CrashSignalMarker
import PlatformServices

private let instantCrashInterval: Double = 15

private func crashMarkerPath(_ folder: String) -> String { folder + "/" + "crashhandler-signal" }

public struct CrashMarker: Equatable {
    public let signal: Int32, elapsed: Double
    public let bundleVersion, queueLabel, threadName: String?, timestamp: Int32
    public var isInstantCrash: Bool { elapsed < instantCrashInterval }
}

public func armCrashMarker(folder: String) {
    armCrashSignalMarker(crashMarkerPath(folder), Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "")
    #if os(Windows)
    DispatchQueue.global(qos: .userInitiated).async { _ = isCrashReportArmed }
    #endif
}

public func disarmCrashMarker() { disarmCrashSignalMarker() }

public func readCrashMarker(folder: String) -> CrashMarker? {
    let path = crashMarkerPath(folder)
    guard let data = PlatformFiles.contents(URL(fileURLWithPath: path)) else { return nil }
    let modified = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date ?? Date()
    return parseCrashMarker(String(decoding: data, as: UTF8.self), timestamp: Int32(clamping: Int64(modified.timeIntervalSince1970)))
}

private func parseCrashMarker(_ contents: String, timestamp: Int32) -> CrashMarker? {
    let lines = contents.split(separator: "\n", omittingEmptySubsequences: false)
    guard let first = lines.first else { return nil }
    let header = first.split(separator: " ")
    guard header.count >= 2, let signal = Int32(header[0]), let elapsed = Double(header[1]) else { return nil }
    func value(_ key: String) -> String? { lines.dropFirst().last { $0.hasPrefix(key + " ") && $0.count > key.count + 1 }.map { String($0.dropFirst(key.count + 1)) } }
    return CrashMarker(signal: signal, elapsed: elapsed, bundleVersion: value("bundle"), queueLabel: value("queue"), threadName: value("thread"), timestamp: timestamp)
}

public func takeCrashMarker(folder: String, log: (String) -> Void) -> CrashMarker? {
    let marker = readCrashMarker(folder: folder)
    clearCrashMarker(folder: folder)
    guard let marker else { return nil }
    log("the previous run crashed: signal \(marker.signal) after \(marker.elapsed) s, build \(marker.bundleVersion ?? "unknown"), queue \(marker.queueLabel ?? "unknown"), thread \(marker.threadName ?? "unnamed")")
    if marker.isInstantCrash {
        log("crashed on the previous launch, showing recovery")
        disarmCrashMarker()
    }
    return marker
}

public func clearCrashMarker(folder: String) {
    PlatformFiles.remove(URL(fileURLWithPath: folder + "/crashhandler"))
    PlatformFiles.remove(URL(fileURLWithPath: crashMarkerPath(folder)))
}
