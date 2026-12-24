public struct DiamondRaster {
    public enum Format: Int {
        case mask = 1
        case rgba = 4
    }

    public let format: Format
    public let width: Int
    public let height: Int
    public let bytes: [UInt8]
    public var bytesPerRow: Int { width * format.rawValue }

    public init?(_ format: Format, width: Int, height: Int, bytes: [UInt8]) {
        guard width > 0, height > 0, width <= Int.max / format.rawValue else { return nil }
        let stride = width * format.rawValue
        guard bytes.count / stride == height, bytes.count % stride == 0 else { return nil }
        self.format = format
        self.width = width
        self.height = height
        self.bytes = bytes
    }
}
