import Foundation
import TelegramRust
#if os(Windows)
import WinSDK
#endif

package enum ExportFiles {}

final class ExportLock {
    private let lock = NSLock()
    private var handle: UInt64

    init(_ path: String, creates: Bool) throws {
        let input = Array(path.utf8)
        guard let id = telegram_export_lock_open(creates ? 1 : 0, input, input.count).object else {
            throw ExportArchiveError.io(operation: "create", path: path, code: EIO)
        }
        guard let status = telegram_export_lock_status(id, [], 0).bytes else {
            _ = loom_bridge_free(id)
            throw ExportArchiveError.io(operation: "create", path: path, code: EIO)
        }
        if status.first != 0 {
            _ = loom_bridge_free(id)
            var offset = 0
            throw ExportWire.decodeError(status, at: &offset)
        }
        self.handle = id
    }

    deinit {
        release()
    }

    static func isFree(_ path: String) -> Bool {
        let input = Array(path.utf8)
        var out: [UInt8] = [0]
        guard telegram_export_lock_is_free(0, input, input.count, &out, 1) == TELEGRAM_RUST_DONE else {
            return false
        }
        return out[0] != 0
    }

    func discard(_ directory: URL) {
        lock.lock()
        let id = handle
        handle = 0
        lock.unlock()
        guard id != 0 else { return }
        let input = Array(directory.path.utf8)
        var out: [UInt8] = [0]
        _ = telegram_export_lock_discard(id, input, input.count, &out, 1)
        _ = loom_bridge_free(id)
    }

    private func release() {
        lock.lock()
        let id = handle
        handle = 0
        lock.unlock()
        if id != 0 {
            _ = loom_bridge_free(id)
        }
    }
}

#if os(Windows)
final class ExportFile {
    fileprivate var handle: HANDLE?

    convenience init(reading path: String) throws {
        let flags = DWORD(FILE_ATTRIBUTE_NORMAL) | DWORD(FILE_FLAG_OPEN_REPARSE_POINT)
        let sharing = DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE)
        guard let handle = CreateFileW(ExportFiles.extendedPath(path), GENERIC_READ, sharing, nil, DWORD(OPEN_EXISTING), flags, nil), handle != INVALID_HANDLE_VALUE else {
            throw ExportArchiveError.io(operation: "open", path: path, code: ExportFiles.code(GetLastError()))
        }
        self.init(handle)
    }

    private init(_ handle: HANDLE?) {
        self.handle = handle
    }

    deinit {
        _ = close()
    }

    func close() -> Int32 {
        guard let open = handle else { return 0 }
        handle = nil
        return CloseHandle(open) ? 0 : ExportFiles.code(GetLastError())
    }
}

extension ExportFiles {
    private static let publishRetries = 20
    private static let publishRetryDelay: TimeInterval = 0.1

    private static func retryingBusy(_ body: () -> Bool) {
        for attempt in 0 ... publishRetries {
            if body() { return }
            if attempt < publishRetries { Thread.sleep(forTimeInterval: publishRetryDelay) }
        }
    }

    static func code(_ error: Error) -> Int32 {
        if let underlying = (error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError {
            let value = Int32(truncatingIfNeeded: underlying.code)
            return underlying.domain == NSPOSIXErrorDomain ? value : code(DWORD(bitPattern: value))
        }
        if let raw = windowsCode(error) { return code(raw) }
        if let cocoa = error as? CocoaError {
            switch cocoa.code {
            case .fileNoSuchFile, .fileReadNoSuchFile: return ENOENT
            case .fileReadNoPermission, .fileWriteNoPermission: return EACCES
            case .fileWriteVolumeReadOnly: return EROFS
            case .fileWriteOutOfSpace: return ENOSPC
            case .fileWriteFileExists: return EEXIST
            case .fileReadInvalidFileName, .fileWriteInvalidFileName: return EINVAL
            default: break
            }
        }
        return EIO
    }

    static func code(_ error: DWORD) -> Int32 {
        switch Int32(bitPattern: error) {
        case ERROR_SUCCESS: return 0
        case ERROR_FILE_NOT_FOUND, ERROR_PATH_NOT_FOUND, ERROR_INVALID_DRIVE, ERROR_BAD_NETPATH, ERROR_BAD_NET_NAME, ERROR_NOT_READY: return ENOENT
        case ERROR_ACCESS_DENIED: return EACCES
        case ERROR_WRITE_PROTECT: return EROFS
        case ERROR_DISK_FULL, ERROR_HANDLE_DISK_FULL, ERROR_DISK_QUOTA_EXCEEDED: return ENOSPC
        case ERROR_ALREADY_EXISTS, ERROR_FILE_EXISTS: return EEXIST
        case ERROR_DIR_NOT_EMPTY: return ENOTEMPTY
        case ERROR_DIRECTORY: return ENOTDIR
        case ERROR_SHARING_VIOLATION, ERROR_LOCK_VIOLATION: return EBUSY
        case ERROR_FILENAME_EXCED_RANGE: return ENAMETOOLONG
        case ERROR_INVALID_NAME, ERROR_BAD_PATHNAME: return EINVAL
        default: return EIO
        }
    }

    static func windowsCode(_ error: Error) -> DWORD? {
        guard let raw = (error as NSError).userInfo[NSUnderlyingErrorKey] else { return nil }
        if let underlying = raw as? NSError {
            return underlying.domain == NSPOSIXErrorDomain ? nil : DWORD(bitPattern: Int32(truncatingIfNeeded: underlying.code))
        }
        for child in Mirror(reflecting: raw).children where child.label == "code" {
            if let value = child.value as? DWORD { return value }
            if let value = child.value as? Int { return DWORD(bitPattern: Int32(truncatingIfNeeded: value)) }
        }
        return nil
    }

    static func isAbsolute(_ path: String) -> Bool {
        let start = Array(path.utf16.prefix(3))
        let separators = Array("/\\".utf16)
        guard start.count == 3, separators.contains(start[2]) || separators.contains(start[0]) else { return false }
        let isDrive = start[1] == 0x3a && (0x41 ... 0x5a).contains(start[0] & ~0x20)
        return isDrive || (separators.contains(start[0]) && separators.contains(start[1]))
    }

    static func isValidName(_ name: String) -> Bool {
        !name.utf16.contains { $0 < 0x20 || Array("/\\:*?\"<>|".utf16).contains($0) }
    }

    private static func nativePath(_ path: String) -> String {
        var buffer = [UInt16](repeating: 0, count: 1 << 15)
        let length = Int(GetFullPathNameW(Array(path.utf16) + [0], DWORD(buffer.count), &buffer, nil))
        let full = length > 0 && length < buffer.count ? String(decoding: buffer[..<length], as: UTF16.self) : path
        if full.hasPrefix("\\\\?\\") || full.hasPrefix("\\\\.\\") { return full }
        if full.hasPrefix("\\\\") { return "\\\\?\\UNC\\" + full.dropFirst(2) }
        return "\\\\?\\" + full
    }

    static func extendedPath(_ path: String) -> [UInt16] {
        Array(nativePath(path).utf16) + [0]
    }

    package static func openForWriting(to url: URL) throws -> FileHandle {
        try FileHandle(forWritingTo: URL(fileURLWithPath: nativePath(url.path)))
    }

    package static func writeUTF8(_ string: String, to handle: FileHandle) throws {
        try writeBytes(Array(string.utf8), to: handle)
    }

    package static func writeBytes(_ bytes: [UInt8], to handle: FileHandle) throws {
        try handle.write(contentsOf: Data(bytes))
    }

    static func makeDirectory(_ path: String, isPrivate: Bool) -> Int32 {
        CreateDirectoryW(extendedPath(path), nil) ? 0 : code(GetLastError())
    }

    static func exclusiveRename(_ source: String, _ destination: String) -> Int32 {
        let from = extendedPath(source), to = extendedPath(destination)
        var status: Int32 = EACCES
        retryingBusy {
            if MoveFileExW(from, to, 0) {
                status = 0
                return true
            }
            status = code(GetLastError())
            guard status == EACCES || status == EBUSY else { return true }
            if GetFileAttributesW(to) != INVALID_FILE_ATTRIBUTES {
                status = EEXIST
                return true
            }
            return false
        }
        return status
    }

    static func publishFallback(from _: String, to _: String, code: Int32) -> Int32 { code }

    static func availableCapacity(_ url: URL) -> Int64? {
        var available = ULARGE_INTEGER()
        guard GetDiskFreeSpaceExW(extendedPath(url.path), &available, nil, nil) else { return nil }
        return Int64(clamping: available.QuadPart)
    }
}
#else
extension ExportFiles {
    package static func openForWriting(to url: URL) throws -> FileHandle {
        try FileHandle(forWritingTo: url)
    }

    package static func writeUTF8(_ string: String, to handle: FileHandle) throws {
        try writeBytes(Array(string.utf8), to: handle)
    }

    package static func writeBytes(_ bytes: [UInt8], to handle: FileHandle) throws {
        var pending = bytes
        while !pending.isEmpty {
            var written = 0
            while true {
                let result = Foundation.write(handle.fileDescriptor, pending, pending.count)
                if result >= 0 {
                    written = result
                    break
                }
                if errno != EINTR {
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                }
            }
            guard written > 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(EIO))
            }
            pending.removeFirst(written)
        }
    }

    static func publishFallback(from source: String, to destination: String, code: Int32) -> Int32 {
        guard code == ENOTSUP || code == EINVAL else { return code }
        guard mkdir(destination, 0o700) == 0 else { return errno }
        guard rename(source, destination) == 0 else {
            let result = errno
            _ = rmdir(destination)
            return result
        }
        return 0
    }

    #if os(Linux) || os(Android)
    static func exclusiveRename(_ source: String, _ destination: String) -> Int32 { ENOTSUP }

    static func availableCapacity(_ url: URL) -> Int64? {
        var info = statvfs()
        guard statvfs(url.path, &info) == 0 else { return nil }
        let (bytes, overflow) = UInt64(info.f_bavail).multipliedReportingOverflow(by: UInt64(info.f_frsize))
        guard !overflow else { return Int64.max }
        return bytes > UInt64(Int64.max) ? Int64.max : Int64(bytes)
    }
    #else
    static func exclusiveRename(_ source: String, _ destination: String) -> Int32 {
        renamex_np(source, destination, UInt32(RENAME_EXCL)) == 0 ? 0 : errno
    }

    static func availableCapacity(_ url: URL) -> Int64? {
        let fresh = URL(fileURLWithPath: url.path, isDirectory: true)
        if let values = try? fresh.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]), let value = values.volumeAvailableCapacityForImportantUsage, value > 0 {
            return value
        }
        if let values = try? fresh.resourceValues(forKeys: [.volumeAvailableCapacityKey]), let value = values.volumeAvailableCapacity {
            return Int64(value)
        }
        return nil
    }
    #endif
}
#endif
