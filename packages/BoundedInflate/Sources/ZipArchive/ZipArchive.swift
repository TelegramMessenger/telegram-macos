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
        let files = ZipSource.files(in: paths)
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
    let path: String
    let name: String

    static func files(in paths: [URL]) -> [ZipSource] {
        paths.flatMap { url in
            isDirectory(url.path) ? contents(of: url) : [ZipSource(path: target(of: url), name: url.lastPathComponent)]
        }
    }

    #if os(Windows)
    private static func target(of url: URL) -> String { url.followingLinks.path }

    private static func contents(of directory: URL, named folder: String? = nil) -> [ZipSource] {
        let folder = folder ?? directory.lastPathComponent.filter { $0 != ":" }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.flatMap { name -> [ZipSource] in
            let url = directory.appendingPathComponent(name), name = folder + "/" + name
            guard !isLink(url.path) else { return [] }
            return isDirectory(url.path) ? contents(of: url, named: name) : [ZipSource(path: url.path, name: name)]
        }
    }
    #else
    private static func target(of url: URL) -> String { url.resolvingSymlinksInPath().path }

    private static func contents(of directory: URL) -> [ZipSource] {
        var files: [ZipSource] = []
        let names = FileManager.default.enumerator(atPath: directory.path + "/.")
        while let name = names?.nextObject() as? String {
            let path = directory.appendingPathComponent(name).path
            guard !isLink(path), !isDirectory(path) else { continue }
            files.append(ZipSource(path: path, name: (directory.lastPathComponent as NSString).appendingPathComponent(name)))
        }
        return files
    }
    #endif

    static func isLink(_ path: String) -> Bool {
        #if os(Windows)
        return Platform.current.regularFiles.isLink(path)
        #else
        return (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) != nil
        #endif
    }

    static func isDirectory(_ path: String) -> Bool {
        #if os(Windows)
        if Platform.current.regularFiles.isOwnedDirectory(path) { return true }
        #endif
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    func attributes() -> (size: Double, modified: Date?) {
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        return ((attributes?[.size] as? NSNumber)?.doubleValue ?? 0, attributes?[.modificationDate] as? Date)
    }
}
