import Foundation

public final class Journal {
    public static let maxBytes: UInt64 = 5 * 1024 * 1024

    private let queue = DispatchQueue(label: "agent-harness.journal")
    private let url: URL?
    private let limit: UInt64
    private var handle: FileHandle?
    private var size: UInt64 = 0
    private let formatter: ISO8601DateFormatter

    public init(url: URL?, maxBytes: UInt64 = Journal.maxBytes) {
        formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        self.url = url
        self.limit = maxBytes
        open()
        if size > limit {
            rotate()
        }
    }

    public static func previous(_ url: URL) -> URL {
        return url.deletingPathExtension().appendingPathExtension("1.\(url.pathExtension)")
    }

    private func open() {
        guard let url else {
            return
        }
        let fd = Darwin.open(url.path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o600)
        if fd >= 0 {
            fchmod(fd, 0o600)
        }
        chmod(Journal.previous(url).path, 0o600)
        handle = fd >= 0 ? FileHandle(fileDescriptor: fd, closeOnDealloc: true) : nil
        size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? UInt64) ?? 0
    }

    private func rotate() {
        guard let url else {
            return
        }
        try? handle?.close()
        handle = nil
        let previous = Journal.previous(url)
        try? FileManager.default.removeItem(at: previous)
        try? FileManager.default.moveItem(at: url, to: previous)
        open()
    }

    public func log(_ channel: String, _ message: String) {
        let data = Data("\(formatter.string(from: Date())) [\(channel)] \(message)\n".utf8)
        queue.async { [weak self] in
            try? FileHandle.standardOutput.write(contentsOf: data)
            guard let self, let handle = self.handle else {
                return
            }
            if (try? handle.write(contentsOf: data)) != nil {
                self.size += UInt64(data.count)
            }
            if self.size > self.limit {
                self.rotate()
            }
        }
    }

    public func flush() {
        queue.sync {}
    }
}
