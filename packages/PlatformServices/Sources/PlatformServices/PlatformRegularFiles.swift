import Foundation
#if os(Windows)
import WinSDK
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#elseif canImport(Musl)
import Musl

let O_ACCMODE = O_WRONLY | O_RDWR
#endif

#if !os(Windows)
public extension Platform {
    static func makeStandardIOChannel<Channel>(orExitWith status: Int32,
                                               duplicating makeChannel: (_ input: Int32, _ output: Int32) -> Channel?)
        -> (channel: Channel, inheritedFiles: Int) {
        signal(SIGPIPE, SIG_IGN)
        let inputFlags = fcntl(STDIN_FILENO, F_GETFL)
        let outputFlags = fcntl(STDOUT_FILENO, F_GETFL)
        guard inputFlags >= 0, inputFlags & O_ACCMODE != O_WRONLY,
              outputFlags >= 0, outputFlags & O_ACCMODE != O_RDONLY else { exit(status) }
        let output = fcntl(STDOUT_FILENO, F_DUPFD_CLOEXEC, 3)
        guard output >= 0 else { exit(status) }
        let null = open("/dev/null", O_WRONLY | O_CLOEXEC)
        guard null >= 0, dup2(null, STDOUT_FILENO) >= 0 else { exit(status) }
        close(null)
        let inherited = closeInheritedFiles(keeping: output)
        let channel = makeChannel(STDIN_FILENO, output)
        close(output)
        guard let channel else { exit(status) }
        return (channel, inherited)
    }

    private static func closeInheritedFiles(keeping output: Int32) -> Int {
        var closed = 0
        for descriptor in Int32(3)..<Int32(1024) where descriptor != output {
            var info = stat()
            guard fstat(descriptor, &info) == 0 else { continue }
            let type = info.st_mode & mode_t(S_IFMT)
            if (type == mode_t(S_IFREG) || type == mode_t(S_IFDIR)), close(descriptor) == 0 { closed += 1 }
        }
        return closed
    }
}
#endif

public extension PlatformServicing {
    var regularFiles: PlatformRegularFiles { PlatformRegularFiles() }
}

public extension URL {
    var followingLinks: URL {
        let target = resolvingSymlinksInPath()
        #if os(Windows)
        let share = URL(fileURLWithPath: "UNC").path + "/"
        guard target.path.hasPrefix(share), !path.hasPrefix(share) else { return path.hasPrefix("//") ? self : target }
        return URL(fileURLWithPath: "//" + target.path.dropFirst(share.count))
        #else
        return target
        #endif
    }

    var displayPath: String {
        #if os(Windows)
        path.replacingOccurrences(of: "/", with: "\\")
        #else
        path
        #endif
    }
}

#if os(Windows)
func nativePath(_ path: String) -> [WCHAR] {
    let given = Array(path.utf16) + [0], longestFolder = 248
    let capacity = Int(GetFullPathNameW(given, 0, nil, nil))
    guard capacity > longestFolder else { return given }
    var full = [WCHAR](repeating: 0, count: capacity)
    let length = Int(GetFullPathNameW(given, DWORD(capacity), &full, nil))
    guard length > 0, length < capacity else { return given }
    let share = Array("\\\\".utf16), isShare = full.starts(with: share)
    if isShare, [0x3f, 0x2e].contains(full[2]), full[3] == 0x5c { return full }
    return Array((isShare ? "\\\\?\\UNC\\" : "\\\\?\\").utf16) + full.dropFirst(isShare ? share.count : 0)
}
#endif

public struct PlatformRegularFiles {
    static func isLinkTag(_ tag: UInt32) -> Bool { tag & 0x2000_0000 != 0 }

    public func readFile(_ url: URL, member: String? = nil, maximumBytes: Int, followLinks: Bool = false) -> (bytes: [UInt8], isMember: Bool)? {
        guard url.isFileURL, !url.path.isEmpty, !url.path.utf8.contains(0), maximumBytes > 0 else { return nil }
        if let member {
            guard !member.isEmpty, member != ".", member != "..", !member.utf8.contains(where: { "/\\:\0".utf8.contains($0) }) else { return nil }
        }
        return readFile(url.path, member, maximumBytes, followLinks: followLinks)
    }

    public func resolvingParent(of file: URL) -> String? {
        guard file.isFileURL, !file.path.utf8.contains(0), !file.lastPathComponent.isEmpty else { return nil }
        let parent = file.deletingLastPathComponent()
        #if os(Windows)
        return parent.followingLinks.appendingPathComponent(file.lastPathComponent, isDirectory: false).path
        #else
        var directory = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
        guard realpath(parent.path, &directory) != nil else { return nil }
        let path = String(decoding: directory.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return (path == "/" ? path : path + "/") + file.lastPathComponent
        #endif
    }

    public func isLink(_ path: String) -> Bool {
        guard !path.utf8.contains(0) else { return false }
        #if os(Windows)
        var info = WIN32_FIND_DATAW()
        guard let search = FindFirstFileW(nativePath(path), &info), search != INVALID_HANDLE_VALUE else { return false }
        FindClose(search)
        return info.dwFileAttributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) != 0 && Self.isLinkTag(info.dwReserved0)
        #else
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & mode_t(S_IFMT) == mode_t(S_IFLNK)
        #endif
    }

    public func removeFile(_ path: String) {
        guard !path.utf8.contains(0) else { return }
        #if os(Windows)
        DeleteFileW(nativePath(path))
        #else
        unlink(path)
        #endif
    }

    public func readFile(_ path: String, followLinks: Bool = false, range: (UInt64) -> Range<UInt64>) -> (bytes: [UInt8], length: UInt64)? {
        guard !path.utf8.contains(0) else { return nil }
        #if os(Windows)
        guard let file = Self.openForReading(nativePath(path), followLinks: followLinks) else { return nil }
        defer { CloseHandle(file.handle) }
        guard let info = file.info, info.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) == 0 else { return nil }
        let length = UInt64(info.nFileSizeHigh) << 32 | UInt64(info.nFileSizeLow), range = range(length)
        var position = LARGE_INTEGER(), count: DWORD = 0
        position.QuadPart = LONGLONG(range.lowerBound)
        var bytes = [UInt8](repeating: 0, count: range.count)
        guard SetFilePointerEx(file.handle, position, nil, DWORD(FILE_BEGIN)), ReadFile(file.handle, &bytes, DWORD(bytes.count), &count, nil) else { return nil }
        return (Array(bytes.prefix(Int(count))), length)
        #else
        let descriptor = open(path, readFlags | (followLinks ? 0 : O_NOFOLLOW))
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_size >= 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else { return nil }
        let range = range(UInt64(info.st_size))
        var bytes = [UInt8](repeating: 0, count: range.count)
        let count = pread(descriptor, &bytes, bytes.count, off_t(range.lowerBound))
        guard count >= 0 else { return nil }
        return (Array(bytes.prefix(count)), UInt64(info.st_size))
        #endif
    }

    public func withContents<R>(of file: URL, _ body: (Data?) throws -> R) throws -> R {
        #if os(Windows)
        let held = Self.openWhenReleased(nativePath(file.path))
        defer { if let held { CloseHandle(held) } }
        #endif
        let data: Data?
        do { data = try Data(contentsOf: file) } catch CocoaError.fileReadNoSuchFile { data = nil }
        return try body(data)
    }

    public func append(_ bytes: [UInt8], to path: String, synchronize: Bool = false) -> Int? {
        guard !path.utf8.contains(0) else { return nil }
        #if os(Windows)
        guard let file = openFile(path, DWORD(FILE_APPEND_DATA)) else { return nil }
        defer { CloseHandle(file.handle) }
        var count: DWORD = 0
        guard WriteFile(file.handle, bytes, DWORD(bytes.count), &count, nil) else { return -1 }
        if synchronize { FlushFileBuffers(file.handle) }
        return Int(count)
        #else
        let descriptor = open(path, O_WRONLY | O_APPEND | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        let count = write(descriptor, bytes, bytes.count)
        if synchronize { fsync(descriptor) }
        return count
        #endif
    }

    public func moveFile(_ source: String, replacing destination: String) -> Bool {
        guard !source.utf8.contains(0), !destination.utf8.contains(0) else { return false }
        #if os(Windows)
        return MoveFileExW(nativePath(source), nativePath(destination), DWORD(MOVEFILE_REPLACE_EXISTING))
        #else
        return rename(source, destination) == 0
        #endif
    }

    public func createPrivateDirectory(_ path: String) -> Bool {
        guard !path.utf8.contains(0) else { return false }
        #if os(Windows)
        return CreateDirectoryW(nativePath(path), nil)
        #else
        return mkdir(path, 0o700) == 0
        #endif
    }

    public func isOwnedDirectory(_ path: String) -> Bool {
        guard !path.utf8.contains(0) else { return false }
        #if os(Windows)
        let attributes = GetFileAttributesW(nativePath(path))
        return attributes != INVALID_FILE_ATTRIBUTES && attributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0 && attributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) == 0
        #else
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) && info.st_uid == getuid()
        #endif
    }

    public func withLockedDirectory<R>(_ path: String, waits: Bool = true, _ body: () throws -> R) rethrows -> R? {
        guard !path.utf8.contains(0) else { return nil }
        #if os(Windows)
        guard !isLink(path), let handle = CreateFileW(nativePath(path + "/.lock"), GENERIC_READ, DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE),
                                                     nil, DWORD(OPEN_ALWAYS), DWORD(FILE_FLAG_OPEN_REPARSE_POINT), nil), handle != INVALID_HANDLE_VALUE else { return nil }
        defer { CloseHandle(handle) }
        var range = OVERLAPPED()
        guard LockFileEx(handle, DWORD(waits ? LOCKFILE_EXCLUSIVE_LOCK : LOCKFILE_EXCLUSIVE_LOCK | LOCKFILE_FAIL_IMMEDIATELY), 0, 1, 0, &range) else { return nil }
        defer { UnlockFileEx(handle, 0, 1, 0, &range) }
        #else
        let descriptor = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        while flock(descriptor, waits ? LOCK_EX : LOCK_EX | LOCK_NB) != 0 {
            if errno != EINTR { return nil }
        }
        defer { flock(descriptor, LOCK_UN) }
        #endif
        return try body()
    }

    public func withStagedFile<R>(for file: URL, _ body: (URL) throws -> R) throws -> R {
        #if canImport(Darwin)
        let directory = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: file, create: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        return try body(directory.appendingPathComponent(file.lastPathComponent))
        #else
        let staged = file.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString)
        defer { removeFile(staged.path) }
        return try body(staged)
        #endif
    }

    public func replaceItem(at original: URL, with replacement: URL) throws {
        let manager = FileManager.default
        #if canImport(Darwin)
        _ = try manager.replaceItemAt(original, withItemAt: replacement)
        #else
        if isFolder(original), !isFolder(replacement) { throw CocoaError(.fileWriteFileExists) }
        #if os(Windows)
        let attributes = GetFileAttributesW(nativePath(original.path))
        if attributes != INVALID_FILE_ATTRIBUTES, attributes & DWORD(FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_READONLY) == 0,
           PlatformFiles.move(replacement, over: original) { return }
        #else
        let attributes = try manager.attributesOfItem(atPath: original.path)
        if attributes[.type] as? FileAttributeType == .typeRegular, let permissions = attributes[.posixPermissions] {
            try? manager.setAttributes([.posixPermissions: permissions], ofItemAtPath: replacement.path)
        }
        if rename(replacement.path, original.path) == 0 { return }
        #endif
        let previous = original.deletingLastPathComponent().appendingPathComponent(".replaced-\(UUID().uuidString)")
        try manager.moveItem(at: original, to: previous)
        do {
            try manager.moveItem(at: replacement, to: original)
        } catch {
            try? manager.removeItem(at: original)
            try manager.moveItem(at: previous, to: original)
            throw error
        }
        try? manager.removeItem(at: previous)
        #endif
    }

    #if !canImport(Darwin)
    private func isFolder(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeDirectory
    }
    #endif

    public func isProcessRunning(_ identifier: Int32) -> Bool {
        #if os(Windows)
        guard let process = OpenProcess(DWORD(SYNCHRONIZE), false, DWORD(bitPattern: identifier)) else {
            return GetLastError() != DWORD(ERROR_INVALID_PARAMETER)
        }
        defer { CloseHandle(process) }
        return WaitForSingleObject(process, 0) != 0
        #else
        return kill(identifier, 0) == 0 || errno != ESRCH
        #endif
    }

    public func version(ofFile path: String) -> (size: Int64, stamp: String)? {
        version(ofFile: path, avoidingRecall: false)
    }

    public func version(ofFile path: String, avoidingRecall: Bool) -> (size: Int64, stamp: String)? {
        guard !path.utf8.contains(0) else { return nil }
        #if os(Windows)
        let access: DWORD = avoidingRecall ? 0 : DWORD(FILE_READ_ATTRIBUTES)
        let flags = DWORD(FILE_FLAG_BACKUP_SEMANTICS) | (avoidingRecall ? DWORD(FILE_FLAG_OPEN_NO_RECALL) : 0)
        guard let handle = CreateFileW(nativePath(path), access, DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE), nil,
                                      DWORD(OPEN_EXISTING), flags, nil), handle != INVALID_HANDLE_VALUE else { return nil }
        defer { CloseHandle(handle) }
        var info = BY_HANDLE_FILE_INFORMATION()
        guard GetFileType(handle) == DWORD(FILE_TYPE_DISK), GetFileInformationByHandle(handle, &info) else { return nil }
        if avoidingRecall, info.dwFileAttributes & (0x10 | 0x1000 | 0x4_0000 | 0x40_0000) != 0 { return nil }
        let size = UInt64(info.nFileSizeHigh) << 32 | UInt64(info.nFileSizeLow)
        let modified = UInt64(info.ftLastWriteTime.dwHighDateTime) << 32 | UInt64(info.ftLastWriteTime.dwLowDateTime)
        let index = UInt64(info.nFileIndexHigh) << 32 | UInt64(info.nFileIndexLow)
        return (Int64(clamping: size), "\(modified):\(info.dwVolumeSerialNumber).\(index)")
        #else
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        #if canImport(Darwin)
        let modified = info.st_mtimespec
        #else
        let modified = info.st_mtim
        #endif
        return (Int64(info.st_size), "\(modified.tv_sec).\(modified.tv_nsec):\(info.st_ino)")
        #endif
    }

    public func readChunk(_ file: FileHandle, at offset: Int64, count: Int, into buffer: inout [UInt8]) -> Int? {
        guard offset >= 0, count > 0, count <= buffer.count else { return nil }
        #if os(Windows)
        var position = OVERLAPPED(), length: DWORD = 0
        position.Offset = DWORD(truncatingIfNeeded: offset)
        position.OffsetHigh = DWORD(offset >> 32)
        guard ReadFile(file._handle, &buffer, DWORD(clamping: count), &length, &position) else { return GetLastError() == DWORD(ERROR_HANDLE_EOF) ? 0 : nil }
        return Int(length)
        #else
        return readChunk(file.fileDescriptor, at: offset, count: count, into: &buffer)
        #endif
    }

    public func readOnlySize(_ file: FileHandle, maximumBytes: Int64) -> Int64? {
        #if os(Windows)
        var info = BY_HANDLE_FILE_INFORMATION()
        guard GetFileType(file._handle) == DWORD(FILE_TYPE_DISK), GetFileInformationByHandle(file._handle, &info),
              info.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) == 0 else { return nil }
        let size = UInt64(info.nFileSizeHigh) << 32 | UInt64(info.nFileSizeLow)
        guard size > 0, size <= maximumBytes, !FlushFileBuffers(file._handle), GetLastError() == DWORD(ERROR_ACCESS_DENIED) else { return nil }
        return Int64(size)
        #else
        return readOnlySize(file.fileDescriptor, maximumBytes: maximumBytes)
        #endif
    }

    public func readChunks(_ file: FileHandle, size: Int64, consume: ([UInt8]) -> Void) -> Bool {
        guard readOnlySize(file, maximumBytes: size) == size else { return false }
        #if os(Windows)
        var place = LARGE_INTEGER()
        guard SetFilePointerEx(file._handle, LARGE_INTEGER(), &place, DWORD(FILE_CURRENT)) else { return false }
        defer { SetFilePointerEx(file._handle, place, nil, DWORD(FILE_BEGIN)) }
        #endif
        var buffer = [UInt8](repeating: 0, count: Int(min(size, 65_536)))
        var offset: Int64 = 0
        while offset < size {
            let length = Int(min(Int64(buffer.count), size - offset))
            guard let count = readChunk(file, at: offset, count: length, into: &buffer), count > 0 else { return false }
            consume(count == buffer.count ? buffer : Array(buffer.prefix(count)))
            offset += Int64(count)
        }
        return true
    }

    #if os(Windows)
    public func moveFile(_ source: String, toUnused destination: String) throws {
        guard !source.utf8.contains(0), !destination.utf8.contains(0) else { throw CocoaError(.fileWriteInvalidFileName) }
        let (from, to) = (nativePath(source), nativePath(destination))
        guard PlatformFiles.retrying({ MoveFileExW(from, to, DWORD(MOVEFILE_COPY_ALLOWED)) ? true : nil }) == nil else { return }
        switch Int32(bitPattern: GetLastError()) {
        case ERROR_ALREADY_EXISTS, ERROR_FILE_EXISTS: throw CocoaError(.fileWriteFileExists)
        case ERROR_SHARING_VIOLATION, ERROR_LOCK_VIOLATION: throw CocoaError(.fileWriteNoPermission)
        default: throw CocoaError(.fileWriteUnknown)
        }
    }

    public func openReadOnlyWithIdentity(_ path: String, maximumBytes: Int64) -> (handle: FileHandle, size: Int64, identity: String)? {
        guard !path.utf8.contains(0), let file = Self.open(nativePath(path), FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE) else { return nil }
        guard let info = file.info else {
            CloseHandle(file.handle)
            return nil
        }
        let length = UInt64(info.nFileSizeHigh) << 32 | UInt64(info.nFileSizeLow)
        var times = FILE_BASIC_INFO()
        let isKnown = info.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) == 0 && length > 0 && length <= maximumBytes
            && GetFileInformationByHandleEx(file.handle, FileBasicInfo, &times, DWORD(MemoryLayout<FILE_BASIC_INFO>.size))
        let descriptor = isKnown ? _open_osfhandle(Int(bitPattern: file.handle), _O_RDONLY) : -1
        guard descriptor >= 0 else {
            CloseHandle(file.handle)
            return nil
        }
        let index = UInt64(info.nFileIndexHigh) << 32 | UInt64(info.nFileIndexLow)
        return (FileHandle(fileDescriptor: descriptor, closeOnDealloc: true), Int64(length), "\(info.dwVolumeSerialNumber):\(index):\(length):\(times.LastWriteTime.QuadPart):\(times.ChangeTime.QuadPart)")
    }

    public func openReadOnly(_ path: String, maximumBytes: Int64, followLinks: Bool = false) -> FileHandle? {
        guard !path.utf8.contains(0), let file = Self.openForReading(nativePath(path), followLinks: followLinks) else { return nil }
        let descriptor = _open_osfhandle(Int(bitPattern: file.handle), _O_RDONLY)
        guard descriptor >= 0 else {
            CloseHandle(file.handle)
            return nil
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        return readOnlySize(handle, maximumBytes: maximumBytes) == nil ? nil : handle
    }

    private func openFile(_ path: String, _ access: DWORD) -> (handle: HANDLE, length: UInt64, info: BY_HANDLE_FILE_INFORMATION)? {
        guard let handle = CreateFileW(nativePath(path), access | DWORD(FILE_READ_ATTRIBUTES), DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE), nil,
                                      DWORD(OPEN_EXISTING), DWORD(FILE_FLAG_OPEN_REPARSE_POINT), nil), handle != INVALID_HANDLE_VALUE else { return nil }
        var info = BY_HANDLE_FILE_INFORMATION()
        guard GetFileType(handle) == DWORD(FILE_TYPE_DISK), GetFileInformationByHandle(handle, &info),
              info.dwFileAttributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_DIRECTORY) == 0 else {
            CloseHandle(handle)
            return nil
        }
        return (handle, UInt64(info.nFileSizeHigh) << 32 | UInt64(info.nFileSizeLow), info)
    }

    static func openForReading(_ path: [WCHAR], followLinks: Bool = false) -> (handle: HANDLE, info: BY_HANDLE_FILE_INFORMATION?)? {
        if let file = open(path, FILE_SHARE_READ | FILE_SHARE_WRITE, followLinks: followLinks) { return file }
        guard GetLastError() == DWORD(ERROR_SHARING_VIOLATION),
              let file = open(path, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, followLinks: followLinks) else { return nil }
        guard let info = file.info, info.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) == 0 else {
            CloseHandle(file.handle)
            SetLastError(DWORD(ERROR_SHARING_VIOLATION))
            return nil
        }
        return file
    }

    private static func openWhenReleased(_ path: [WCHAR]) -> HANDLE? {
        let attempts = 40, retryDelay = 0.05
        for attempt in 1 ... attempts {
            let handle = CreateFileW(path, GENERIC_READ, DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE), nil, DWORD(OPEN_EXISTING), 0, nil)
            if let handle, handle != INVALID_HANDLE_VALUE { return handle }
            let error = GetLastError()
            guard error == DWORD(ERROR_SHARING_VIOLATION), attempt < attempts else { break }
            Thread.sleep(forTimeInterval: retryDelay)
        }
        return nil
    }

    private static func open(_ path: [WCHAR], _ sharing: Int32, followLinks: Bool = false) -> (handle: HANDLE, info: BY_HANDLE_FILE_INFORMATION?)? {
        guard let handle = CreateFileW(path, GENERIC_READ, DWORD(sharing), nil, DWORD(OPEN_EXISTING),
                                       DWORD(FILE_FLAG_BACKUP_SEMANTICS | (followLinks ? 0 : FILE_FLAG_OPEN_REPARSE_POINT)), nil), handle != INVALID_HANDLE_VALUE else { return nil }
        var info = BY_HANDLE_FILE_INFORMATION()
        guard GetFileType(handle) == DWORD(FILE_TYPE_DISK), GetFileInformationByHandle(handle, &info) else { return (handle, nil) }
        guard !followLinks, info.dwFileAttributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) != 0 else { return (handle, info) }
        var tag = FILE_ATTRIBUTE_TAG_INFO()
        guard GetFileInformationByHandleEx(handle, FileAttributeTagInfo, &tag, DWORD(MemoryLayout<FILE_ATTRIBUTE_TAG_INFO>.size)), !Self.isLinkTag(tag.ReparseTag) else {
            CloseHandle(handle)
            SetLastError(DWORD(ERROR_ACCESS_DENIED))
            return nil
        }
        let file = open(path, sharing, followLinks: true), error = GetLastError()
        CloseHandle(handle)
        guard let file else {
            SetLastError(error)
            return nil
        }
        guard let opened = file.info, opened.dwVolumeSerialNumber == info.dwVolumeSerialNumber,
              opened.nFileIndexHigh == info.nFileIndexHigh, opened.nFileIndexLow == info.nFileIndexLow else {
            CloseHandle(file.handle)
            SetLastError(DWORD(ERROR_ACCESS_DENIED))
            return nil
        }
        return file
    }

    private func readFile(_ path: String, _ member: String?, _ maximum: Int, followLinks: Bool = false) -> (bytes: [UInt8], isMember: Bool)? {
        guard let file = Self.openForReading(nativePath(path), followLinks: followLinks) else { return nil }
        defer { CloseHandle(file.handle) }
        guard let info = file.info else { return nil }
        if info.dwFileAttributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0 {
            guard let member, let result = readFile((path as NSString).appendingPathComponent(member), nil, maximum) else { return nil }
            return (result.bytes, true)
        }
        let size = Int(info.nFileSizeLow)
        guard info.nFileSizeHigh == 0, size > 0, size <= maximum, info.nFileSizeLow < DWORD.max else { return nil }
        var bytes = [UInt8](repeating: 0, count: size + 1)
        var count: DWORD = 0
        guard ReadFile(file.handle, &bytes, DWORD(bytes.count), &count, nil), Int(count) == size else { return nil }
        bytes.removeLast()
        return (bytes, false)
    }
    #else
    private func readFile(_ path: String, _ member: String?, _ maximum: Int, followLinks: Bool = false) -> (bytes: [UInt8], isMember: Bool)? {
        let flags = readFlags | O_NOFOLLOW
        let descriptor = open(path, followLinks ? readFlags : flags)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { return nil }
        let directory = info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR)
        var file = descriptor
        if directory {
            guard let member else { return nil }
            file = openat(descriptor, member, flags)
            guard file >= 0 else { return nil }
        }
        defer { if directory { close(file) } }
        if directory, fstat(file, &info) != 0 { return nil }
        guard let length = regularSize(info, maximumBytes: Int64(maximum)),
              let size = Int(exactly: length), size < Int.max else { return nil }
        var bytes = [UInt8](repeating: 0, count: size + 1)
        guard read(file, &bytes, bytes.count) == size else { return nil }
        bytes.removeLast()
        return (bytes, directory)
    }

    public func moveFile(_ source: String, toUnused destination: String) throws {
        guard !source.utf8.contains(0), !destination.utf8.contains(0) else { throw CocoaError(.fileWriteInvalidFileName) }
        #if canImport(Darwin)
        if renamex_np(source, destination, UInt32(RENAME_EXCL)) == 0 { return }
        guard errno == ENOTSUP || errno == EINVAL else { throw CocoaError(errno == EEXIST ? .fileWriteFileExists : .fileWriteUnknown) }
        #endif
        let claim = open(destination, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard claim >= 0 else { throw CocoaError(errno == EEXIST ? .fileWriteFileExists : .fileWriteUnknown) }
        close(claim)
        guard rename(source, destination) == 0 else {
            unlink(destination)
            throw CocoaError(.fileWriteUnknown)
        }
    }

    private var readFlags: Int32 { O_RDONLY | O_NONBLOCK | O_CLOEXEC }

    private func regularSize(_ info: stat, maximumBytes: Int64) -> Int64? {
        guard info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), info.st_size > 0, info.st_size <= maximumBytes else { return nil }
        return Int64(info.st_size)
    }

    public func openReadOnly(_ path: String, maximumBytes: Int64, followLinks: Bool = false) -> FileHandle? {
        openRegularFile(path, maximumBytes: maximumBytes, followLinks: followLinks)?.handle
    }

    public func openReadOnlyWithIdentity(_ path: String, maximumBytes: Int64) -> (handle: FileHandle, size: Int64, identity: String)? {
        guard let file = openRegularFile(path, maximumBytes: maximumBytes, followLinks: false) else { return nil }
        let info = file.info
        #if canImport(Darwin)
        let modified = info.st_mtimespec
        let changed = info.st_ctimespec
        #else
        let modified = info.st_mtim
        let changed = info.st_ctim
        #endif
        let identity = "\(info.st_dev):\(info.st_ino):\(file.size):\(modified.tv_sec):\(modified.tv_nsec):\(changed.tv_sec):\(changed.tv_nsec)"
        return (file.handle, file.size, identity)
    }

    private func openRegularFile(_ path: String, maximumBytes: Int64, followLinks: Bool) -> (handle: FileHandle, size: Int64, info: stat)? {
        guard maximumBytes > 0, !path.utf8.contains(0) else { return nil }
        let descriptor = open(path, readFlags | (followLinks ? 0 : O_NOFOLLOW))
        guard descriptor >= 0 else { return nil }
        guard let metadata = readOnlyMetadata(descriptor, maximumBytes: maximumBytes) else {
            close(descriptor)
            return nil
        }
        return (FileHandle(fileDescriptor: descriptor, closeOnDealloc: true), metadata.size, metadata.info)
    }

    public func readOnlySize(_ descriptor: Int32, maximumBytes: Int64) -> Int64? {
        readOnlyMetadata(descriptor, maximumBytes: maximumBytes)?.size
    }

    private func readOnlyMetadata(_ descriptor: Int32, maximumBytes: Int64) -> (size: Int64, info: stat)? {
        let flags = fcntl(descriptor, F_GETFL)
        var info = stat()
        guard flags >= 0, flags & O_ACCMODE == O_RDONLY, fstat(descriptor, &info) == 0,
              let size = regularSize(info, maximumBytes: maximumBytes) else { return nil }
        return (size, info)
    }

    public func readChunk(_ descriptor: Int32, at offset: Int64, count: Int, into buffer: inout [UInt8]) -> Int? {
        guard offset >= 0, count > 0, count <= buffer.count, let position = off_t(exactly: offset) else { return nil }
        var length: Int
        repeat { length = pread(descriptor, &buffer, count, position) } while length < 0 && errno == EINTR
        return length >= 0 ? length : nil
    }

    public func isSharedMemory(_ descriptor: Int32, size: ClosedRange<Int>) -> Bool {
        #if os(macOS)
        var info = pshm_fdinfo()
        let expected = Int32(MemoryLayout<pshm_fdinfo>.size)
        guard proc_pidfdinfo(getpid(), descriptor, PROC_PIDFDPSHMINFO, &info, expected) == expected else { return false }
        return size.contains(Int(info.pshminfo.pshm_stat.vst_size))
        #elseif os(Linux)
        let getSeals: Int32 = 1034, shrinkSeal: Int32 = 0x0002
        let seals = fcntl(descriptor, getSeals)
        var info = stat()
        return seals >= 0 && seals & shrinkSeal != 0 && fstat(descriptor, &info) == 0 && size.contains(Int(info.st_size))
        #else
        return false
        #endif
    }

    public final class AssetInput<Source> {
        public let source: Source
        private var snapshot: URL?

        public init?(file: FileHandle, maximumBytes: Int64, snapshot: URL?, makeSource: (Int64, @escaping (Int64, Int) -> Data?) -> Source) {
            let files = PlatformRegularFiles()
            guard let size = files.readOnlySize(file.fileDescriptor, maximumBytes: maximumBytes) else { return nil }
            source = makeSource(size) { offset, count in
                guard offset >= 0, count > 0, Int64(count) <= size - offset else { return nil }
                var bytes = [UInt8](repeating: 0, count: count)
                return pread(file.fileDescriptor, &bytes, count, off_t(offset)) == count ? Data(bytes) : nil
            }
            #if os(macOS)
            guard let snapshot, snapshot.isFileURL, !snapshot.path.utf8.contains(0),
                  fclonefileat(file.fileDescriptor, AT_FDCWD, snapshot.path, 0) == 0 else { return }
            self.snapshot = snapshot
            var info = stat()
            guard lstat(snapshot.path, &info) == 0, files.regularSize(info, maximumBytes: size) == size else { return nil }
            #endif
        }

        deinit {
            if let snapshot { PlatformRegularFiles().removeFile(snapshot.path) }
        }

        public func snapshotURL(fileExtension: String) -> URL? {
            #if os(macOS)
            if let snapshot, snapshot.pathExtension != fileExtension, !fileExtension.isEmpty {
                let url = snapshot.appendingPathExtension(fileExtension)
                if (try? PlatformRegularFiles().moveFile(snapshot.path, toUnused: url.path)) != nil { self.snapshot = url }
            }
            #endif
            return snapshot
        }
    }
    #endif
}

public extension PlatformRegularFiles {
    static var appBuild: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "" }

    static func failureLedger(_ path: String) -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "Telegram", isDirectory: true)
            .appendingPathComponent(path)
    }

    func resetFailureLedger(_ file: URL, build: String) {
        guard !build.isEmpty else { return }
        let marker = file.appendingPathExtension("build")
        let stored = readFile(marker, maximumBytes: 256).flatMap { String(bytes: $0.bytes, encoding: .utf8) }
        guard stored != build else { return }
        removeFile(file.path)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(build.utf8).write(to: marker, options: .atomic)
    }
}
