import Foundation

public final class WidgetLibrary {
    public static let maxBundleBytes = 4 * 1024 * 1024

    private let directory: URL?
    private let lock = NSLock()

    public init(directory: URL?) {
        self.directory = directory
    }

    public var names: [String] {
        lock.lock()
        defer { lock.unlock() }
        guard let directory, let files = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else {
            return []
        }
        return files.filter { $0.hasSuffix(".tar.gz") }.map { String($0.dropLast(".tar.gz".count)) }.filter(GuestWidgets.isValidName).sorted()
    }

    public func bundle(_ name: String) -> Data? {
        guard GuestWidgets.isValidName(name), let directory else {
            return nil
        }
        lock.lock()
        defer { lock.unlock() }
        return try? Data(contentsOf: directory.appendingPathComponent("\(name).tar.gz"))
    }

    @discardableResult
    public func save(_ name: String, bundle: Data) -> Bool {
        guard GuestWidgets.isValidName(name), let directory, !bundle.isEmpty, bundle.count <= WidgetLibrary.maxBundleBytes, bundle.starts(with: [0x1f, 0x8b]) else {
            return false
        }
        lock.lock()
        defer { lock.unlock() }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try bundle.write(to: directory.appendingPathComponent("\(name).tar.gz"), options: .atomic)
            return true
        } catch {
            return false
        }
    }
}
