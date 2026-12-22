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

    public static func validPixels(width: Int, height: Int, bytesPerRow: Int) -> Bool {
        width > 0 && height > 0 && width <= 8192 && height <= 8192 && bytesPerRow >= width * 4 && bytesPerRow <= maximumPixelBytes / height
    }

    public static func validPoint(x: Double, y: Double) -> Bool {
        x.isFinite && y.isFinite && x >= 0 && x <= 1 && y >= 0 && y <= 1
    }
}
