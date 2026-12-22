import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public struct DocumentImagePreview: Codable {
    public let data: Data
    public let width: Int
    public let height: Int
    public let size: CGSize

    public init(data: Data, width: Int, height: Int, size: CGSize) {
        self.data = data
        self.width = width
        self.height = height
        self.size = size
    }

    public var isValid: Bool {
        width > 0 && width <= 8192 && height > 0 && height <= 8192 && data.count <= DocumentTextAttachment.maximumBytes && data.count == width * height * 4 && size.width.isFinite && size.height.isFinite && size.width > 0 && size.height > 0 && size.width <= 8192 && size.height <= 8192
    }
}
