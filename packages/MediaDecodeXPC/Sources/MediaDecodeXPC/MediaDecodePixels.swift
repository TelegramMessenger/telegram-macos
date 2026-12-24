#if !LOOM_PORTABLE && os(macOS)
import Foundation
import PlatformMediaMac

public enum MediaDecodePixels {
    static func prewarm() { MacMediaPixels.prewarm() }

    static let alphaPlanarFormat: UInt32 = MacMediaPixels.alphaPlanarFormat

    public static func webm(_ buffer: MacMediaPixelBuffer, width: Int, height: Int, bytesPerRow: Int, unpremultiply: Bool, softwareVP9: Bool = false) -> Data? {
        MacMediaPixels.webm(buffer, width: width, height: height, bytesPerRow: bytesPerRow, unpremultiply: unpremultiply, softwareVP9: softwareVP9)
    }
}
#endif
