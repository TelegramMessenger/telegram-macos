public enum DocumentRecognitionPixels {
    public static let rgba: UInt32 = 0x1
    public static let bigEndianRGBA: UInt32 = 0x4001
    public static let bgra: UInt32 = 0x2002

    public static func canShare(width: Int, height: Int, bytesPerRow: Int, bitsPerComponent: Int, bitsPerPixel: Int, info: UInt32) -> Bool {
        bitsPerComponent == 8 && bitsPerPixel == 32 && [rgba, bigEndianRGBA, bgra].contains(info)
            && DocumentLimits.validPixels(width: width, height: height, bytesPerRow: bytesPerRow) && bytesPerRow == width * 4
    }
}
