struct DiamondRaster {
    enum Format: Int {
        case mask = 1
        case rgba = 4
    }

    let format: Format
    let width: Int
    let height: Int
    let bytes: [UInt8]
    var bytesPerRow: Int { width * format.rawValue }

    init?(_ format: Format, width: Int, height: Int, bytes: [UInt8]) {
        guard width > 0, height > 0, width <= Int.max / format.rawValue else { return nil }
        let stride = width * format.rawValue
        guard bytes.count / stride == height, bytes.count % stride == 0 else { return nil }
        self.format = format
        self.width = width
        self.height = height
        self.bytes = bytes
    }
}
