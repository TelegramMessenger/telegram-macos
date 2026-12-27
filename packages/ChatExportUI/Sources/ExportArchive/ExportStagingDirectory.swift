import Foundation
import TelegramRust

public final class ExportStagingDirectory {
    public let url: URL
    public let name: String

    private let lock = NSLock()
    private var handle: UInt64

    private init(handle: UInt64, url: URL, name: String) {
        self.handle = handle
        self.url = url
        self.name = name
    }

    deinit {
        remove()
    }

    static func excludeFromBackup(_ root: URL) {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutableRoot = root
        try? mutableRoot.setResourceValues(values)
    }

    public static func create(in root: URL) throws -> ExportStagingDirectory {
        var input: [UInt8] = []
        let pool = (try? ExportPassword.secureRandomBytes(64)) ?? []
        ExportWire.appendBytes(pool, to: &input)
        input.append(contentsOf: root.path.utf8)
        guard let id = telegram_export_staging_create(0, input, input.count).object else {
            throw ExportArchiveError.io(operation: "mkdir", path: root.path, code: EIO)
        }
        guard let info = telegram_export_staging_info(id, [], 0).bytes, !info.isEmpty else {
            _ = loom_bridge_free(id)
            throw ExportArchiveError.io(operation: "mkdir", path: root.path, code: EIO)
        }
        if info[0] != 0 {
            _ = loom_bridge_free(id)
            var offset = 0
            throw ExportWire.decodeError(info, at: &offset)
        }
        var offset = 1
        let path = ExportWire.readString(info, at: &offset)
        let name = ExportWire.readString(info, at: &offset)
        excludeFromBackup(root)
        return ExportStagingDirectory(handle: id, url: URL(fileURLWithPath: path, isDirectory: true), name: name)
    }

    public func remove() {
        lock.lock()
        let id = handle
        handle = 0
        lock.unlock()
        guard id != 0 else { return }
        var out: [UInt8] = [0]
        _ = telegram_export_staging_remove(id, [], 0, &out, 1)
        _ = loom_bridge_free(id)
    }

    static func isStagingName(_ name: String) -> Bool {
        let input = Array(name.utf8)
        var out: [UInt8] = [0]
        guard telegram_export_name_check(1, input, input.count, &out, 1) == TELEGRAM_RUST_DONE else {
            return false
        }
        return out[0] != 0
    }

    @discardableResult
    public static func sweep(root: URL, now: Date = Date()) -> [String] {
        var input: [UInt8] = []
        ExportWire.appendU64(now.timeIntervalSince1970.bitPattern, to: &input)
        let pool = (try? ExportPassword.secureRandomBytes(512)) ?? []
        ExportWire.appendBytes(pool, to: &input)
        input.append(contentsOf: root.path.utf8)
        guard let bytes = telegram_export_sweep(1, input, input.count).bytes, bytes.count >= 4 else {
            return []
        }
        var offset = 0
        let count = Int(ExportWire.readU32(bytes, at: &offset))
        var names: [String] = []
        names.reserveCapacity(count)
        for _ in 0 ..< count {
            names.append(ExportWire.readString(bytes, at: &offset))
        }
        return names
    }
}
