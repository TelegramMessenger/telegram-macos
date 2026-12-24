import Foundation

final class USDFiles {
    private static let maxArchives = 16

    private let limit: Int
    private let resource: ((String, Int) -> Data?)?
    private var archives: [(folder: String, archive: USDZArchive)] = []
    private var loadedBytes = 0

    init(limit: Int, isPackage: Bool, resource: @escaping (String, Int) -> Data?) {
        self.limit = limit
        self.resource = isPackage ? nil : resource
    }

    func layer(_ bytes: [UInt8], named name: String, depth: Int = 0) throws -> (layer: USDLayer, name: String) {
        loadedBytes += bytes.count
        guard loadedBytes / 3 <= limit else { throw ModelReaderError.tooLarge }
        guard USDZArchive.isArchive(bytes) else {
            return (USDCReader.isCrate(bytes) ? try USDCReader.layer(bytes) : try USDAParser.layer(bytes), name)
        }
        guard depth < 4, archives.count < USDFiles.maxArchives else { throw ModelReaderError.tooComplex }
        let archive = try USDZArchive(bytes), folder = name.isEmpty ? "" : name + "/"
        archives.append((folder, archive))
        return try layer(archive.file(archive.rootName) ?? [], named: folder + archive.rootName, depth: depth + 1)
    }

    func referenced(_ name: String) throws -> (layer: USDLayer, name: String)? {
        guard let bytes = file(name) else { return nil }
        do {
            return try layer(bytes, named: name)
        } catch ModelReaderError.malformed {
            return nil
        } catch ModelReaderError.unsupportedFormat {
            return nil
        } catch ModelReaderError.emptyModel {
            return nil
        }
    }

    func file(_ name: String) -> [UInt8]? {
        for (folder, archive) in archives.reversed() where name.hasPrefix(folder) {
            if let bytes = archive.file(String(name.dropFirst(folder.count))) {
                return bytes
            }
        }
        return resource?(name, limit).map { [UInt8]($0) }
    }
}
