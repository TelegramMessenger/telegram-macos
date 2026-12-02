import Foundation
import QuartzCore
import LoomCore

enum ChatHistoryTrace {
    #if DEBUG || LOOM_BENCH
    private static let file: FileHandle? = {
        guard let path = ProcessInfo.processInfo.environment["TG_HISTORY_TRACE_FILE"], !path.isEmpty else { return nil }
        FileManager.default.createFile(atPath: path, contents: nil)
        return FileHandle(forWritingAtPath: path)
    }()
    private static let printsToConsole = ProcessInfo.processInfo.environment["TG_HISTORY_ENGINE_TRACE"] != nil
    private static let origin = LoomTraceClock.origin

    static let enabled = file != nil || printsToConsole

    static func log(_ message: @autoclosure () -> String) {
        guard enabled else { return }
        let line = String(format: "%9.3f %@ ", CACurrentMediaTime() - origin, Thread.isMainThread ? "M" : "q") + message()
        if printsToConsole {
            print(line)
        }
        if let file, let data = (line + "\n").data(using: .utf8) {
            file.write(data)
        }
    }
    #else
    static let enabled = false

    @inline(__always) static func log(_ message: @autoclosure () -> String) {}
    #endif
}
