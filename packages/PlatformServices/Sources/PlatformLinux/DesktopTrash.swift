#if !os(Windows)
import Foundation
import PlatformServices

public final class DesktopTrash {
    private typealias Location = (directory: String, base: String?)

    private let files = FileManager.default
    private let dataDirectory: String
    private let userID: UInt32
    private let lock = NSLock()
    private let allowedPathCharacters = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()/")

    public convenience init() {
        self.init(dataDirectory: DesktopEntryText.directory("XDG_DATA_HOME", fallback: "/.local/share", environment: ProcessInfo.processInfo.environment, home: NSHomeDirectory()), userID: UInt32(geteuid()))
    }

    init(dataDirectory: String, userID: UInt32) {
        self.dataDirectory = dataDirectory
        self.userID = userID
    }

    public func recycle(_ urls: [URL], completion: (([URL: URL], Error?) -> Void)?) {
        lock.lock()
        var moved: [URL: URL] = [:]
        var failure: Error?
        for url in urls {
            do { moved[url] = try move(url) }
            catch { failure = failure ?? error }
        }
        lock.unlock()
        completion?(moved, failure)
    }

    public func trash(_ url: URL) throws -> URL {
        lock.lock()
        defer { lock.unlock() }
        return try move(url)
    }

    private func move(_ url: URL) throws -> URL {
        guard DesktopWorkspace.isLocalFileURL(url), !url.absoluteString.lowercased().contains("%2f") else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        var path = url.relativePath
        let name = path.pathWithSingleSlashes.lastPathComponent
        guard !["", "/", ".", ".."].contains(name) else { throw CocoaError(.fileWriteNoPermission) }
        if let base = url.baseURL, !path.hasPrefix("/") {
            let directory = base.hasDirectoryPath ? base : base.deletingLastPathComponent()
            path = directory.appendingPathComponent(path).path
        }
        guard let attributes = try? files.attributesOfItem(atPath: path) else { throw CocoaError(.fileNoSuchFile) }
        let parent = URL(fileURLWithPath: path).deletingLastPathComponent().resolvingSymlinksInPath().path
        let source = (parent as NSString).appendingPathComponent(name)
        let isDirectory = attributes[.type] as? FileAttributeType == .typeDirectory
        guard let sourceDevice = device(of: isDirectory ? source : parent) else { throw CocoaError(.fileReadUnknown) }

        let location: Location
        if sourceDevice == device(of: existingAncestor(of: dataDirectory)) {
            let directory = (dataDirectory as NSString).appendingPathComponent("Trash")
            try prepare(directory, parents: true)
            location = Location(directory: directory, base: nil)
        } else {
            location = try volumeLocation(from: isDirectory ? source : parent, device: sourceDevice)
        }
        let filesDirectory = (location.directory as NSString).appendingPathComponent("files")
        let infoDirectory = (location.directory as NSString).appendingPathComponent("info")
        try prepare(filesDirectory, parents: false)
        try prepare(infoDirectory, parents: false)
        guard !isInside(location.directory, source), !(isDirectory && isInside(source, location.directory)) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }

        var recorded = source
        if let base = location.base, isInside(source, base), source != base {
            recorded = String(source.dropFirst(base.count + (base.hasSuffix("/") ? 0 : 1)))
        }
        let encoded = recorded.addingPercentEncoding(withAllowedCharacters: allowedPathCharacters) ?? recorded
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        let contents = Data("[Trash Info]\nPath=\(encoded)\nDeletionDate=\(formatter.string(from: Date()))\n".utf8)

        for index in 1..<100_000 {
            let candidate = candidateName(name, index: index)
            let info = URL(fileURLWithPath: infoDirectory).appendingPathComponent(candidate + ".trashinfo")
            let destination = (filesDirectory as NSString).appendingPathComponent(candidate)
            do { try Data().write(to: info, options: .withoutOverwriting) }
            catch let error as CocoaError where error.code == .fileWriteFileExists { continue }
            if exists(destination) {
                try? files.removeItem(at: info)
                continue
            }
            do {
                try contents.write(to: info, options: .atomic)
                try files.moveItem(atPath: source, toPath: destination)
                return URL(fileURLWithPath: destination)
            } catch {
                try? files.removeItem(at: info)
                throw error
            }
        }
        throw CocoaError(.fileWriteFileExists)
    }

    private func volumeLocation(from directory: String, device sourceDevice: NSNumber) throws -> Location {
        var top = URL(fileURLWithPath: directory).resolvingSymlinksInPath().path
        while top != "/" {
            let parent = top.pathWithSingleSlashes.deletingLastPathComponent
            guard device(of: URL(fileURLWithPath: parent).resolvingSymlinksInPath().path) == sourceDevice else { break }
            top = parent
        }
        let shared = (top as NSString).appendingPathComponent(".Trash")
        if let attributes = try? files.attributesOfItem(atPath: shared),
           attributes[.type] as? FileAttributeType == .typeDirectory,
           ((attributes[.posixPermissions] as? NSNumber)?.intValue ?? 0) & 0o1000 != 0 {
            let userDirectory = (shared as NSString).appendingPathComponent(String(userID))
            if (try? prepare(userDirectory, parents: false, owner: userID)) != nil {
                return Location(directory: userDirectory, base: top)
            }
        }
        let userDirectory = (top as NSString).appendingPathComponent(".Trash-\(userID)")
        try prepare(userDirectory, parents: false, owner: userID)
        return Location(directory: userDirectory, base: top)
    }

    private func prepare(_ path: String, parents: Bool, owner: UInt32? = nil) throws {
        if let attributes = try? files.attributesOfItem(atPath: path) {
            guard attributes[.type] as? FileAttributeType == .typeDirectory else { throw CocoaError(.fileWriteFileExists) }
            if let owner, (attributes[.ownerAccountID] as? NSNumber)?.uint32Value != owner { throw CocoaError(.fileWriteNoPermission) }
            return
        }
        try files.createDirectory(atPath: path, withIntermediateDirectories: parents, attributes: [.posixPermissions: 0o700])
        if let owner, let attributes = try? files.attributesOfItem(atPath: path),
           (attributes[.ownerAccountID] as? NSNumber)?.uint32Value != owner {
            throw CocoaError(.fileWriteNoPermission)
        }
    }

    private func candidateName(_ name: String, index: Int) -> String {
        var base = name
        let suffix = index == 1 ? "" : ".\(index)"
        let limit = 255 - ".trashinfo".utf8.count - suffix.utf8.count
        while base.utf8.count > limit { base.removeFirst() }
        guard !base.isEmpty, base != ".", base != ".." else { return "file" + suffix }
        guard index > 1, let dot = base.firstIndex(of: "."), dot != base.startIndex else { return base + suffix }
        return "\(base[..<dot])\(suffix)\(base[dot...])"
    }

    private func device(of path: String) -> NSNumber? {
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        return (try? files.attributesOfItem(atPath: resolved))?[.systemNumber] as? NSNumber
    }

    private func existingAncestor(of path: String) -> String {
        var current = path
        while !exists(current), current != "/", !current.isEmpty {
            current = current.pathWithSingleSlashes.deletingLastPathComponent
        }
        return current
    }

    private func exists(_ path: String) -> Bool { (try? files.attributesOfItem(atPath: path)) != nil }

    private func isInside(_ path: String, _ directory: String) -> Bool {
        path == directory || path.hasPrefix(directory.hasSuffix("/") ? directory : directory + "/")
    }
}
#endif

enum DesktopEntryText {
    static func directory(_ variable: String, fallback: String, environment: [String: String], home: String) -> String {
        environment[variable].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? home + fallback
    }
}
