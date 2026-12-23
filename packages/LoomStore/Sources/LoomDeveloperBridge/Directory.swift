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
        #if os(Windows)
        let path = url.path
        guard !path.isEmpty, !path.utf8.contains(0) else { throw Self.denied }
        let opened = loom_folder_open(-1, path, false)
        guard opened >= 0 else { throw Self.denied }
        self.init(fd: opened, url: url)
        #else
        #if os(macOS)
        let path = ["/var", "/tmp"].contains(where: { url.path == $0 || url.path.hasPrefix($0 + "/") }) ? "/private" + url.path : url.path
        #else
        let path = url.path
        #endif
        guard path.hasPrefix("/"), !path.utf8.contains(0) else { throw Self.denied }
        var parent = loom_folder_open(-1, "/", true)
        guard parent >= 0 else { throw Self.denied }
        #if os(macOS)
        var follow = false
        #else
        var follow = true
        #endif
        for part in path.split(separator: "/") {
            let child = Self.component(String(part)) ? loom_folder_open(parent, String(part), follow) : -1
            loom_file_close(parent)
            guard child >= 0 else { throw Self.denied }
            parent = child
            follow = false
        }
        self.init(fd: parent, url: url)
        #endif
    }

    public static func privateFolder(_ url: URL) throws -> DeveloperDirectory {
        #if os(Windows)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        #else
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        #endif
        let folder = try DeveloperDirectory(url)
        var info = LoomFileInfo()
        guard loom_file_info(folder.fd, &info), info.owned, loom_file_set_permissions(folder.fd, 0o700) else { throw denied }
        return folder
    }

    deinit { loom_file_close(fd) }

    private static func component(_ name: String) -> Bool {
        #if os(Windows)
        return !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\\") && !name.contains(":") && !name.utf8.contains(0)
        #else
        return !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.utf8.contains(0)
        #endif
    }

    private func parent(_ path: String, create: Bool = false) throws -> (DeveloperDirectory, String) {
        let parts = path.components(separatedBy: "/")
        guard parts.count <= 16, path.utf8.count <= 4096, parts.allSatisfy(Self.component), let leaf = parts.last else { throw Self.denied }
        var directory = self
        for part in parts.dropLast() {
            if create && !loom_folder_create(directory.fd, part) { throw Self.denied }
            let child = loom_folder_open(directory.fd, part, false)
            guard child >= 0 else { throw Self.denied }
            directory = DeveloperDirectory(fd: child, url: directory.url.appendingPathComponent(part))
        }
        return (directory, leaf)
    }

    private func regular(_ name: String) throws -> LoomFileInfo? {
        var info = LoomFileInfo()
        guard loom_file_info_at(fd, name, &info) else { throw Self.denied }
        if info.kind == LoomFileMissing { return nil }
        guard info.kind == LoomFileRegular, info.single_link else { throw Self.denied }
        return info
    }

    public struct FileIdentity: Equatable {
        let device: Int64
        let inode: UInt64
        let size: Int64
        let seconds: Int64
        let nanoseconds: Int64
    }

    public func folderIdentity() throws -> String {
        var info = LoomFileInfo()
        var seconds: Int64 = 0, nanoseconds: Int64 = 0
        guard loom_file_info(fd, &info), loom_folder_created(fd, &seconds, &nanoseconds) else { throw Self.denied }
        return "\(info.device):\(info.inode):\(seconds):\(nanoseconds)"
    }

    public func identity(_ path: String) throws -> FileIdentity? {
        let (folder, leaf) = try parent(path)
        return try folder.regular(leaf).map {
            FileIdentity(device: $0.device, inode: $0.inode, size: $0.size,
                         seconds: $0.modified_seconds, nanoseconds: $0.modified_nanoseconds)
        }
    }

    public func exists(_ path: String) throws -> Bool {
        let (folder, leaf) = try parent(path)
        return try folder.regular(leaf) != nil
    }

    public func read(_ path: String, limit: Int = DeveloperWire.fileLimit) throws -> Data {
        let (folder, leaf) = try parent(path)
        _ = try folder.regular(leaf)
        let file = loom_file_open(folder.fd, leaf)
        guard file >= 0 else { throw Self.denied }
        defer { loom_file_close(file) }
        var info = LoomFileInfo()
        guard loom_file_info(file, &info), info.kind == LoomFileRegular, info.single_link else { throw Self.denied }
        guard info.size <= limit else { throw DeveloperBridgeError("too_large", "File exceeds the size limit.") }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 32768)
        while true {
            var count = 0
            guard loom_file_read(file, &buffer, buffer.count, &count) else { throw Self.denied }
            if count == 0 { return data }
            guard count <= limit - data.count else { throw Self.denied }
            data.append(contentsOf: buffer.prefix(count))
        }
    }

    public func write(_ path: String, bytes: Data, preservePermissions: Bool = true, beforeReplace: () throws -> Void = {}) throws {
        guard bytes.count <= DeveloperWire.fileLimit else { throw DeveloperBridgeError("too_large", "File exceeds 4 MiB.") }
        let (folder, leaf) = try parent(path, create: true)
        let previous = try folder.regular(leaf)
        let temp = ".loom-" + UUID().uuidString
        let file = loom_file_create(folder.fd, temp)
        guard file >= 0 else { throw Self.denied }
        defer { loom_file_close(file); _ = loom_file_remove(folder.fd, temp) }
        try DeveloperIO.write(bytes, fd: file)
        if preservePermissions, let previous, !loom_file_set_permissions(file, previous.permissions) { throw Self.denied }
        try beforeReplace()
        guard loom_file_replace(folder.fd, temp, leaf) else { throw Self.denied }
    }

    public func remove(_ path: String) throws {
        let (folder, leaf) = try parent(path)
        guard try folder.regular(leaf) != nil, loom_file_remove(folder.fd, leaf) else { throw Self.denied }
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
                var info = LoomFileInfo()
                guard loom_file_info_at(directory.fd, name, &info), info.kind != LoomFileMissing else { throw Self.denied }
                if info.kind == LoomFileFolder && descend(path) {
                    let child = loom_folder_open(directory.fd, name, false)
                    guard child >= 0 else { throw Self.denied }
                    try walk(DeveloperDirectory(fd: child, url: directory.url.appendingPathComponent(name)), prefix: path + "/")
                } else if allowed(path), info.kind == LoomFileRegular, info.single_link {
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
        let lock = loom_file_lock(fd, ".lock", true)
        guard lock >= 0 else { throw Self.denied }
        defer { loom_file_close(lock) }
        return try body()
    }
}
