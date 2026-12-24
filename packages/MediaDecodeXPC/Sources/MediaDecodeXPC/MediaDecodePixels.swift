#if canImport(CoreVideo)
import Foundation
import MediaDecodeTransport

public enum MediaDecodePixels {
    private static let warmed: Void = {
        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, 16, 16, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer) == kCVReturnSuccess,
              let buffer, let surface = CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue(),
              let mapped = MediaDecodeLimits.pixelBuffer(surface) else { return }
        _ = webm(mapped, width: 16, height: 16, bytesPerRow: 64, unpremultiply: true)
    }()

    static func prewarm() { _ = warmed }

    static let alphaPlanarFormat: OSType = 0x76306138

    public static func webm(_ buffer: CVPixelBuffer, width: Int, height: Int, bytesPerRow: Int, unpremultiply: Bool, softwareVP9: Bool = false) -> Data? {
        let sourceWidth = CVPixelBufferGetWidth(buffer)
        let sourceHeight = CVPixelBufferGetHeight(buffer)
        guard width > 0, height > 0, width <= 8192, height <= 8192, width <= 4096 * 4096 / height,
              bytesPerRow >= width * 4, bytesPerRow <= 128 * 1024 * 1024 / height,
              sourceWidth > 0, sourceHeight > 0, sourceWidth <= 8192, sourceHeight <= 8192, sourceWidth <= 4096 * 4096 / sourceHeight,
              let pixels = MDPixelBufferCreateWebM(buffer, width, height, bytesPerRow, unpremultiply, softwareVP9) else { return nil }
        return pixels as Data
    }
}
#endif
