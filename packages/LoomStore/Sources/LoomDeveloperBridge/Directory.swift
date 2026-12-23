#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import DeveloperSocket
import Foundation

public final class DeveloperDirectory {
    let fd: Int32
    public let url: URL

    private static var denied: DeveloperBridgeError {
        DeveloperBridgeError("invalid_path", "Expected a regular project file inside the selected folder.")
    }

    private init(fd: Int32, url: URL) {
        self.fd = fd
        self.url = url
    }

    public convenience init(_ url: URL) throws {
        #if os(macOS)
        let path = ["/var", "/tmp"].contains(where: { url.path == $0 || url.path.hasPrefix($0 + "/") }) ? "/private" + url.path : url.path
        #else
        let path = url.path
        #endif
        guard path.hasPrefix("/"), !path.utf8.contains(0) else { throw Self.denied }
        var parent = open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard parent >= 0 else { throw Self.denied }
        #if os(macOS)
        var links = O_NOFOLLOW
        #else
        var links: Int32 = 0
        #endif
        for part in path.split(separator: "/") {
            let child = Self.component(String(part)) ? openat(parent, String(part), O_RDONLY | O_DIRECTORY | links | O_CLOEXEC) : -1
            close(parent)
            guard child >= 0 else { throw Self.denied }
            parent = child
            links = O_NOFOLLOW
        }
        self.init(fd: parent, url: url)
    }

    public static func privateFolder(_ url: URL) throws -> DeveloperDirectory {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let folder = try DeveloperDirectory(url)
        var info = stat()
        guard fstat(folder.fd, &info) == 0, info.st_uid == geteuid(), fchmod(folder.fd, 0o700) == 0 else { throw denied }
        return folder
    }

    deinit { close(fd) }

    private static func component(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.utf8.contains(0)
    }

    private func parent(_ path: String, create: Bool = false) throws -> (DeveloperDirectory, String) {
        let parts = path.components(separatedBy: "/")
        guard parts.count <= 16, path.utf8.count <= 4096, parts.allSatisfy(Self.component), let leaf = parts.last else { throw Self.denied }
        var directory = self
        for part in parts.dropLast() {
            if create && mkdirat(directory.fd, part, 0o700) != 0 && errno != EEXIST { throw Self.denied }
            let child = openat(directory.fd, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard child >= 0 else { throw Self.denied }
            directory = DeveloperDirectory(fd: child, url: directory.url.appendingPathComponent(part))
        }
        return (directory, leaf)
    }

    private func regular(_ name: String) throws -> stat? {
        var info = stat()
        if fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) != 0 {
            if errno == ENOENT { return nil }
            throw Self.denied
        }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else { throw Self.denied }
        return info
    }

    public struct FileIdentity: Equatable {
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let seconds: Int
        let nanoseconds: Int
    }

    public func folderIdentity() throws -> String {
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw Self.denied }
        #if canImport(Darwin)
        let created = info.st_birthtimespec
        #else
        let created = loom_directory_creation_time(fd)
        #endif
        return "\(info.st_dev):\(info.st_ino):\(created.tv_sec):\(created.tv_nsec)"
    }

    public func identity(_ path: String) throws -> FileIdentity? {
        let (folder, leaf) = try parent(path)
        return try folder.regular(leaf).map {
            #if canImport(Darwin)
            let modified = $0.st_mtimespec
            #else
            let modified = $0.st_mtim
            #endif
            return FileIdentity(device: $0.st_dev, inode: $0.st_ino, size: $0.st_size,
                                seconds: modified.tv_sec, nanoseconds: modified.tv_nsec)
        }
    }

    public func exists(_ path: String) throws -> Bool {
        let (folder, leaf) = try parent(path)
        return try folder.regular(leaf) != nil
    }

    public func read(_ path: String, limit: Int = DeveloperWire.fileLimit) throws -> Data {
        let (folder, leaf) = try parent(path)
        _ = try folder.regular(leaf)
        let file = openat(folder.fd, leaf, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { throw Self.denied }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else { throw Self.denied }
        guard info.st_size <= limit else { throw DeveloperBridgeError("too_large", "File exceeds the size limit.") }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 32768)
        while true {
            #if canImport(Darwin)
            let count = Darwin.read(file, &buffer, buffer.count)
            #elseif canImport(Glibc)
            let count = Glibc.read(file, &buffer, buffer.count)
            #elseif canImport(Musl)
            let count = Musl.read(file, &buffer, buffer.count)
            #endif
            if count == 0 { return data }
            if count < 0 && errno == EINTR { continue }
            guard count > 0, count <= limit - data.count else { throw Self.denied }
            data.append(contentsOf: buffer.prefix(count))
        }
    }

    public func write(_ path: String, bytes: Data, preservePermissions: Bool = true, beforeReplace: () throws -> Void = {}) throws {
        guard bytes.count <= DeveloperWire.fileLimit else { throw DeveloperBridgeError("too_large", "File exceeds 4 MiB.") }
        let (folder, leaf) = try parent(path, create: true)
        let previous = try folder.regular(leaf)
        let temp = ".loom-" + UUID().uuidString
        let file = openat(folder.fd, temp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard file >= 0 else { throw Self.denied }
        defer { close(file); unlinkat(folder.fd, temp, 0) }
        try DeveloperIO.write(bytes, fd: file)
        if preservePermissions, let previous, fchmod(file, previous.st_mode & 0o777) != 0 { throw Self.denied }
        try beforeReplace()
        guard renameat(folder.fd, temp, folder.fd, leaf) == 0 else { throw Self.denied }
    }

    public func remove(_ path: String) throws {
        let (folder, leaf) = try parent(path)
        guard try folder.regular(leaf) != nil, unlinkat(folder.fd, leaf, 0) == 0 else { throw Self.denied }
    }

    private static func directoryNames(_ descriptor: Int32, limit: Int) -> [String]? {
        guard limit >= 0 else { return nil }
        var list = LoomDirectoryEntryList()
        guard loom_directory_list_names(descriptor, limit, &list) else { return nil }
        defer { loom_directory_free_names(&list) }
        var names: [String] = []
        names.reserveCapacity(list.count)
        for index in 0..<list.count {
            guard let entry = loom_directory_entry_at(&list, index),
                  let name = String(validatingUTF8: entry) else { return nil }
            names.append(name)
        }
        return names
    }

    public func files(allowed: (String) -> Bool, descend: (String) -> Bool, limit: Int = 768) throws -> [String] {
        var remaining = limit
        var paths: [String] = []
        func walk(_ directory: DeveloperDirectory, prefix: String) throws {
            guard let names = Self.directoryNames(directory.fd, limit: remaining) else { throw Self.denied }
            remaining -= names.count
            for name in names where !name.hasPrefix(".") {
                let path = prefix + name
                var info = stat()
                guard fstatat(directory.fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw Self.denied }
                if info.st_mode & S_IFMT == S_IFDIR && descend(path) {
                    let child = openat(directory.fd, name, O_RDONLY | O_NOFOLLOW | O_DIRECTORY | O_CLOEXEC)
                    guard child >= 0 else { throw Self.denied }
                    try walk(DeveloperDirectory(fd: child, url: directory.url.appendingPathComponent(name)), prefix: path + "/")
                } else if allowed(path), info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 {
                    paths.append(path)
                }
            }
        }
        try walk(self, prefix: "")
        return paths.sorted()
    }
}

extension DeveloperDirectory {
    public func exclusively<T>(_ body: () throws -> T) throws -> T {
        let lock = openat(fd, ".lock", O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard lock >= 0 else { throw Self.denied }
        defer { close(lock) }
        guard flock(lock, LOCK_EX) == 0 else { throw Self.denied }
        return try body()
    }
}
