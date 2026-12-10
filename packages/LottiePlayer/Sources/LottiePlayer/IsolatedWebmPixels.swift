import Foundation
import CoreVideo
import MediaDecodeXPC

func isolatedWebmPixels(_ buffer: CVPixelBuffer, width: Int, height: Int, bytesPerRow: Int, unpremultiply: Bool) -> Data? {
    MediaDecodePixels.webm(buffer, width: width, height: height, bytesPerRow: bytesPerRow, unpremultiply: unpremultiply)
}
