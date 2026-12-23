public enum DocumentLimits {
    public static let maximumInputBytes = 64 * 1024 * 1024
    public static let maximumRichTextBytes = maximumInputBytes
    public static let maximumContactBytes = 256 * 1024
    public static let maximumReplyBytes = 96 * 1024 * 1024
    public static let maximumTextUnits = 1024 * 1024
    public static let maximumRuns = 16 * 1024
    public static let maximumPixelBytes = 256 * 1024 * 1024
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
