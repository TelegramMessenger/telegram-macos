import Foundation
#if os(Windows)
import PlatformWindowsPathsNative
import WinSDK
#endif

public enum PlatformFiles {
    public enum Kind {
        case missing, file, directory, other
    }

    public enum LockFailure: Error {
        case readOnly, unavailable
    }

    public static let maximumLength = 16384

    private static let unfinishedMark = ".writing-", queuedMark = ".queued", sessionPrefix = "telegram-session-"

    private static let uuid = "[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}"

    private static let leftoverNames = [
        "tg_image_[0-9]+\\.[A-Za-z0-9]+", "tg_image_\(uuid)\\.(jpeg|tiff)", "tg_avatar_[0-9]+\\.jpg",
        "tg_preview_-?[0-9]+_[0-9]+\\.[^.]*", "tg_preview_placeholder_.+\\.png", "loom-image-\(uuid)\\.png",
        "telegram_event_\(uuid)\\.ics", "voice_trim(_source)?_\(uuid)\\.ogg",
        "(avatar|tgs)_\(uuid)\\.(mp4|jpg)", "edited_(video_)?\(uuid)\\.mp4", "edited_video_(stream_)?[0-9]+\\.mp4",
        "ios_scan_[0-9]+\\.pdf", "subject_sticker_-?[0-9]+\\.webp", "tg_temp_archive_[0-9]+_[0-9]+",
    ]

    static func isTemporaryName(_ name: String) -> Bool {
        name.range(of: "^(\(leftoverNames.joined(separator: "|")))$", options: .regularExpression) != nil
    }

    public static func removeTemporary(_ path: String) {
        let url = URL(fileURLWithPath: path), name = url.lastPathComponent
        guard isTemporaryName(name), url.deletingLastPathComponent().path == URL(fileURLWithPath: NSTemporaryDirectory()).path else { return }
        guard name.hasPrefix("tg_temp_archive_"), kind(url) == .directory else { return _ = remove(url) }
        guard !hasQueuedArchive(url) else { return }
        removeFiles(url)
        try? FileManager.default.removeItem(at: url)
    }

    private static func removeFiles(_ url: URL) {
        guard kind(url) == .directory else { return _ = remove(url) }
        makeWritable(url)
        entries(url)?.forEach { removeFiles(url.appendingPathComponent($0)) }
    }

    public static func hasQueuedArchive(_ folder: URL) -> Bool {
        let parent = folder.deletingLastPathComponent()
        guard let names = entries(parent) else { return true }
        return names.contains { $0.hasPrefix(folder.lastPathComponent + ".") && $0.hasSuffix(queuedMark) && kind(parent.appendingPathComponent($0)) == .file }
    }

    public static func isArchiveFolder(_ folder: URL) -> Bool {
        let parent = folder.deletingLastPathComponent(), own = FileManager.default.temporaryDirectory
        guard kind(folder) == .directory, Platform.current.regularFiles.isOwnedDirectory(folder.path),
              folder.lastPathComponent.range(of: "^tg_temp_archive_[0-9]+(_[0-9]+)?$", options: .regularExpression) != nil else { return false }
        return parent.path == own.path || isSession(parent, beside: own)
    }

    private static func isSession(_ directory: URL, beside own: URL) -> Bool {
        directory.deletingLastPathComponent().path == own.deletingLastPathComponent().path &&
        directory.lastPathComponent.hasPrefix(sessionPrefix) && directory.lastPathComponent.utf8.count == sessionPrefix.utf8.count + 6 &&
        kind(directory) == .directory && Platform.current.regularFiles.isOwnedDirectory(directory.path)
    }

    public static func queuedMarks(owner: String) -> [URL] {
        let own = FileManager.default.temporaryDirectory, parent = own.deletingLastPathComponent()
        var marks: [URL] = []
        func collect(_ directory: URL) {
            for name in entries(directory) ?? [] where name.contains(".\(owner).") && name.hasSuffix(queuedMark) {
                if marks.count == 256 { return }
                let parts = name.split(separator: ".", omittingEmptySubsequences: false)
                if parts.count == 5, parts[1] == owner, parts[0].hasPrefix("tg_temp_archive_") { marks.append(directory.appendingPathComponent(name)) }
            }
        }
        collect(own)
        for name in entries(parent) ?? [] where name.hasPrefix(sessionPrefix) {
            let session = parent.appendingPathComponent(name)
            if marks.count == 256 { break }
            if name != own.lastPathComponent && isSession(session, beside: own) { collect(session) }
        }
        return marks
    }

    public static func exists(_ url: URL) -> Bool { kind(url) != .missing }

    public static func entries(_ directory: URL) -> [String]? {
        try? FileManager.default.contentsOfDirectory(atPath: directory.path)
    }

    @discardableResult public static func removeUnfinished(_ url: URL) -> Bool {
        let directory = url.deletingLastPathComponent()
        guard let entries = entries(directory) else { return false }
        let unfinished = entries.filter { $0.hasPrefix(url.lastPathComponent + unfinishedMark) }
        guard !unfinished.isEmpty else { return true }
        let removed = unfinished.map { remove(directory.appendingPathComponent($0, isDirectory: false)) }
        return synchronize(directory) && !removed.contains(false)
    }

    public static func store(_ data: Data, to url: URL) throws {
        #if os(Windows)
        if storeLeavingTheDiskCache(data, to: url) { return }
        #endif
        try data.write(to: url, options: .atomic)
    }

    public static func save(_ bytes: [UInt8], to url: URL) -> Bool {
        let directory = url.deletingLastPathComponent()
        let temporary = directory.appendingPathComponent("\(url.lastPathComponent)\(unfinishedMark)\(UUID().uuidString)", isDirectory: false)
        guard create(temporary, with: bytes) else { return false }
        guard contents(temporary, maximumLength: max(maximumLength, bytes.count)) == bytes, move(temporary, over: url) else {
            remove(temporary)
            return false
        }
        _ = synchronize(directory)
        return true
    }

    public static func replace(_ file: URL, withDirectoryKeepingItAt kept: URL) -> Bool {
        #if canImport(Darwin)
        guard makeDirectory(kept) else { return false }
        if renamex_np(kept.path, file.path, UInt32(RENAME_SWAP)) == 0 { return true }
        removeDirectory(kept)
        #else
        guard move(file, over: kept) else { return false }
        if makeDirectory(file) { return true }
        _ = move(kept, over: file)
        #endif
        return false
    }
}

#if os(Windows)
extension PlatformFiles {
    private static let attempts = 40
    private static let retryDelay: TimeInterval = 0.05
    private static let shared = DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE)

    private static func open(_ path: [UInt16], access: DWORD, sharing: DWORD, disposition: Int32) -> HANDLE? {
        let handle = CreateFileW(path, access, sharing, nil, DWORD(disposition), DWORD(FILE_ATTRIBUTE_NORMAL | FILE_FLAG_OPEN_REPARSE_POINT), nil)
        return handle == INVALID_HANDLE_VALUE ? nil : handle
    }

    static func storeLeavingTheDiskCache(_ data: Data, to url: URL) -> Bool {
        platform_windows_store([UInt8](data), data.count, nativePath(url.path + unfinishedMark + UUID().uuidString), nativePath(url.path))
    }

    @discardableResult public static func usePrivateTemporaryDirectory() throws -> URL? {
        let temporary = FileManager.default.temporaryDirectory, dayAgo = Date(timeIntervalSinceNow: -86_400)
        for name in entries(temporary) ?? [] where isTemporaryName(name) {
            let url = temporary.appendingPathComponent(name)
            guard kind(url) == .file, let changed = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, changed < dayAgo else { continue }
            remove(url)
        }
        return nil
    }

    static func retrying<R>(_ body: () -> R?, whenDenied: Bool = false) -> R? {
        for attempt in 1 ... attempts {
            if let result = body() { return result }
            let error = Int32(bitPattern: GetLastError())
            guard error == ERROR_SHARING_VIOLATION || error == ERROR_LOCK_VIOLATION || whenDenied && error == ERROR_ACCESS_DENIED, attempt < attempts else { break }
            Thread.sleep(forTimeInterval: retryDelay)
        }
        return nil
    }

    public static func kind(_ url: URL) -> Kind {
        let attributes = GetFileAttributesW(nativePath(url.path))
        guard attributes != INVALID_FILE_ATTRIBUTES else {
            let error = Int32(bitPattern: GetLastError())
            let parent = url.deletingLastPathComponent()
            if error == ERROR_PATH_NOT_FOUND { return parent.path != url.path && kind(parent) == .file ? .other : .missing }
            return error == ERROR_FILE_NOT_FOUND ? .missing : .other
        }
        if attributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) != 0 { return .other }
        return attributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0 ? .directory : .file
    }

    public static func size(_ url: URL) -> Int64? {
        var attributes = WIN32_FILE_ATTRIBUTE_DATA()
        guard kind(url) == .file, GetFileAttributesExW(nativePath(url.path), GetFileExInfoStandard, &attributes) else { return nil }
        return Int64(attributes.nFileSizeHigh) << 32 | Int64(attributes.nFileSizeLow)
    }

    public static func availableCapacity(_ directory: URL) -> Int64? {
        var available = ULARGE_INTEGER()
        guard GetDiskFreeSpaceExW(nativePath(directory.path), &available, nil, nil) else { return nil }
        return Int64(clamping: available.QuadPart)
    }

    public static func canonicalPath(_ path: String) -> String? {
        let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        return exists(url) ? url.path : nil
    }

    public static func contents(_ url: URL, maximumLength: Int = maximumLength) -> [UInt8]? {
        guard kind(url) == .file else { return nil }
        let path = nativePath(url.path)
        guard let handle = retrying({ open(path, access: GENERIC_READ, sharing: shared, disposition: OPEN_EXISTING) }, whenDenied: true) else { return nil }
        defer { CloseHandle(handle) }
        var bytes = [UInt8]()
        var buffer = [UInt8](repeating: 0, count: min(maximumLength, 1 << 16) + 1)
        while true {
            var count: DWORD = 0
            guard ReadFile(handle, &buffer, DWORD(buffer.count), &count, nil) else { return nil }
            guard count > 0 else { return bytes }
            bytes += buffer[..<Int(count)]
            guard bytes.count <= maximumLength else { return nil }
        }
    }

    public static func create(_ url: URL, with bytes: [UInt8]) -> Bool {
        guard let handle = open(nativePath(url.path), access: DWORD(GENERIC_WRITE), sharing: 0, disposition: CREATE_NEW) else { return false }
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

    public static func move(_ source: URL, over destination: URL) -> Bool {
        let from = nativePath(source.path)
        let to = nativePath(destination.path)
        return retrying({ MoveFileExW(from, to, DWORD(MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) ? true : nil }, whenDenied: true) ?? false
    }

    @discardableResult public static func remove(_ url: URL) -> Bool {
        let path = nativePath(url.path)
        return retrying({ DeleteFileW(path) ? true : nil }) ?? false
    }

    public static func empty(_ url: URL) {
        guard kind(url) == .file, let handle = open(nativePath(url.path), access: DWORD(GENERIC_WRITE), sharing: shared, disposition: OPEN_EXISTING) else { return }
        defer { CloseHandle(handle) }
        var information = BY_HANDLE_FILE_INFORMATION()
        guard GetFileInformationByHandle(handle, &information), information.nNumberOfLinks == 1 else { return }
        _ = SetEndOfFile(handle)
    }

    public static func makeWritable(_ directory: URL) {}

    public static func removeDirectory(_ url: URL) {
        _ = RemoveDirectoryW(nativePath(url.path))
    }

    public static func makeDirectory(_ url: URL) -> Bool { CreateDirectoryW(nativePath(url.path), nil) }

    public static func synchronize(_ directory: URL) -> Bool { kind(directory) == .directory }

    public static func withExclusiveLock<R>(at url: URL, _ body: () throws -> R) throws -> R {
        let path = nativePath(url.path)
        guard let handle = retrying({ open(path, access: GENERIC_READ | DWORD(GENERIC_WRITE), sharing: shared, disposition: OPEN_ALWAYS) }) else {
            let error = Int32(bitPattern: GetLastError())
            let refused = error == ERROR_ACCESS_DENIED || error == ERROR_WRITE_PROTECT
            throw refused && kind(url) != .directory ? LockFailure.readOnly : LockFailure.unavailable
        }
        defer { CloseHandle(handle) }
        guard kind(url) == .file else { throw LockFailure.unavailable }
        var range = OVERLAPPED()
        guard LockFileEx(handle, DWORD(LOCKFILE_EXCLUSIVE_LOCK), 0, 1, 0, &range) else { throw LockFailure.unavailable }
        defer { UnlockFileEx(handle, 0, 1, 0, &range) }
        return try body()
    }
}
#else
extension PlatformFiles {
    public static func kind(_ url: URL) -> Kind {
        var attributes = stat()
        guard lstat(url.path, &attributes) == 0 else { return errno == ENOENT ? .missing : .other }
        switch attributes.st_mode & S_IFMT {
        case S_IFREG: return .file
        case S_IFDIR: return .directory
        default: return .other
        }
    }

    public static func size(_ url: URL) -> Int64? {
        var attributes = stat()
        guard stat(url.path, &attributes) == 0, attributes.st_mode & S_IFMT == S_IFREG else { return nil }
        return Int64(attributes.st_size)
    }

    public static func availableCapacity(_ directory: URL) -> Int64? {
        #if canImport(Darwin)
        var information = statfs()
        guard statfs(directory.path, &information) == 0 else { return nil }
        let unit = Int64(information.f_bsize)
        #else
        var information = statvfs()
        guard statvfs(directory.path, &information) == 0 else { return nil }
        let unit = Int64(information.f_frsize)
        #endif
        let (bytes, overflow) = Int64(clamping: information.f_bavail).multipliedReportingOverflow(by: unit)
        return overflow ? .max : bytes
    }

    public static func canonicalPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    public static func contents(_ url: URL, maximumLength: Int = maximumLength) -> [UInt8]? {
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

    public static func create(_ url: URL, with bytes: [UInt8]) -> Bool {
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

    public static func move(_ source: URL, over destination: URL) -> Bool { rename(source.path, destination.path) == 0 }

    @discardableResult public static func remove(_ url: URL) -> Bool { unlink(url.path) == 0 }

    public static func empty(_ url: URL) {
        let descriptor = open(url.path, O_WRONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return }
        defer { close(descriptor) }
        var attributes = stat()
        guard fstat(descriptor, &attributes) == 0, attributes.st_mode & S_IFMT == S_IFREG, attributes.st_nlink == 1 else { return }
        _ = ftruncate(descriptor, 0)
    }

    public static func makeWritable(_ directory: URL) {
        var attributes = stat()
        guard lstat(directory.path, &attributes) == 0, attributes.st_mode & S_IFMT == S_IFDIR else { return }
        _ = fchmodat(AT_FDCWD, directory.path, attributes.st_mode & 0o7777 | S_IRWXU, AT_SYMLINK_NOFOLLOW)
    }

    public static func removeDirectory(_ url: URL) { rmdir(url.path) }

    public static func makeDirectory(_ url: URL) -> Bool { mkdir(url.path, 0o700) == 0 }

    public static func synchronize(_ directory: URL) -> Bool {
        let descriptor = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        return flush(descriptor)
    }

    @discardableResult public static func usePrivateTemporaryDirectory() throws -> URL? {
        let present = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        var attributes = stat()
        if stat(present.path, &attributes) == 0, attributes.st_uid == getuid(), attributes.st_mode & (S_IRWXG | S_IRWXO) == 0 {
            keepFromCleaners(present)
            return nil
        }
        var template = Array(present.appendingPathComponent(sessionPrefix + "XXXXXX").path.utf8CString)
        guard mkdtemp(&template) != nil else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let folder = URL(fileURLWithPath: String(cString: template), isDirectory: true)
        guard setenv("TMPDIR", folder.path, 1) == 0 else {
            removeDirectory(folder)
            throw POSIXError(.ENOMEM)
        }
        keepFromCleaners(folder)
        clean(present)
        return folder
    }

    private static func keepFromCleaners(_ folder: URL) {
        let descriptor = open(folder.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        if descriptor >= 0 { _ = flock(descriptor, LOCK_SH | LOCK_NB) }
    }

    private static func cleanSession(_ session: URL) {
        guard let files = entries(session) else { return }
        var kept = Set<String>()
        for name in files where name.hasPrefix("tg_temp_archive_") && name.hasSuffix(queuedMark) {
            let folder = String(name.prefix { $0 != "." })
            if kind(session.appendingPathComponent(folder)) == .directory && kind(session.appendingPathComponent(name)) == .file { kept.formUnion([folder, name]) }
        }
        for name in files where !kept.contains(name) { try? FileManager.default.removeItem(at: session.appendingPathComponent(name)) }
        if kept.isEmpty { removeDirectory(session) }
    }

    private static func clean(_ shared: URL) {
        for name in entries(shared) ?? [] where name.hasPrefix(sessionPrefix) || isTemporaryName(name) {
            let url = shared.appendingPathComponent(name), descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard descriptor >= 0 else { continue }
            defer { close(descriptor) }
            var attributes = stat()
            guard fstat(descriptor, &attributes) == 0, attributes.st_uid == getuid() else { continue }
            if isTemporaryName(name), attributes.st_mode & S_IFMT == S_IFREG, attributes.st_nlink == 1 { _ = fchmod(descriptor, S_IRUSR | S_IWUSR) }
            guard name.hasPrefix(sessionPrefix), name.utf8.count == sessionPrefix.utf8.count + 6, attributes.st_mode & (S_IFMT | 0o777) == S_IFDIR | S_IRWXU,
                  let changed = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, changed.timeIntervalSinceNow < -60,
                  flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { continue }
            cleanSession(url)
        }
    }

    public static func withExclusiveLock<R>(at url: URL, _ body: () throws -> R) throws -> R {
        let descriptor = open(url.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw errno == EACCES || errno == EROFS ? LockFailure.readOnly : LockFailure.unavailable }
        defer { close(descriptor) }
        while flock(descriptor, LOCK_EX) != 0 {
            guard errno == EINTR else { throw LockFailure.unavailable }
        }
        defer { _ = flock(descriptor, LOCK_UN) }
        return try body()
    }
}
#endif
