import Foundation

public struct DocumentPDFMetadata: Codable {
    public let text: String
    public let pageCount: Int
    @DocumentCoded public private(set) var pageSize: CGSize
    @DocumentCoded public private(set) var renderedSize: CGSize
    @DocumentCoded public private(set) var imageSize: CGSize

    public init(text: String, pageCount: Int, pageSize: CGSize, renderedSize: CGSize? = nil, imageSize: CGSize? = nil) {
        self.text = text
        self.pageCount = pageCount
        self.pageSize = pageSize
        self.renderedSize = renderedSize ?? pageSize
        self.imageSize = imageSize ?? renderedSize ?? pageSize
    }

    public var isValid: Bool {
        imageSize.width.isFinite && imageSize.height.isFinite && imageSize.width > 0 && imageSize.height > 0 && imageSize.width <= 1000000 && imageSize.height <= 1000000 && text.utf16.count <= DocumentLimits.maximumTextUnits && pageCount > 0 && pageCount <= 100000 && pageSize.width.isFinite && pageSize.height.isFinite && pageSize.width > 0 && pageSize.height > 0 && pageSize.width <= 1000000 && pageSize.height <= 1000000 && renderedSize.width.isFinite && renderedSize.height.isFinite && renderedSize.width > 0 && renderedSize.height > 0 && renderedSize.width <= 8192 && renderedSize.height <= 8192
    }
}
