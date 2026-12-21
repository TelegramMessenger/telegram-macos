import CoreVideo
import Foundation

func lockedPixelBufferBytes(_ pixelBuffer: CVPixelBuffer) -> [UInt8]? {
    let count = CVPixelBufferGetBytesPerRow(pixelBuffer) * CVPixelBufferGetHeight(pixelBuffer)
    guard !CVPixelBufferIsPlanar(pixelBuffer), count > 0, count <= CVPixelBufferGetDataSize(pixelBuffer),
          let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
    var bytes = [UInt8](repeating: 0, count: count)
    memcpy(&bytes, base, count)
    return bytes
}

func writeLockedPixelBufferBytes(_ pixelBuffer: CVPixelBuffer, _ bytes: [UInt8]) -> Bool {
    let count = CVPixelBufferGetBytesPerRow(pixelBuffer) * CVPixelBufferGetHeight(pixelBuffer)
    guard !CVPixelBufferIsPlanar(pixelBuffer), bytes.count == count, count <= CVPixelBufferGetDataSize(pixelBuffer),
          let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return false }
    memcpy(base, bytes, count)
    return true
}
