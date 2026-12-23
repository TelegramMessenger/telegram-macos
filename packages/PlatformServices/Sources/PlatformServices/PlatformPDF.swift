import Foundation

public struct PlatformPDFLayout {
    public let page: CGSize
    public let margin: CGFloat
    public let maximumPages: Int
    public let maximumBytes: Int

    public var isValid: Bool {
        page.width.isFinite && page.height.isFinite && margin.isFinite && margin >= 0
            && page.width > 2 * margin && page.height > 2 * margin && maximumPages > 0 && maximumBytes > 0
    }

    public init(page: CGSize, margin: CGFloat, maximumPages: Int, maximumBytes: Int) {
        (self.page, self.margin, self.maximumPages, self.maximumBytes) = (page, margin, maximumPages, maximumBytes)
    }
}
