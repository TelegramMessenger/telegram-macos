import Foundation

public struct ModelReaderResources {
    public typealias Picture = (width: Int, height: Int, pixels: Data)

    public var file: (_ relativePath: String, _ maximumBytes: Int) -> Data?
    public var texture: (_ data: Data, _ maximumDimension: Int) -> Picture?

    public init(file: @escaping (_ relativePath: String, _ maximumBytes: Int) -> Data? = { _, _ in nil },
                texture: @escaping (_ data: Data, _ maximumDimension: Int) -> Picture? = { _, _ in nil }) {
        self.file = file
        self.texture = texture
    }
}

public extension ModelReaderResources {
    static func files(in directory: URL) -> (String, Int) -> Data? {
        { relativePath, maximumBytes in
            guard maximumBytes >= 0, maximumBytes < Int.max, !relativePath.hasPrefix("/"), !relativePath.contains("://"),
                  !relativePath.split(separator: "/").contains("..") else { return nil }
            let root = directory.resolvingSymlinksInPath().standardizedFileURL.path
            let file = directory.appendingPathComponent(relativePath).resolvingSymlinksInPath().standardizedFileURL
            guard file.path.hasPrefix(root + "/"),
                  (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                  let handle = try? FileHandle(forReadingFrom: file) else { return nil }
            defer { handle.closeFile() }
            let data = handle.readData(ofLength: maximumBytes + 1)
            return data.count <= maximumBytes ? data : nil
        }
    }
}
