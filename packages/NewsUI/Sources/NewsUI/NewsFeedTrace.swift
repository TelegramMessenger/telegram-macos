import Foundation
import QuartzCore

enum NewsFeedTrace {
    #if DEBUG
    private static let file: FileHandle? = {
        guard let path = ProcessInfo.processInfo.environment["TG_NEWS_TRACE_FILE"], !path.isEmpty else { return nil }
        FileManager.default.createFile(atPath: path, contents: nil)
        return FileHandle(forWritingAtPath: path)
    }()
    private static let origin = CACurrentMediaTime()

    static var enabled: Bool { file != nil }

    static func log(_ message: @autoclosure () -> String) {
        guard let file else { return }
        let line = String(format: "%9.3f ", CACurrentMediaTime() - origin) + message() + "\n"
        if let data = line.data(using: .utf8) {
            file.write(data)
        }
    }
    #else
    static let enabled = false

    @inline(__always) static func log(_ message: @autoclosure () -> String) {}
    #endif
}
