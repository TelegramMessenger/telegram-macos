import Foundation
#if os(Windows)
import WinSDK
#endif

enum HiddenSpaceFiles {
    static func replace(_ url: URL, with data: Data) -> Bool {
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent)-\(UUID().uuidString)", isDirectory: false)
        guard create(temporary, with: data) else {
            return false
        }
        guard move(temporary, over: url) else {
            remove(temporary)
            return false
        }
        return true
    }
}

#if os(Windows)
extension HiddenSpaceFiles {
    private static let attempts = 40
    private static let retryDelay: TimeInterval = 0.05
    private static let shared = DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE)

    private static func nativePath(_ url: URL) -> [UInt16] {
        let path = Array(url.path.utf16) + [0]
        var buffer = [UInt16](repeating: 0, count: 1 << 15)
        let length = Int(GetFullPathNameW(path, DWORD(buffer.count), &buffer, nil))
        guard length > 0, length < buffer.count else {
            return path
        }
        let full = Array(buffer[..<length])
        let share = Array("\\\\".utf16)
        guard full.starts(with: share) else {
            return Array("\\\\?\\".utf16) + full + [0]
        }
        guard full.count > 2, full[2] != 0x3f, full[2] != 0x2e else {
            return full + [0]
        }
        return Array("\\\\?\\UNC\\".utf16) + full.dropFirst(share.count) + [0]
    }

    private static func open(_ path: [UInt16], access: DWORD, sharing: DWORD, disposition: Int32) -> HANDLE? {
        let handle = CreateFileW(path, access, sharing, nil, DWORD(disposition), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        return handle == INVALID_HANDLE_VALUE ? nil : handle
    }

    private static func retrying<R>(whenDenied: Bool = true, _ body: () -> R?) -> R? {
        for attempt in 1 ... attempts {
            if let result = body() {
                return result
            }
            let error = Int32(bitPattern: GetLastError())
            guard error == ERROR_SHARING_VIOLATION || error == ERROR_LOCK_VIOLATION || whenDenied && error == ERROR_ACCESS_DENIED, attempt < attempts else {
                break
            }
            Thread.sleep(forTimeInterval: retryDelay)
        }
        return nil
    }

    static func read(_ url: URL) -> Data? {
        let path = nativePath(url)
        guard let handle = retrying({ open(path, access: GENERIC_READ, sharing: shared, disposition: OPEN_EXISTING) }) else {
            return nil
        }
        defer {
            CloseHandle(handle)
        }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        while true {
            var count: DWORD = 0
            guard ReadFile(handle, &buffer, DWORD(buffer.count), &count, nil) else {
                return nil
            }
            guard count > 0 else {
                return data
            }
            data.append(contentsOf: buffer[..<Int(count)])
        }
    }

    private static func create(_ url: URL, with data: Data) -> Bool {
        let path = nativePath(url)
        guard let handle = open(path, access: DWORD(GENERIC_WRITE), sharing: 0, disposition: CREATE_NEW) else {
            return false
        }
        var remaining = [UInt8](data)
        var complete = true
        while complete, !remaining.isEmpty {
            var count: DWORD = 0
            complete = WriteFile(handle, remaining, DWORD(clamping: remaining.count), &count, nil) && count > 0
            remaining.removeFirst(Int(count))
        }
        complete = complete && FlushFileBuffers(handle)
        complete = CloseHandle(handle) && complete
        if !complete {
            remove(url)
        }
        return complete
    }

    static func move(_ source: URL, over destination: URL) -> Bool {
        let from = nativePath(source)
        let to = nativePath(destination)
        return retrying({ MoveFileExW(from, to, DWORD(MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) ? true : nil }) ?? false
    }

    private static func remove(_ url: URL) {
        let path = nativePath(url)
        _ = retrying(whenDenied: false, { DeleteFileW(path) ? true : nil })
    }

    static func syncDirectory(_ url: URL) {}

    static func withExclusiveLock<R>(at url: URL, _ body: () throws -> R) throws -> R {
        let path = nativePath(url)
        guard let handle = retrying(whenDenied: false, { open(path, access: GENERIC_READ | DWORD(GENERIC_WRITE), sharing: shared, disposition: OPEN_ALWAYS) }) else {
            throw HiddenSpaceError.lockUnavailable
        }
        defer {
            CloseHandle(handle)
        }
        var range = OVERLAPPED()
        guard LockFileEx(handle, DWORD(LOCKFILE_EXCLUSIVE_LOCK), 0, 1, 0, &range) else {
            throw HiddenSpaceError.lockUnavailable
        }
        defer {
            UnlockFileEx(handle, 0, 1, 0, &range)
        }
        return try body()
    }
}
#else
extension HiddenSpaceFiles {
    static func read(_ url: URL) -> Data? {
        return try? Data(contentsOf: url, options: [.uncached])
    }

    private static func create(_ url: URL, with data: Data) -> Bool {
        let descriptor = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else {
            return false
        }
        let complete = writeAllAndSync(descriptor, data)
        close(descriptor)
        if !complete {
            remove(url)
        }
        return complete
    }

    private static func writeAllAndSync(_ descriptor: Int32, _ data: Data) -> Bool {
        var remaining = [UInt8](data)
        while !remaining.isEmpty {
            let result = write(descriptor, remaining, remaining.count)
            if result > 0 {
                remaining.removeFirst(Swift.min(result, remaining.count))
            } else if result < 0 && errno == EINTR {
                continue
            } else {
                return false
            }
        }
        #if canImport(Darwin)
        return fcntl(descriptor, F_FULLFSYNC) == 0 || fsync(descriptor) == 0
        #else
        return fsync(descriptor) == 0
        #endif
    }

    static func move(_ source: URL, over destination: URL) -> Bool {
        return rename(source.path, destination.path) == 0
    }

    private static func remove(_ url: URL) {
        unlink(url.path)
    }

    static func syncDirectory(_ url: URL) {
        let descriptor = open(url.path, O_RDONLY | O_CLOEXEC)
        if descriptor >= 0 {
            _ = fsync(descriptor)
            close(descriptor)
        }
    }

    static func withExclusiveLock<R>(at url: URL, _ body: () throws -> R) throws -> R {
        let descriptor = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else {
            throw HiddenSpaceError.lockUnavailable
        }
        defer {
            close(descriptor)
        }
        while flock(descriptor, LOCK_EX) != 0 {
            guard errno == EINTR else {
                throw HiddenSpaceError.lockUnavailable
            }
        }
        defer {
            _ = flock(descriptor, LOCK_UN)
        }
        return try body()
    }
}
#endif
