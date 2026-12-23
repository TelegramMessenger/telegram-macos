import Foundation

public struct PlatformPDFLayout {
    public let page: CGSize
    public let margin: CGFloat
    public let maximumPages: Int
    public let maximumBytes: Int

    public init(page: CGSize, margin: CGFloat, maximumPages: Int, maximumBytes: Int) {
        (self.page, self.margin, self.maximumPages, self.maximumBytes) = (page, margin, maximumPages, maximumBytes)
    }
}
