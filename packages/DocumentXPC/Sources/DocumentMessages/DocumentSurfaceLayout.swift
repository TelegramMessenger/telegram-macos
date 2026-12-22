import DocumentRecords

public struct DocumentSurfaceLayout {
    public let width: Int
    public let height: Int
    public let pixelBytes: Int
    public let bytesPerRow: Int
    public let allocationSize: Int
    public let planeCount: Int
    public let pixelFormat: UInt32

    public init(width: Int, height: Int, pixelBytes: Int, bytesPerRow: Int, allocationSize: Int, planeCount: Int, pixelFormat: UInt32) {
        self.width = width
        self.height = height
        self.pixelBytes = pixelBytes
        self.bytesPerRow = bytesPerRow
        self.allocationSize = allocationSize
        self.planeCount = planeCount
        self.pixelFormat = pixelFormat
    }

    public static func format(pixelBits: Int, info: UInt32) -> UInt32 {
        pixelBits == 64 ? 0x52476841 : info & 0x2000 == 0x2000 ? 0x42475241 : 0x52474241
    }

    public func isValid(width expectedWidth: Int, height expectedHeight: Int, pixelBytes expectedPixelBytes: Int, format: UInt32) -> Bool {
        expectedWidth > 0 && expectedWidth <= 8192 && expectedHeight > 0 && expectedHeight <= 8192 && (expectedPixelBytes == 4 || expectedPixelBytes == 8) && width == expectedWidth && height == expectedHeight && pixelBytes == expectedPixelBytes && bytesPerRow >= width * pixelBytes && bytesPerRow <= DocumentLimits.maximumPixelBytes / height && allocationSize >= bytesPerRow * height && allocationSize <= DocumentLimits.maximumPixelBytes && planeCount == 0 && pixelFormat == format
    }
}
