import PlatformServices
import Foundation
import LoomUI

public enum NewsTraceMonitor {
    public static func installAtLaunch() {
        #if DEBUG
        guard NewsFeedTrace.enabled else { return }
        NewsFeedTrace.log("trace started at launch")
        #endif
    }

    @discardableResult
    public static func log(_ message: @autoclosure () -> String) -> Bool {
        #if DEBUG
        guard NewsFeedTrace.enabled else { return false }
        NewsFeedTrace.log(message())
        return true
        #else
        return false
        #endif
    }
}

enum NewsFeedTrace {
    static func ms(from start: TimeInterval, to end: TimeInterval = ProcessInfo.processInfo.systemUptime, digits: Int = 1) -> String {
        String(format: "%.\(digits)f", (end - start) * 1000)
    }

    #if DEBUG
    private static let file: FileHandle? = {
        guard let path = ProcessInfo.processInfo.environment["TG_NEWS_TRACE_FILE"], !path.isEmpty else { return nil }
        FileManager.default.createFile(atPath: path, contents: nil)
        return FileHandle(forWritingAtPath: path)
    }()
    private static let origin = ProcessInfo.processInfo.systemUptime
    private static let slowSection: TimeInterval = 0.008

    static var enabled: Bool { file != nil }

    static func log(_ message: @autoclosure () -> String) {
        guard let file else { return }
        let line = String(format: "%9.3f ", ProcessInfo.processInfo.systemUptime - origin) + message() + "\n"
        if let data = line.data(using: .utf8) {
            file.write(data)
        }
    }

    @discardableResult
    static func section<T>(_ tag: StaticString, _ body: () throws -> T) rethrows -> T {
        guard file != nil, Thread.isMainThread else { return try body() }
        let started = ProcessInfo.processInfo.systemUptime
        defer {
            let ended = ProcessInfo.processInfo.systemUptime
            if ended - started > slowSection { log("slow \(tag) \(ms(from: started, to: ended)) ms") }
        }
        return try body()
    }
    #else
    static let enabled = false

    @inline(__always) static func log(_ message: @autoclosure () -> String) {}

    @inline(__always) @discardableResult
    static func section<T>(_ tag: StaticString, _ body: () throws -> T) rethrows -> T {
        try body()
    }
    #endif
}
