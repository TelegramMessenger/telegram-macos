#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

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

public struct DocumentFaviconInput: Codable {
    public let data: Data
    public let size: CGSize
    public let scale: CGFloat
    public let allowSVG: Bool

    public init(data: Data, size: CGSize, scale: CGFloat, allowSVG: Bool) {
        self.data = data
        self.size = size
        self.scale = scale
        self.allowSVG = allowSVG
    }

    public var isValid: Bool {
        !data.isEmpty && data.count <= DocumentLimits.maximumInputBytes - 40 && size.width.isFinite && size.height.isFinite && size.width >= 0 && size.height >= 0 && size.width <= 8192 && size.height <= 8192 && scale.isFinite && scale >= 1 && scale <= 4 && size.width * scale <= 8192 && size.height * scale <= 8192
    }
}
