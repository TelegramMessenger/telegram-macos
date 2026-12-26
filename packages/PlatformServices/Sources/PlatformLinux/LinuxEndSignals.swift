import Dispatch
import Foundation

enum LinuxEndSignals {
    static let all = [SIGTERM, SIGHUP, SIGINT]
    private static let pipe = Pipe()
    private static var output: Int32 = -1
    private static var end: () -> Void = {}
    private static var caught: UInt64 = 0

    static func follow(_ handler: @escaping () -> Void) {
        end = handler
        output = pipe.fileHandleForWriting.fileDescriptor
        pipe.fileHandleForReading.readabilityHandler = {
            guard !$0.availableData.isEmpty else { return }
            DispatchQueue.main.async { end() }
        }
        let ignored = ignoredSignals()
        caught = all.filter { ignored >> UInt64($0 - 1) & 1 == 0 }.reduce(0) { $0 | 1 << UInt64($1 - 1) }
        for number in all where caught >> UInt64(number - 1) & 1 == 1 {
            signal(number) { _ in
                let error = errno
                if LinuxEndSignals.caught >> UInt64(SIGTERM - 1) & 1 == 1 { signal(SIGTERM, SIG_DFL) }
                if LinuxEndSignals.caught >> UInt64(SIGHUP - 1) & 1 == 1 { signal(SIGHUP, SIG_DFL) }
                if LinuxEndSignals.caught >> UInt64(SIGINT - 1) & 1 == 1 { signal(SIGINT, SIG_DFL) }
                var byte: UInt8 = 1
                _ = write(LinuxEndSignals.output, &byte, 1)
                errno = error
            }
        }
    }

    private static func ignoredSignals() -> UInt64 {
        let status = (try? String(contentsOfFile: "/proc/self/status", encoding: .utf8)) ?? ""
        return status.split(separator: "\n").first { $0.hasPrefix("SigIgn:") }.flatMap { UInt64($0.dropFirst(7).trimmingCharacters(in: .whitespaces), radix: 16) } ?? 0
    }
}
