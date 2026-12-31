import Foundation
import LoomCore
import TelegramRust

public enum ChatHistoryTrace {
    @inline(__always) public static func mark(_ name: String) {
        #if os(Android)
        if ATrace_isEnabled() { ATrace_beginSection(name); ATrace_endSection() }
        #elseif DEBUG
        log(name)
        #endif
    }
    #if DEBUG
    private static let file: FileHandle? = {
        guard let path = ProcessInfo.processInfo.environment["TG_HISTORY_TRACE_FILE"], !path.isEmpty else { return nil }
        FileManager.default.createFile(atPath: path, contents: nil)
        return FileHandle(forWritingAtPath: path)
    }()
    private static let printsToConsole = ProcessInfo.processInfo.environment["TG_HISTORY_ENGINE_TRACE"] != nil
    public static let enabled = file != nil || printsToConsole
    public static func log(_ message: @autoclosure () -> String) {
        guard enabled else { return }
        let line = String(format: "%9.3f %@ ", ProcessInfo.processInfo.systemUptime - LoomTraceClock.origin, Thread.isMainThread ? "M" : "q") + message()
        if printsToConsole { print(line) }
        file?.write(Data((line + "\n").utf8))
    }
    #else
    public static let enabled = false
    @inline(__always) public static func log(_ message: @autoclosure () -> String) {}
    #endif
}
