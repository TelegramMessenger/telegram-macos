import Foundation

public final class HarnessStorageLocation: @unchecked Sendable {
    private let lock = NSLock()
    private var value: URL?

    public init(_ url: URL? = nil) {
        value = url
    }

    public var url: URL? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
        set {
            lock.lock()
            value = newValue
            lock.unlock()
        }
    }
}

public enum VMStorage {
    public static let folderName = "Dictator VM"
    public static let folderNames = [folderName, "Teleharness VM"]
    public static let movedDirectories = ["vm", "cache"]
    public static let spareBytes: Int64 = 1 << 30
    public static let sparselessFileSystems: Set<String> = ["exfat", "msdos", "fat", "fat32", "vfat", "ntfs", "smbfs", "afpfs", "nfs", "webdav"]

    public enum Problem: Equatable {
        case insideDefault
        case sameLocation
        case nestedLocation
        case notWritable
        case notEnoughSpace(needed: Int64, free: Int64)
    }

    public enum Warning: Equatable {
        case noSparseFiles(String)
    }

    public struct Check: Equatable {
        public let problem: Problem?
        public let warnings: [Warning]

        public init(problem: Problem?, warnings: [Warning]) {
            self.problem = problem
            self.warnings = warnings
        }
    }

    public enum Availability: Equatable {
        case local
        case available(volume: String?)
        case missing(volume: String)
    }

    public static func storageRoot(forPicked folder: URL, exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
        let standardized = folder.standardizedFileURL
        if folderNames.contains(standardized.lastPathComponent) {
            return standardized
        }
        let folders = folderNames.map { standardized.appendingPathComponent($0, isDirectory: true) }
        return folders.first(where: exists) ?? folders[0]
    }

    public static func isInside(_ url: URL, _ parent: URL) -> Bool {
        let path = url.standardizedFileURL.path
        let base = parent.standardizedFileURL.path
        return path == base || path.hasPrefix(base.hasSuffix("/") ? base : base + "/")
    }

    public static func check(target: URL, defaultRoot: URL, current: URL, writable: Bool, freeBytes: Int64, neededBytes: Int64, fileSystem: String?) -> Check {
        let movingHome = target.standardizedFileURL.path == defaultRoot.standardizedFileURL.path
        let warnings: [Warning] = fileSystem.map { $0.lowercased() }.flatMap { sparselessFileSystems.contains($0) ? [.noSparseFiles($0)] : nil } ?? []
        let resolvedTarget = target.resolvingSymlinksInPath().standardizedFileURL
        let resolvedCurrent = current.resolvingSymlinksInPath().standardizedFileURL
        if resolvedTarget.path == resolvedCurrent.path {
            return Check(problem: .sameLocation, warnings: [])
        }
        if !movingHome, isInside(target, defaultRoot) {
            return Check(problem: .insideDefault, warnings: [])
        }
        if !movingHome, isInside(resolvedTarget, resolvedCurrent) || isInside(resolvedCurrent, resolvedTarget) {
            return Check(problem: .nestedLocation, warnings: [])
        }
        if !writable {
            return Check(problem: .notWritable, warnings: warnings)
        }
        if freeBytes < neededBytes + spareBytes {
            return Check(problem: .notEnoughSpace(needed: neededBytes + spareBytes, free: freeBytes), warnings: warnings)
        }
        return Check(problem: nil, warnings: warnings)
    }

    public static func volumeRoot(of url: URL) -> URL? {
        let components = url.standardizedFileURL.pathComponents
        guard components.count >= 3, components[1] == "Volumes" else {
            return nil
        }
        return URL(fileURLWithPath: "/Volumes/" + components[2], isDirectory: true)
    }

    public static func volumeName(of url: URL) -> String? {
        return volumeRoot(of: url)?.lastPathComponent
    }

    public static func availability(location: URL?, exists: (String) -> Bool) -> Availability {
        guard let location else {
            return .local
        }
        let volume = volumeRoot(of: location)
        if let volume, !exists(volume.path) {
            return .missing(volume: volume.lastPathComponent)
        }
        guard exists(location.path) else {
            return .missing(volume: volume?.lastPathComponent ?? location.lastPathComponent)
        }
        return .available(volume: volume?.lastPathComponent)
    }

    public static func matches(volume: URL, location: URL?) -> Bool {
        guard let location else {
            return false
        }
        return isInside(location, volume)
    }

    public static func isMissingMessage(_ value: String) -> Bool {
        return CoreL10n.languages.contains { language in
            let format = CoreL10n.string("vmStorage.drive.missing", language: language)
            let prefix = format.components(separatedBy: "%1$@").first ?? format
            return !prefix.isEmpty && value.hasPrefix(prefix)
        }
    }

    public static func missingMessage(volume: String, language: String? = nil) -> String {
        return CoreL10n.string("vmStorage.drive.missing", language: language, arguments: [volume]) //TODOLANG
    }

    public static func message(_ problem: Problem) -> String {
        message(problem, language: nil)
    }

    public static func message(_ problem: Problem, language: String?) -> String {
        switch problem {
        case .insideDefault:
            return CoreL10n.string("vmStorage.folder.outside", language: language) //TODOLANG
        case .sameLocation:
            return CoreL10n.string("vmStorage.same", language: language) //TODOLANG
        case .nestedLocation:
            return CoreL10n.string("vmStorage.nested", language: language) //TODOLANG
        case .notWritable:
            return CoreL10n.string("vmStorage.notWritable", language: language) //TODOLANG
        case let .notEnoughSpace(needed, free):
            return CoreL10n.string("vmStorage.space", language: language, arguments: [bytes(free), bytes(needed)]) //TODOLANG
        }
    }

    public static func message(_ warning: Warning) -> String {
        message(warning, language: nil)
    }

    public static func message(_ warning: Warning, language: String?) -> String {
        switch warning {
        case let .noSparseFiles(kind):
            return CoreL10n.string("vmStorage.sparse", language: language, arguments: [kind.uppercased()]) //TODOLANG
        }
    }

    public static func bytes(_ value: Int64) -> String {
        return ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }
}
