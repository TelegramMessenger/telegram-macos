import Foundation
#if os(Windows)
import WinSDK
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

enum ExportFiles {
    #if os(Windows)
    static let diskFullCodes = [ENOSPC]
    private static let publishRetries = 20
    private static let publishRetryDelay: TimeInterval = 0.1
    #else
    static let diskFullCodes = [ENOSPC, EDQUOT]
    #endif

    static func code(_ error: Error) -> Int32 {
        #if os(Windows)
        if let underlying = (error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError {
            let value = Int32(truncatingIfNeeded: underlying.code)
            return underlying.domain == NSPOSIXErrorDomain ? value : code(DWORD(bitPattern: value))
        }
        if let raw = windowsCode(error) {
            return code(raw)
        }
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
        #else
        let underlying = (error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError
        return Int32(truncatingIfNeeded: underlying?.code ?? Int(EIO))
        #endif
    }

    static func isAbsolute(_ path: String) -> Bool {
        #if os(Windows)
        let start = Array(path.utf16.prefix(3))
        let separators = Array("/\\".utf16)
        guard start.count == 3, separators.contains(start[2]) || separators.contains(start[0]) else {
            return false
        }
        let isDrive = start[1] == 0x3a && (0x41 ... 0x5a).contains(start[0] & ~0x20)
        return isDrive || (separators.contains(start[0]) && separators.contains(start[1]))
        #else
        return path.hasPrefix("/")
        #endif
    }

    static func isValidName(_ name: String) -> Bool {
        #if os(Windows)
        return !name.utf16.contains { $0 < 0x20 || Array("/\\:*?\"<>|".utf16).contains($0) }
        #else
        return !name.contains("/")
        #endif
    }

    static func info(_ path: String, operation: String = "stat", followsLinks: Bool = false) throws -> ExportFileInfo {
        #if os(Windows)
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
        #else
        var info = stat()
        guard (followsLinks ? stat(path, &info) : lstat(path, &info)) == 0 else {
            throw ExportArchiveError.io(operation: operation, path: path, code: errno)
        }
        #if os(Linux)
        let modified = info.st_mtim.tv_sec
        #else
        let modified = info.st_mtimespec.tv_sec
        #endif
        let type = info.st_mode & S_IFMT
        return ExportFileInfo(kind: type == S_IFDIR ? .directory : (type == S_IFREG ? .file : .other), size: UInt64(max(0, info.st_size)),
                              modified: Date(timeIntervalSince1970: TimeInterval(modified)), isOwned: info.st_uid == getuid())
        #endif
    }

    static func makeDirectory(_ path: String, isPrivate: Bool) -> Int32 {
        #if os(Windows)
        return CreateDirectoryW(extendedPath(path), nil) ? 0 : code(GetLastError())
        #else
        return mkdir(path, isPrivate ? 0o700 : 0o755) == 0 ? 0 : errno
        #endif
    }

    static func restrictToOwner(_ path: String) -> Int32 {
        #if os(Windows)
        return 0
        #else
        var info = stat()
        guard lstat(path, &info) == 0 else {
            return errno
        }
        return info.st_mode & 0o777 == 0o700 || chmod(path, 0o700) == 0 ? 0 : errno
        #endif
    }

    static func remove(_ path: String) -> Int32 {
        #if os(Windows)
        return DeleteFileW(extendedPath(path)) ? 0 : code(GetLastError())
        #else
        return unlink(path) == 0 ? 0 : errno
        #endif
    }

    static func exclusiveRename(_ source: String, _ destination: String) -> Int32 {
        #if os(Windows)
        let from = extendedPath(source)
        let to = extendedPath(destination)
        for attempt in 0 ... publishRetries {
            if MoveFileExW(from, to, 0) {
                return 0
            }
            let result = code(GetLastError())
            guard result == EACCES || result == EBUSY, attempt < publishRetries else {
                return result
            }
            if GetFileAttributesW(to) != INVALID_FILE_ATTRIBUTES {
                return EEXIST
            }
            Thread.sleep(forTimeInterval: publishRetryDelay)
        }
        return EACCES
        #else
        #if os(Linux)
        return ENOTSUP
        #else
        if renamex_np(source, destination, UInt32(RENAME_EXCL)) == 0 {
            return 0
        }
        return errno
        #endif
        #endif
    }

    #if os(Windows)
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
        guard let raw = (error as NSError).userInfo[NSUnderlyingErrorKey] else {
            return nil
        }
        if let underlying = raw as? NSError {
            guard underlying.domain != NSPOSIXErrorDomain else {
                return nil
            }
            return DWORD(bitPattern: Int32(truncatingIfNeeded: underlying.code))
        }
        for child in Mirror(reflecting: raw).children where child.label == "code" {
            if let value = child.value as? DWORD {
                return value
            }
            if let value = child.value as? Int {
                return DWORD(bitPattern: Int32(truncatingIfNeeded: value))
            }
        }
        return nil
    }

    static func extendedPath(_ path: String) -> [UInt16] {
        var buffer = [UInt16](repeating: 0, count: 1 << 15)
        let length = Int(GetFullPathNameW(Array(path.utf16) + [0], DWORD(buffer.count), &buffer, nil))
        let full = length > 0 && length < buffer.count ? Array(buffer[..<length]) : Array(path.utf16)
        let share = Array("\\\\".utf16)
        if full.starts(with: Array("\\\\?\\".utf16)) || full.starts(with: Array("\\\\.\\".utf16)) {
            return full + [0]
        }
        if full.starts(with: share) {
            return Array("\\\\?\\UNC\\".utf16) + full.dropFirst(share.count) + [0]
        }
        return Array("\\\\?\\".utf16) + full + [0]
    }

    private static func isLink(_ path: [UInt16]) -> Bool {
        var found = WIN32_FIND_DATAW()
        guard let search = FindFirstFileW(path, &found), search != INVALID_HANDLE_VALUE else {
            return true
        }
        FindClose(search)
        return found.dwReserved0 & 0x2000_0000 != 0
    }

    static func removeFolder(_ url: URL) {
        for _ in 0 ... publishRetries {
            do {
                return try FileManager.default.removeItem(at: url)
            } catch {
                guard code(error) == EBUSY else {
                    return
                }
                Thread.sleep(forTimeInterval: publishRetryDelay)
            }
        }
    }

    static func availableCapacity(_ url: URL) -> Int64? {
        var available = ULARGE_INTEGER()
        guard GetDiskFreeSpaceExW(extendedPath(url.path), &available, nil, nil) else {
            return nil
        }
        return Int64(clamping: available.QuadPart)
    }
    #endif
}

final class ExportFile {
    #if os(Windows)
    private var handle: HANDLE?
    #else
    private var descriptor: Int32
    #endif

    init(reading path: String) throws {
        #if os(Windows)
        handle = try ExportFile.open(path, operation: "open", access: GENERIC_READ, sharing: DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE), disposition: DWORD(OPEN_EXISTING))
        #else
        descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            throw ExportArchiveError.io(operation: "open", path: path, code: errno)
        }
        #endif
    }

    init(creating path: String) throws {
        #if os(Windows)
        handle = try ExportFile.open(path, operation: "create", access: DWORD(GENERIC_WRITE), sharing: 0, disposition: DWORD(CREATE_NEW))
        #else
        descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else {
            throw ExportArchiveError.io(operation: "create", path: path, code: errno)
        }
        #endif
    }

    deinit {
        _ = close()
    }

    func regularSize(_ path: String) throws -> UInt64 {
        #if os(Windows)
        var info = BY_HANDLE_FILE_INFORMATION()
        guard GetFileInformationByHandle(handle, &info) else {
            throw ExportArchiveError.io(operation: "stat", path: path, code: ExportFiles.code(GetLastError()))
        }
        guard info.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT) == 0 else {
            throw ExportArchiveError.invalidName(path)
        }
        return UInt64(info.nFileSizeHigh) << 32 | UInt64(info.nFileSizeLow)
        #else
        var info = stat()
        guard fstat(descriptor, &info) == 0 else {
            throw ExportArchiveError.io(operation: "stat", path: path, code: errno)
        }
        guard (info.st_mode & S_IFMT) == S_IFREG else {
            throw ExportArchiveError.invalidName(path)
        }
        return UInt64(max(0, info.st_size))
        #endif
    }

    func read(into buffer: inout [UInt8], count: Int) -> (count: Int, code: Int32) {
        #if os(Windows)
        var received: DWORD = 0
        guard ReadFile(handle, &buffer, DWORD(clamping: min(count, buffer.count)), &received, nil) else {
            return (0, ExportFiles.code(GetLastError()))
        }
        return (Int(received), 0)
        #else
        while true {
            let result = Foundation.read(descriptor, &buffer, count)
            if result >= 0 {
                return (result, 0)
            }
            if errno != EINTR {
                return (0, errno)
            }
        }
        #endif
    }

    func write(_ bytes: [UInt8]) -> (count: Int, code: Int32) {
        #if os(Windows)
        var written: DWORD = 0
        guard WriteFile(handle, bytes, DWORD(clamping: bytes.count), &written, nil) else {
            return (0, ExportFiles.code(GetLastError()))
        }
        return (Int(written), 0)
        #else
        while true {
            let result = Foundation.write(descriptor, bytes, bytes.count)
            if result >= 0 {
                return (result, 0)
            }
            if errno != EINTR {
                return (0, errno)
            }
        }
        #endif
    }

    func sync() -> Int32 {
        #if os(Windows)
        return FlushFileBuffers(handle) ? 0 : ExportFiles.code(GetLastError())
        #else
        return fsync(descriptor) == 0 ? 0 : errno
        #endif
    }

    func close() -> Int32 {
        #if os(Windows)
        guard let open = handle else {
            return 0
        }
        handle = nil
        return CloseHandle(open) ? 0 : ExportFiles.code(GetLastError())
        #else
        guard descriptor >= 0 else {
            return 0
        }
        let open = descriptor
        descriptor = -1
        return Foundation.close(open) == 0 ? 0 : errno
        #endif
    }

    #if os(Windows)
    fileprivate static func open(_ path: String, operation: String, access: DWORD, sharing: DWORD, disposition: DWORD) throws -> HANDLE {
        let flags = DWORD(FILE_ATTRIBUTE_NORMAL) | DWORD(FILE_FLAG_OPEN_REPARSE_POINT)
        guard let handle = CreateFileW(ExportFiles.extendedPath(path), access, sharing, nil, disposition, flags, nil), handle != INVALID_HANDLE_VALUE else {
            throw ExportArchiveError.io(operation: operation, path: path, code: ExportFiles.code(GetLastError()))
        }
        return handle
    }
    #endif
}

final class ExportLock {
    #if os(Windows)
    private var handle: HANDLE?
    #else
    private var descriptor: Int32
    #endif

    init(_ path: String, creates: Bool) throws {
        #if os(Windows)
        handle = try ExportFile.open(path, operation: "create", access: GENERIC_READ | DWORD(DELETE), sharing: 0, disposition: DWORD(creates ? CREATE_NEW : OPEN_EXISTING))
        #else
        descriptor = ExportLock.openLockedFile(path, flags: creates ? O_RDWR | O_CREAT | O_EXCL : O_RDONLY, mode: 0o600)
        guard descriptor >= 0 else {
            throw ExportArchiveError.io(operation: "create", path: path, code: errno)
        }
        #endif
    }

    deinit {
        release()
    }

    static func isFree(_ path: String) -> Bool {
        #if os(Windows)
        return (try? ExportLock(path, creates: false)) != nil
        #else
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            return false
        }
        defer {
            _ = close(descriptor)
        }
        return flock(descriptor, LOCK_EX | LOCK_NB) == 0
        #endif
    }

    func removeFile(_ path: String) -> Int32 {
        #if os(Windows)
        var disposition = FILE_DISPOSITION_INFO(DeleteFileA: 1)
        guard SetFileInformationByHandle(handle, FileDispositionInfo, &disposition, DWORD(MemoryLayout<FILE_DISPOSITION_INFO>.size)) else {
            return ExportFiles.code(GetLastError())
        }
        release()
        return 0
        #else
        return unlink(path) == 0 ? 0 : errno
        #endif
    }

    func discard(_ directory: URL) {
        #if os(Windows)
        release()
        ExportFiles.removeFolder(directory)
        #else
        try? FileManager.default.removeItem(at: directory)
        release()
        #endif
    }

    private func release() {
        #if os(Windows)
        if let open = handle {
            handle = nil
            CloseHandle(open)
        }
        #else
        if descriptor >= 0 {
            _ = close(descriptor)
            descriptor = -1
        }
        #endif
    }

    #if !os(Windows)
    private static func openLockedFile(_ path: String, flags: Int32, mode: mode_t) -> Int32 {
        #if os(Linux)
        let descriptor = open(path, flags | O_CLOEXEC, mode)
        guard descriptor >= 0 else {
            return -1
        }
        if flock(descriptor, LOCK_EX) == 0 {
            return descriptor
        }
        let code = errno
        _ = close(descriptor)
        errno = code
        return -1
        #else
        let descriptor = open(path, flags | O_EXLOCK | O_CLOEXEC, mode)
        if descriptor >= 0 {
            return descriptor
        }
        let code = errno
        guard code == ENOTSUP || code == EOPNOTSUPP else {
            errno = code
            return -1
        }
        return open(path, flags | O_CLOEXEC, mode)
        #endif
    }
    #endif
}
