import Foundation
#if os(Windows)
import WinSDK
#endif

enum DatabaseKeyFiles {
    enum Kind {
        case missing, file, directory, other
    }

    enum LockFailure: Error {
        case readOnly, unavailable
    }

    private static let maximumLength = 16384

    static func exists(_ url: URL) -> Bool {
        kind(url) != .missing
    }

    static func entries(_ directory: URL) -> [String]? {
        try? FileManager.default.contentsOfDirectory(atPath: directory.path)
    }

    static func save(_ bytes: [UInt8], to url: URL) -> Bool {
        let directory = url.deletingLastPathComponent()
        let temporary = directory.appendingPathComponent("\(url.lastPathComponent).writing-\(UUID().uuidString)", isDirectory: false)
        guard create(temporary, with: bytes) else { return false }
        guard contents(temporary) == bytes, move(temporary, over: url) else {
            remove(temporary)
            return false
        }
        _ = synchronize(directory)
        return true
    }
}

#if os(Windows)
extension DatabaseKeyFiles {
    private static let attempts = 40
    private static let retryDelay: TimeInterval = 0.05
    private static let shared = DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE)

    private static func nativePath(_ url: URL) -> [UInt16] {
        let path = Array(url.path.utf16) + [0]
        var buffer = [UInt16](repeating: 0, count: 1 << 15)
        let length = Int(GetFullPathNameW(path, DWORD(buffer.count), &buffer, nil))
        guard length > 0, length < buffer.count else { return path }
        let full = Array(buffer[..<length])
        let share = Array("\\\\".utf16)
        guard full.starts(with: share) else { return Array("\\\\?\\".utf16) + full + [0] }
        guard full.count > 2, full[2] != 0x3f, full[2] != 0x2e else { return full + [0] }
        return Array("\\\\?\\UNC\\".utf16) + full.dropFirst(share.count) + [0]
    }

    private static func open(_ path: [UInt16], access: DWORD, sharing: DWORD, disposition: Int32) -> HANDLE? {
        let handle = CreateFileW(path, access, sharing, nil, DWORD(disposition), DWORD(FILE_ATTRIBUTE_NORMAL | FILE_FLAG_OPEN_REPARSE_POINT), nil)
        return handle == INVALID_HANDLE_VALUE ? nil : handle
    }

    private static func retrying<R>(_ body: () -> R?, whenDenied: Bool = false) -> R? {
        for attempt in 1 ... attempts {
            if let result = body() { return result }
            let error = Int32(bitPattern: GetLastError())
            guard error == ERROR_SHARING_VIOLATION || error == ERROR_LOCK_VIOLATION || whenDenied && error == ERROR_ACCESS_DENIED, attempt < attempts else { break }
            Thread.sleep(forTimeInterval: retryDelay)
        }
        return nil
    }

    static func kind(_ url: URL) -> Kind {
        let attributes = GetFileAttributesW(nativePath(url))
        guard attributes != INVALID_FILE_ATTRIBUTES else {
            let error = Int32(bitPattern: GetLastError())
            let parent = url.deletingLastPathComponent()
            if error == ERROR_PATH_NOT_FOUND { return parent.path != url.path && kind(parent) == .file ? .other : .missing }
            return error == ERROR_FILE_NOT_FOUND ? .missing : .other
        }
        if attributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) != 0 { return .other }
        return attributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0 ? .directory : .file
    }

    static func contents(_ url: URL) -> [UInt8]? {
        guard kind(url) == .file else { return nil }
        let path = nativePath(url)
        guard let handle = retrying({ open(path, access: GENERIC_READ, sharing: shared, disposition: OPEN_EXISTING) }, whenDenied: true) else { return nil }
        defer { CloseHandle(handle) }
        var bytes = [UInt8]()
        var buffer = [UInt8](repeating: 0, count: maximumLength + 1)
        while true {
            var count: DWORD = 0
            guard ReadFile(handle, &buffer, DWORD(buffer.count), &count, nil) else { return nil }
            guard count > 0 else { return bytes }
            bytes += buffer[..<Int(count)]
            guard bytes.count <= maximumLength else { return nil }
        }
    }

    private static func create(_ url: URL, with bytes: [UInt8]) -> Bool {
        guard let handle = open(nativePath(url), access: DWORD(GENERIC_WRITE), sharing: 0, disposition: CREATE_NEW) else { return false }
        var remaining = bytes
        var complete = true
        while complete, !remaining.isEmpty {
            var count: DWORD = 0
            complete = WriteFile(handle, remaining, DWORD(clamping: remaining.count), &count, nil) && count > 0
            remaining.removeFirst(Int(count))
        }
        complete = complete && FlushFileBuffers(handle)
        complete = CloseHandle(handle) && complete
        if !complete { remove(url) }
        return complete
    }

    private static func move(_ source: URL, over destination: URL) -> Bool {
        let from = nativePath(source)
        let to = nativePath(destination)
        return retrying({ MoveFileExW(from, to, DWORD(MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) ? true : nil }, whenDenied: true) ?? false
    }

    @discardableResult static func remove(_ url: URL) -> Bool {
        let path = nativePath(url)
        return retrying({ DeleteFileW(path) ? true : nil }) ?? false
    }

    static func removeDirectory(_ url: URL) {
        _ = RemoveDirectoryW(nativePath(url))
    }

    static func makeDirectory(_ url: URL) -> Bool {
        CreateDirectoryW(nativePath(url), nil)
    }

    static func replace(_ file: URL, withDirectoryKeepingItAt kept: URL) -> Bool {
        guard move(file, over: kept) else { return false }
        guard makeDirectory(file) else {
            _ = move(kept, over: file)
            return false
        }
        return true
    }

    static func synchronize(_ directory: URL) -> Bool {
        kind(directory) == .directory
    }

    static func withExclusiveLock<R>(at url: URL, _ body: () -> R) throws -> R {
        let path = nativePath(url)
        guard let handle = retrying({ open(path, access: GENERIC_READ | DWORD(GENERIC_WRITE), sharing: shared, disposition: OPEN_ALWAYS) }) else {
            let error = Int32(bitPattern: GetLastError())
            throw error == ERROR_ACCESS_DENIED || error == ERROR_WRITE_PROTECT ? LockFailure.readOnly : LockFailure.unavailable
        }
        defer { CloseHandle(handle) }
        guard kind(url) == .file else { throw LockFailure.unavailable }
        var range = OVERLAPPED()
        guard LockFileEx(handle, DWORD(LOCKFILE_EXCLUSIVE_LOCK), 0, 1, 0, &range) else { throw LockFailure.unavailable }
        defer { UnlockFileEx(handle, 0, 1, 0, &range) }
        return body()
    }
}
#else
extension DatabaseKeyFiles {
    static func kind(_ url: URL) -> Kind {
        var attributes = stat()
        guard lstat(url.path, &attributes) == 0 else { return errno == ENOENT ? .missing : .other }
        switch attributes.st_mode & S_IFMT {
        case S_IFREG: return .file
        case S_IFDIR: return .directory
        default: return .other
        }
    }

    static func contents(_ url: URL) -> [UInt8]? {
        let descriptor = open(url.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var attributes = stat()
        guard fstat(descriptor, &attributes) == 0, attributes.st_mode & S_IFMT == S_IFREG, (0 ... maximumLength).contains(Int(attributes.st_size)) else { return nil }
        let length = Int(attributes.st_size)
        var bytes = [UInt8]()
        var buffer = [UInt8](repeating: 0, count: length + 1)
        while true {
            let count = read(descriptor, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count >= 0 else { return nil }
            guard count > 0 else { return bytes.count == length ? bytes : nil }
            bytes += buffer[..<count]
            guard bytes.count <= length else { return nil }
        }
    }

    private static func create(_ url: URL, with bytes: [UInt8]) -> Bool {
        let descriptor = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return false }
        var remaining = bytes
        var complete = true
        while complete, !remaining.isEmpty {
            let count = write(descriptor, remaining, remaining.count)
            if count < 0, errno == EINTR { continue }
            complete = count > 0
            remaining.removeFirst(max(count, 0))
        }
        complete = complete && flush(descriptor)
        close(descriptor)
        if !complete { remove(url) }
        return complete
    }

    private static func flush(_ descriptor: Int32) -> Bool {
        #if canImport(Darwin)
        return fcntl(descriptor, F_FULLFSYNC) == 0 || fsync(descriptor) == 0
        #else
        return fsync(descriptor) == 0
        #endif
    }

    private static func move(_ source: URL, over destination: URL) -> Bool {
        rename(source.path, destination.path) == 0
    }

    @discardableResult static func remove(_ url: URL) -> Bool {
        unlink(url.path) == 0
    }

    static func removeDirectory(_ url: URL) {
        rmdir(url.path)
    }

    static func makeDirectory(_ url: URL) -> Bool {
        mkdir(url.path, 0o700) == 0
    }

    static func replace(_ file: URL, withDirectoryKeepingItAt kept: URL) -> Bool {
        #if canImport(Darwin)
        guard makeDirectory(kept) else { return false }
        guard renamex_np(kept.path, file.path, UInt32(RENAME_SWAP)) == 0 else {
            removeDirectory(kept)
            return false
        }
        #else
        guard move(file, over: kept) else { return false }
        guard makeDirectory(file) else {
            _ = move(kept, over: file)
            return false
        }
        #endif
        return true
    }

    static func synchronize(_ directory: URL) -> Bool {
        let descriptor = open(directory.path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        return flush(descriptor)
    }

    static func withExclusiveLock<R>(at url: URL, _ body: () -> R) throws -> R {
        let descriptor = open(url.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw errno == EACCES || errno == EROFS ? LockFailure.readOnly : LockFailure.unavailable }
        defer { close(descriptor) }
        while flock(descriptor, LOCK_EX) != 0 {
            guard errno == EINTR else { throw LockFailure.unavailable }
        }
        defer { _ = flock(descriptor, LOCK_UN) }
        return body()
    }
}
#endif
