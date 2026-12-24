import Foundation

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
                guard let input = try file.open() else { continue }
                defer { close(input) }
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
            isDirectory(url.path) ? contents(of: url) : [ZipSource(path: url.resolvingSymlinksInPath().path, name: url.lastPathComponent)]
        }
    }

    private static func contents(of directory: URL) -> [ZipSource] {
        var files: [ZipSource] = []
        let names = FileManager.default.enumerator(atPath: directory.path)
        while let name = names?.nextObject() as? String {
            let path = directory.appendingPathComponent(name).path
            guard (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) == nil, !isDirectory(path) else { continue }
            files.append(ZipSource(path: path, name: (directory.lastPathComponent as NSString).appendingPathComponent(name)))
        }
        return files
    }

    private static func isDirectory(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    func attributes() -> (size: Double, modified: Date?) {
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        return ((attributes?[.size] as? NSNumber)?.doubleValue ?? 0, attributes?[.modificationDate] as? Date)
    }

    func open() throws -> Int32? {
        let descriptor = Foundation.open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else {
            guard errno == ELOOP else { throw ZipError.zipFail }
            return nil
        }
        var status = stat()
        guard fstat(descriptor, &status) == 0 else {
            close(descriptor)
            throw ZipError.zipFail
        }
        guard status.st_mode & S_IFMT == S_IFREG else {
            close(descriptor)
            return nil
        }
        return descriptor
    }
}
