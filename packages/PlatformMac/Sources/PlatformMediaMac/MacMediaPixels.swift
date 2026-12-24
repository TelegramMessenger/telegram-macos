import CoreVideo
import Foundation
import PlatformMediaNative

public enum MacMediaPixels {
    private static let warmed: Void = {
        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, 16, 16, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer) == kCVReturnSuccess,
              let buffer, let surface = CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue(),
              let mapped = MacMediaFrames.pixelBuffer(surface) else { return }
        _ = webm(mapped, width: 16, height: 16, bytesPerRow: 64, unpremultiply: true)
    }()

    public static func prewarm() { _ = warmed }

    public static let alphaPlanarFormat: UInt32 = 0x76306138

    public static func webm(_ buffer: MacMediaPixelBuffer, width: Int, height: Int, bytesPerRow: Int, unpremultiply: Bool, softwareVP9: Bool = false) -> Data? {
        let sourceWidth = CVPixelBufferGetWidth(buffer)
        let sourceHeight = CVPixelBufferGetHeight(buffer)
        guard width > 0, height > 0, width <= MacMediaFrames.maximumSide, height <= MacMediaFrames.maximumSide, width <= MacMediaFrames.maximumPixels / height,
              bytesPerRow >= width * 4, bytesPerRow <= MacMediaFrames.maximumSurfaceBytes / height,
              sourceWidth > 0, sourceHeight > 0, sourceWidth <= MacMediaFrames.maximumSide, sourceHeight <= MacMediaFrames.maximumSide, sourceWidth <= MacMediaFrames.maximumPixels / sourceHeight,
              let pixels = PMNPixelBufferCreateWebM(buffer, width, height, bytesPerRow, unpremultiply, softwareVP9) else { return nil }
        return pixels as Data
    }
}
