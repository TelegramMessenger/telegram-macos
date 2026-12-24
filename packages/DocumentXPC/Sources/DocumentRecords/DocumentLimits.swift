public enum DocumentLimits {
    public static let maximumInputBytes = 64 * 1024 * 1024
    public static let maximumRichTextBytes = maximumInputBytes
    public static let maximumContactBytes = 256 * 1024
    public static let maximumReplyBytes = 96 * 1024 * 1024
    public static let maximumTextUnits = 1024 * 1024
    public static let maximumRuns = 16 * 1024
    public static let maximumPixelBytes = 256 * 1024 * 1024
    public static let maximumVectorPixels = 16 * 1024 * 1024
    public static let maximumObservations = 4096
    public static let maximumSubjectSide = 4096
    public static let maximumColorSpaceBytes = 1024 * 1024

    public static func validDimensions(width: Int, height: Int, maximumSide: Int = 8192) -> Bool {
        width > 0 && height > 0 && width <= maximumSide && height <= maximumSide
    }

    public static func validPixels(width: Int, height: Int, bytesPerRow: Int) -> Bool {
        validDimensions(width: width, height: height) && bytesPerRow >= width * 4 && bytesPerRow <= maximumPixelBytes / height
    }
}

public struct DocumentPixelLayout {
    public let width: Int
    public let height: Int
    public let bytesPerRow: Int
    public let stripRows: Int
    public let surfaceBytes: Int
    public let scratchBytes: Int

    public init?(width: Int, height: Int, bytesPerRow: Int, pageSize: Int) {
        guard DocumentLimits.validPixels(width: width, height: height, bytesPerRow: bytesPerRow),
              (1 ... DocumentLimits.maximumPixelBytes).contains(pageSize) else { return nil }
        func allocation(rows: Int) -> Int {
            ((bytesPerRow * rows - 1) / pageSize + 1) * pageSize
        }
        self.width = width
        self.height = height
        self.bytesPerRow = bytesPerRow
        stripRows = min(64, height)
        surfaceBytes = allocation(rows: height)
        guard surfaceBytes <= DocumentLimits.maximumPixelBytes else { return nil }
        scratchBytes = allocation(rows: stripRows)
    }
}
