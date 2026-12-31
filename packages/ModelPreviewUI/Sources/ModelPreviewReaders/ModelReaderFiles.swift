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
