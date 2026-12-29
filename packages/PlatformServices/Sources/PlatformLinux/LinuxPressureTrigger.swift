#if os(Linux)
import Foundation
import Glibc
import PlatformServices
@_silgen_name("pipe2") private func pipe2(_ pipes: inout (Int32, Int32), _ flags: Int32) -> Int32

final class LinuxPressureTrigger: PlatformObservation {
    private let stop: Int32
    private let lock = NSLock()
    private var isStopped = false

    init?(path: String, stall: String = "some 500000 10000000", fire: @escaping () -> Void) {
        let watched = open(path, O_RDWR | O_NONBLOCK | O_CLOEXEC), bytes = Array(stall.utf8) + [0]
        var pipes: (Int32, Int32) = (0, 0)
        guard watched >= 0, write(watched, bytes, bytes.count) == bytes.count, pipe2(&pipes, O_CLOEXEC) == 0 else {
            if watched >= 0 { close(watched) }
            return nil
        }
        stop = pipes.1
        let wake = pipes.0
        let thread = Thread {
            var fields = [pollfd(fd: watched, events: Int16(POLLPRI), revents: 0), pollfd(fd: wake, events: Int16(POLLIN), revents: 0)]
            while poll(&fields, 2, -1) >= 0 || errno == EINTR {
                if fields[1].revents != 0 || fields[0].revents & Int16(POLLERR | POLLHUP | POLLNVAL) != 0 { break }
                if fields[0].revents & Int16(POLLPRI) != 0 { fire() }
            }
            close(watched)
            close(wake)
        }
        thread.name = "org.telegram.LinuxPressureTrigger"
        thread.qualityOfService = .utility
        thread.start()
    }

    deinit { cancel() }

    func cancel() {
        let first = lock.withLock { defer { isStopped = true }; return !isStopped }
        guard first else { return }
        close(stop)
    }

    static func ownGroupPath() -> String? {
        guard let text = try? String(contentsOfFile: "/proc/self/cgroup", encoding: .utf8),
              let line = text.split(separator: "\n").first(where: { $0.hasPrefix("0::/") }) else { return nil }
        let group = line.dropFirst(3)
        return group.split(separator: "/").contains("..") ? nil : "/sys/fs/cgroup" + group + "/memory.pressure"
    }
}
#endif
