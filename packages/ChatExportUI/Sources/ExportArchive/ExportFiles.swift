import Foundation
#if os(Windows)
import WinSDK
#endif
#if !os(Windows)
private let readBytes: (Int32, UnsafeMutableRawPointer?, Int) -> Int = read
private let writeBytes: (Int32, UnsafeRawPointer?, Int) -> Int = write
private let closeFile: (Int32) -> Int32 = close
#endif

struct ExportFileInfo {
    enum Kind {
        case file, directory, other
    }

    let kind: Kind
    let size: UInt64
    let modified: Date
    let isOwned: Bool
}

package enum ExportFiles {}

final class ExportFile {
    fileprivate var handle: ExportHandle

    fileprivate init(_ handle: ExportHandle) {
        self.handle = handle
    }

    deinit {
        _ = close()
    }
}

final class ExportLock {
    fileprivate var handle: ExportHandle

    fileprivate init(_ handle: ExportHandle) {
        self.handle = handle
    }

    deinit {
        release()
    }
}

#if os(Windows)
private typealias ExportHandle = HANDLE?

extension ExportFiles {
    static let diskFullCodes = [ENOSPC]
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
        try handle.write(contentsOf: Data(string.utf8))
    }

    static func info(_ path: String, operation: String = "stat", followsLinks: Bool = false) throws -> ExportFileInfo {
        let native = extendedPath(path)
        var data = WIN32_FILE_ATTRIBUTE_DATA()
        guard GetFileAttributesExW(native, GetFileExInfoStandard, &data) else {
            throw ExportArchiveError.io(operation: operation, path: path, code: code(GetLastError()))
        }
        let kind: ExportFileInfo.Kind
        if !followsLinks, data.dwFileAttributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) != 0, isLink(native) {
            kind = .other
        } else {
            kind = data.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0 ? .directory : .file
        }
        let ticks = UInt64(data.ftLastWriteTime.dwHighDateTime) << 32 | UInt64(data.ftLastWriteTime.dwLowDateTime)
        return ExportFileInfo(kind: kind, size: UInt64(data.nFileSizeHigh) << 32 | UInt64(data.nFileSizeLow),
                              modified: Date(timeIntervalSince1970: Double(ticks) / 10_000_000 - 11_644_473_600), isOwned: true)
    }

    private static func isLink(_ path: [UInt16]) -> Bool {
        var found = WIN32_FIND_DATAW()
        guard let search = FindFirstFileW(path, &found), search != INVALID_HANDLE_VALUE else { return true }
        FindClose(search)
        return found.dwReserved0 & 0x2000_0000 != 0
    }

    static func makeDirectory(_ path: String, isPrivate: Bool) -> Int32 {
        CreateDirectoryW(extendedPath(path), nil) ? 0 : code(GetLastError())
    }

    static func restrictToOwner(_ path: String) -> Int32 { 0 }

    static func remove(_ path: String) -> Int32 {
        DeleteFileW(extendedPath(path)) ? 0 : code(GetLastError())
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

    @discardableResult
    static func removeFolder(_ url: URL) -> Bool {
        var removed = false
        retryingBusy {
            do {
                try FileManager.default.removeItem(at: url)
                removed = true
                return true
            } catch {
                return code(error) != EBUSY
            }
        }
        return removed
    }

    static func availableCapacity(_ url: URL) -> Int64? {
        var available = ULARGE_INTEGER()
        guard GetDiskFreeSpaceExW(extendedPath(url.path), &available, nil, nil) else { return nil }
        return Int64(clamping: available.QuadPart)
    }
}

extension ExportFile {
    convenience init(reading path: String) throws {
        self.init(try Self.open(path, operation: "open", access: GENERIC_READ, sharing: DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE), disposition: DWORD(OPEN_EXISTING)))
    }

    convenience init(creating path: String) throws {
        self.init(try Self.open(path, operation: "create", access: DWORD(GENERIC_WRITE), sharing: 0, disposition: DWORD(CREATE_NEW)))
    }

    fileprivate static func open(_ path: String, operation: String, access: DWORD, sharing: DWORD, disposition: DWORD) throws -> HANDLE {
        let flags = DWORD(FILE_ATTRIBUTE_NORMAL) | DWORD(FILE_FLAG_OPEN_REPARSE_POINT)
        guard let handle = CreateFileW(ExportFiles.extendedPath(path), access, sharing, nil, disposition, flags, nil), handle != INVALID_HANDLE_VALUE else {
            throw ExportArchiveError.io(operation: operation, path: path, code: ExportFiles.code(GetLastError()))
        }
        return handle
    }

    func regularSize(_ path: String) throws -> UInt64 {
        var info = BY_HANDLE_FILE_INFORMATION()
        guard GetFileInformationByHandle(handle, &info) else {
            throw ExportArchiveError.io(operation: "stat", path: path, code: ExportFiles.code(GetLastError()))
        }
        guard info.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT) == 0 else {
            throw ExportArchiveError.invalidName(path)
        }
        return UInt64(info.nFileSizeHigh) << 32 | UInt64(info.nFileSizeLow)
    }

    func read(into buffer: inout [UInt8], count: Int) -> (count: Int, code: Int32) {
        var received: DWORD = 0
        guard ReadFile(handle, &buffer, DWORD(clamping: min(count, buffer.count)), &received, nil) else {
            return (0, ExportFiles.code(GetLastError()))
        }
        return (Int(received), 0)
    }

    func write(_ bytes: [UInt8]) -> (count: Int, code: Int32) {
        var written: DWORD = 0
        guard WriteFile(handle, bytes, DWORD(clamping: bytes.count), &written, nil) else {
            return (0, ExportFiles.code(GetLastError()))
        }
        return (Int(written), 0)
    }

    func sync() -> Int32 {
        FlushFileBuffers(handle) ? 0 : ExportFiles.code(GetLastError())
    }

    func close() -> Int32 {
        guard let open = handle else { return 0 }
        handle = nil
        return CloseHandle(open) ? 0 : ExportFiles.code(GetLastError())
    }
}

extension ExportLock {
    convenience init(_ path: String, creates: Bool) throws {
        self.init(try ExportFile.open(path, operation: "create", access: GENERIC_READ | DWORD(DELETE), sharing: 0, disposition: DWORD(creates ? CREATE_NEW : OPEN_EXISTING)))
    }

    static func isFree(_ path: String) -> Bool {
        (try? ExportLock(path, creates: false)) != nil
    }

    func removeFile(_ path: String) -> Int32 {
        var disposition = FILE_DISPOSITION_INFO(DeleteFileA: 1)
        guard SetFileInformationByHandle(handle, FileDispositionInfo, &disposition, DWORD(MemoryLayout<FILE_DISPOSITION_INFO>.size)) else {
            return ExportFiles.code(GetLastError())
        }
        release()
        return 0
    }

    func discard(_ directory: URL) {
        release()
        ExportFiles.removeFolder(directory)
    }

    fileprivate func release() {
        guard let open = handle else { return }
        handle = nil
        CloseHandle(open)
    }
}
#else
private typealias ExportHandle = Int32

extension ExportFiles {
    static let diskFullCodes = [ENOSPC, EDQUOT]

    static func code(_ error: Error) -> Int32 {
        let underlying = (error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError
        return Int32(truncatingIfNeeded: underlying?.code ?? Int(EIO))
    }

    static func isAbsolute(_ path: String) -> Bool { path.hasPrefix("/") }
    static func isValidName(_ name: String) -> Bool { !name.contains("/") }

    package static func openForWriting(to url: URL) throws -> FileHandle {
        try FileHandle(forWritingTo: url)
    }

    package static func writeUTF8(_ string: String, to handle: FileHandle) throws {
        var pending = Array(string.utf8)
        while !pending.isEmpty {
            let result = ExportFile.retryEINTR { writeBytes(handle.fileDescriptor, pending, pending.count) }
            guard result.code == 0, result.count > 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(result.code == 0 ? EIO : result.code))
            }
            pending.removeFirst(result.count)
        }
    }

    static func info(_ path: String, operation: String = "stat", followsLinks: Bool = false) throws -> ExportFileInfo {
        var info = stat()
        guard (followsLinks ? stat(path, &info) : lstat(path, &info)) == 0 else {
            throw ExportArchiveError.io(operation: operation, path: path, code: errno)
        }
        let type = info.st_mode & S_IFMT
        return ExportFileInfo(kind: type == S_IFDIR ? .directory : (type == S_IFREG ? .file : .other), size: UInt64(max(0, info.st_size)),
                              modified: Date(timeIntervalSince1970: TimeInterval(modifiedTime(info))), isOwned: info.st_uid == getuid())
    }

    static func makeDirectory(_ path: String, isPrivate: Bool) -> Int32 {
        mkdir(path, isPrivate ? 0o700 : 0o755) == 0 ? 0 : errno
    }

    static func restrictToOwner(_ path: String) -> Int32 {
        var info = stat()
        guard lstat(path, &info) == 0 else { return errno }
        return info.st_mode & 0o777 == 0o700 || chmod(path, 0o700) == 0 ? 0 : errno
    }

    static func remove(_ path: String) -> Int32 {
        unlink(path) == 0 ? 0 : errno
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

    @discardableResult
    static func removeFolder(_ url: URL) -> Bool {
        (try? FileManager.default.removeItem(at: url)) != nil
    }

    #if os(Linux) || os(Android)
    private static func modifiedTime(_ info: stat) -> Int { info.st_mtim.tv_sec }

    static func exclusiveRename(_ source: String, _ destination: String) -> Int32 { ENOTSUP }

    static func availableCapacity(_ url: URL) -> Int64? {
        var info = statvfs()
        guard statvfs(url.path, &info) == 0 else { return nil }
        let (bytes, overflow) = UInt64(info.f_bavail).multipliedReportingOverflow(by: UInt64(info.f_frsize))
        guard !overflow else { return Int64.max }
        return bytes > UInt64(Int64.max) ? Int64.max : Int64(bytes)
    }

    fileprivate static func openLockedFile(_ path: String, flags: Int32, mode: mode_t) -> Int32 {
        let descriptor = open(path, flags | O_CLOEXEC, mode)
        guard descriptor >= 0 else { return -1 }
        if flock(descriptor, LOCK_EX) == 0 { return descriptor }
        let code = errno
        _ = close(descriptor)
        errno = code
        return -1
    }
    #else
    private static func modifiedTime(_ info: stat) -> Int { info.st_mtimespec.tv_sec }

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

    fileprivate static func openLockedFile(_ path: String, flags: Int32, mode: mode_t) -> Int32 {
        let descriptor = open(path, flags | O_EXLOCK | O_CLOEXEC, mode)
        if descriptor >= 0 { return descriptor }
        let code = errno
        guard code == ENOTSUP || code == EOPNOTSUPP else {
            errno = code
            return -1
        }
        return open(path, flags | O_CLOEXEC, mode)
    }
    #endif
}

extension ExportFile {
    convenience init(reading path: String) throws {
        self.init(try Self.openFile(path, operation: "open", flags: O_RDONLY | O_NOFOLLOW | O_CLOEXEC))
    }

    convenience init(creating path: String) throws {
        self.init(try Self.openFile(path, operation: "create", flags: O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode: 0o644))
    }

    private static func openFile(_ path: String, operation: String, flags: Int32, mode: mode_t = 0) throws -> Int32 {
        let descriptor = open(path, flags, mode)
        guard descriptor >= 0 else {
            throw ExportArchiveError.io(operation: operation, path: path, code: errno)
        }
        return descriptor
    }

    fileprivate static func retryEINTR(_ body: () -> Int) -> (count: Int, code: Int32) {
        while true {
            let result = body()
            if result >= 0 { return (result, 0) }
            if errno != EINTR { return (0, errno) }
        }
    }

    func regularSize(_ path: String) throws -> UInt64 {
        var info = stat()
        guard fstat(handle, &info) == 0 else {
            throw ExportArchiveError.io(operation: "stat", path: path, code: errno)
        }
        guard (info.st_mode & S_IFMT) == S_IFREG else {
            throw ExportArchiveError.invalidName(path)
        }
        return UInt64(max(0, info.st_size))
    }

    func read(into buffer: inout [UInt8], count: Int) -> (count: Int, code: Int32) {
        Self.retryEINTR { readBytes(handle, &buffer, count) }
    }

    func write(_ bytes: [UInt8]) -> (count: Int, code: Int32) {
        Self.retryEINTR { writeBytes(handle, bytes, bytes.count) }
    }

    func sync() -> Int32 { fsync(handle) == 0 ? 0 : errno }

    func close() -> Int32 {
        guard handle >= 0 else { return 0 }
        let open = handle
        handle = -1
        return closeFile(open) == 0 ? 0 : errno
    }
}

extension ExportLock {
    convenience init(_ path: String, creates: Bool) throws {
        let descriptor = ExportFiles.openLockedFile(path, flags: creates ? O_RDWR | O_CREAT | O_EXCL : O_RDONLY, mode: 0o600)
        guard descriptor >= 0 else {
            throw ExportArchiveError.io(operation: "create", path: path, code: errno)
        }
        self.init(descriptor)
    }

    static func isFree(_ path: String) -> Bool {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { return false }
        defer { _ = close(descriptor) }
        return flock(descriptor, LOCK_EX | LOCK_NB) == 0
    }

    func removeFile(_ path: String) -> Int32 {
        unlink(path) == 0 ? 0 : errno
    }

    func discard(_ directory: URL) {
        ExportFiles.removeFolder(directory)
        release()
    }

    fileprivate func release() {
        guard handle >= 0 else { return }
        _ = close(handle)
        handle = -1
    }
}
#endif
