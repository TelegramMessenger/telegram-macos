import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Android)
import Android
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#elseif os(Windows)
import WinSDK
#endif

public final class PlatformFileLock {
    public struct Unavailable: Error {}

    #if os(Windows)
    private let handle: HANDLE

    private init(_ handle: HANDLE) { self.handle = handle }

    deinit { CloseHandle(handle) }

    public static func hold(_ path: String) throws -> PlatformFileLock? {
        let sharing = DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE), attributes = DWORD(FILE_ATTRIBUTE_NORMAL | FILE_FLAG_OPEN_REPARSE_POINT)
        guard let handle = CreateFileW(nativePath(path), DWORD(GENERIC_READ) | DWORD(GENERIC_WRITE), sharing, nil, DWORD(OPEN_ALWAYS), attributes, nil), handle != INVALID_HANDLE_VALUE else { throw Unavailable() }
        var range = OVERLAPPED()
        if LockFileEx(handle, DWORD(LOCKFILE_EXCLUSIVE_LOCK | LOCKFILE_FAIL_IMMEDIATELY), 0, 1, 0, &range) { return PlatformFileLock(handle) }
        let isHeld = GetLastError() == DWORD(ERROR_LOCK_VIOLATION)
        CloseHandle(handle)
        guard isHeld else { throw Unavailable() }
        return nil
    }
    #else
    private let descriptor: Int32

    private init(_ descriptor: Int32) { self.descriptor = descriptor }

    deinit { close(descriptor) }

    public static func hold(_ path: String) throws -> PlatformFileLock? {
        let descriptor = open(path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw Unavailable() }
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            let reason = errno
            if reason == EINTR { continue }
            close(descriptor)
            guard reason == EWOULDBLOCK else { throw Unavailable() }
            return nil
        }
        return PlatformFileLock(descriptor)
    }
    #endif
}
