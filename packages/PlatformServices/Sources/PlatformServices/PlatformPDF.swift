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

public enum PlatformPDFAlignment: Hashable {
    case leading, center, trailing
}

public struct PlatformPDFFont: Hashable {
    public let name: String?
    public let size: CGFloat
    public let isBold: Bool
    public let isItalic: Bool
    public let isMonospaced: Bool

    public init(name: String? = nil, size: CGFloat, isBold: Bool = false, isItalic: Bool = false, isMonospaced: Bool = false) {
        (self.name, self.size) = (name, size)
        (self.isBold, self.isItalic, self.isMonospaced) = (isBold, isItalic, isMonospaced)
    }
}

public protocol PlatformPDFFontValue {
    var pdfFont: PlatformPDFFont { get }
}

public protocol PlatformPDFColorValue {
    var pdfColor: PlatformColor { get }
}

public protocol PlatformPDFAlignmentValue {
    var pdfAlignment: PlatformPDFAlignment { get }
}

extension PlatformPDFFont: PlatformPDFFontValue {
    public var pdfFont: PlatformPDFFont { self }
}

extension PlatformColor: PlatformPDFColorValue {
    public var pdfColor: PlatformColor { self }
}

extension PlatformPDFAlignment: PlatformPDFAlignmentValue {
    public var pdfAlignment: PlatformPDFAlignment { self }
}
