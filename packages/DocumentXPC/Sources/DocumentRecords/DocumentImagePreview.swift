import Foundation

public struct DocumentImagePreview: Codable {
    public let data: Data
    public let width: Int
    public let height: Int
    @DocumentCoded public private(set) var size: CGSize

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
    private enum CodingKeys: String, CodingKey { case data, size, density = "scale", allowSVG }
    public let data: Data
    @DocumentCoded public private(set) var size: CGSize
    private let density: Double
    public var scale: CGFloat { CGFloat(density) }
    public let allowSVG: Bool

    public init(data: Data, size: CGSize, scale: CGFloat, allowSVG: Bool) {
        self.data = data
        self.size = size
        density = Double(scale)
        self.allowSVG = allowSVG
    }

    public var isValid: Bool {
        !data.isEmpty && data.count <= DocumentLimits.maximumInputBytes - 40 && size.width.isFinite && size.height.isFinite && size.width >= 0 && size.height >= 0 && size.width <= 8192 && size.height <= 8192 && scale.isFinite && scale >= 1 && scale <= 4 && size.width * scale <= 8192 && size.height * scale <= 8192
    }
}
