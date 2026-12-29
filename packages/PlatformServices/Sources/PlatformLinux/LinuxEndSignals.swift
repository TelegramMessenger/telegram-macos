#if os(Linux)
import Foundation

enum LinuxEndSignals {
    static let all = [SIGTERM, SIGHUP, SIGINT]
    private static var end: () -> Void = {}
    private static var caught: UInt64 = 0
    private static var output: Int32 = -1
    static let reader: (input: Int32, output: Int32, source: DispatchSourceRead)? = {
        var fds: (Int32, Int32) = (0, 0)
        guard pipe2(&fds, O_CLOEXEC | O_NONBLOCK) == 0 else { return nil }
        let source = DispatchSource.makeReadSource(fileDescriptor: fds.0, queue: .main)
        source.setEventHandler {
            var byte: UInt8 = 0, received = false
            while read(fds.0, &byte, 1) > 0 { received = true }
            if received { end() }
        }
        source.resume()
        return (fds.0, fds.1, source)
    }()

    static func follow(_ handler: @escaping () -> Void) {
        guard let reader else { return }
        end = handler
        output = reader.output
        let ignored = signalMask("SigIgn") ?? 0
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

    static func signalMask(_ name: String) -> UInt64? {
        let status = (try? String(contentsOfFile: "/proc/self/status", encoding: .utf8)) ?? ""
        return status.split(separator: "\n").first { $0.hasPrefix(name + ":") }.flatMap { UInt64($0.dropFirst(name.count + 1).trimmingCharacters(in: .whitespaces), radix: 16) }
    }
}
#endif
