import Foundation
#if os(Windows)
import PlatformServices
#endif

public enum ZipError: Error {
    case zipFail
    case sizeLimit
}

public enum ZipArchive {
    static let sizeLimit = 1500.0 * 1024 * 1024

    @discardableResult
    public static func write(_ paths: [URL], to destination: URL, progress: (Double) -> Void = { _ in }, isCancelled: () -> Bool = { false }) throws -> Bool {
        guard let files = try ZipSource.files(in: paths, isCancelled: isCancelled) else { return false }
        var total = 0.0
        for file in files {
            guard !isCancelled() else { return false }
            total += file.attributes().size
            guard total <= sizeLimit else { throw ZipError.sizeLimit }
        }
        progress(0)
        let archive = try ZipWriter(destination.path)
        do {
            var position = 0.0
            for file in files {
                guard !isCancelled() else {
                    archive.discard()
                    return false
                }
                guard let input = try ZipFile(reading: file.path) else { continue }
                defer { input.close() }
                let attributes = file.attributes()
                guard try archive.add(input, name: file.name, modified: attributes.modified, isCancelled: isCancelled) else {
                    archive.discard()
                    return false
                }
                position += attributes.size
                progress(total > 0 ? min(1, position / total) : 1)
            }
            try archive.finish()
        } catch {
            archive.discard()
            throw error
        }
        progress(1)
        return true
    }
}

struct ZipSource {
    private static let systemFolders: Set = ["lost+found", ".Trashes", ".Spotlight-V100", ".fseventsd", ".DocumentRevisions-V100", ".TemporaryItems", ".Trash"]
    private static let windowsSystemFolders: Set = ["system volume information", "$recycle.bin"]

    let path: String
    let name: String
    var isInSystemFolder = false

    static func files(in paths: [URL], isCancelled: () -> Bool = { false }, isVolumeRoot: (String) -> Bool = ZipSource.isVolumeRoot) throws -> [ZipSource]? {
        var files: [ZipSource] = []
        for url in paths {
            if isDirectory(url.path) {
                guard let contents = try contents(of: url, isCancelled: isCancelled, isVolumeRoot: isVolumeRoot) else { return nil }
                files += contents
            } else {
                files.append(ZipSource(path: target(of: url), name: url.lastPathComponent))
            }
        }
        return files
    }

    private static func contents(of directory: URL, isCancelled: () -> Bool, isVolumeRoot: (String) -> Bool) throws -> [ZipSource]? {
        var files: [ZipSource] = [], pending = try ZipSource(path: directory.path, name: folderName(of: directory)).entries(isVolumeRoot)
        while let entry = pending.popLast() {
            guard !isCancelled() else { return nil }
            if isLink(entry.path) { continue }
            if !isDirectory(entry.path) {
                files.append(entry)
            } else {
                do { pending += try entry.entries(isVolumeRoot) } catch where entry.isInSystemFolder { continue }
            }
        }
        return files
    }

    private func entries(_ isVolumeRoot: (String) -> Bool) throws -> [ZipSource] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: path) else { throw ZipError.zipFail }
        let (path, name) = (path.hasSuffix("/") ? path : path + "/", name.hasSuffix("/") ? name : name + "/")
        return names.reversed().map { entry in
            let isTrash = entry.hasPrefix(".Trash-") && entry.count > 7 && entry.dropFirst(7).allSatisfy { ("0" ... "9").contains($0) }
            let isSystem = isTrash || Self.systemFolders.contains(entry) || Self.windowsSystemFolders.contains(entry.lowercased())
            return ZipSource(path: path + entry, name: name + entry, isInSystemFolder: isInSystemFolder || isSystem && isVolumeRoot(path))
        }
    }

    private static func isExistingDirectory(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    #if os(Windows)
    private static func target(of url: URL) -> String { url.followingLinks.path }
    private static func folderName(of directory: URL) -> String { directory.lastPathComponent.filter { $0 != ":" } }
    static func isVolumeRoot(_ path: String) -> Bool { path.count == 3 && path.dropFirst().first == ":" }
    static func isLink(_ path: String) -> Bool { Platform.current.regularFiles.isLink(path) }
    static func isDirectory(_ path: String) -> Bool { Platform.current.regularFiles.isOwnedDirectory(path) || isExistingDirectory(path) }
    #else
    private static func target(of url: URL) -> String { url.resolvingSymlinksInPath().path }
    private static func folderName(of directory: URL) -> String { directory.lastPathComponent }

    static func isVolumeRoot(_ path: String) -> Bool {
        let manager = FileManager.default
        guard let folder = try? manager.attributesOfItem(atPath: path + "/."), let parent = try? manager.attributesOfItem(atPath: path + "/.."),
              let device = folder[.systemNumber] as? NSNumber, let parentDevice = parent[.systemNumber] as? NSNumber else { return false }
        return device != parentDevice || folder[.systemFileNumber] as? NSNumber == parent[.systemFileNumber] as? NSNumber
    }

    static func isLink(_ path: String) -> Bool { (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) != nil }
    static func isDirectory(_ path: String) -> Bool { isExistingDirectory(path) }
    #endif

    func attributes() -> (size: Double, modified: Date?) {
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        return ((attributes?[.size] as? NSNumber)?.doubleValue ?? 0, attributes?[.modificationDate] as? Date)
    }
}
