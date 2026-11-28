import Foundation

public final class InstanceLock {
    public let url: URL
    private var descriptor: Int32 = -1

    public init(url: URL) {
        self.url = url
    }

    public static func forHarness(_ paths: HarnessPaths = HarnessPaths()) -> InstanceLock {
        return InstanceLock(url: paths.root.appendingPathComponent("harness.lock"))
    }

    public var isHeld: Bool {
        return descriptor >= 0
    }

    public func acquire(waiting timeout: TimeInterval = 0) -> Bool {
        guard descriptor < 0 else {
            return true
        }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fd = open(url.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else {
            return false
        }
        let deadline = Date().addingTimeInterval(timeout)
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            guard Date() < deadline else {
                close(fd)
                return false
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        ftruncate(fd, 0)
        let pid = Data("\(getpid())\n".utf8)
        pid.withUnsafeBytes { _ = write(fd, $0.baseAddress, $0.count) }
        descriptor = fd
        return true
    }

    public var owner: pid_t? {
        guard let text = try? String(contentsOf: url, encoding: .utf8), let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return nil
        }
        return pid
    }

    public func release() {
        guard descriptor >= 0 else {
            return
        }
        flock(descriptor, LOCK_UN)
        close(descriptor)
        descriptor = -1
    }

    deinit {
        release()
    }
}
