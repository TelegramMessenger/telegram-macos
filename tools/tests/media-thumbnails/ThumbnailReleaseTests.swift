import Foundation
import CoreGraphics
final class IOSurface {}
final class Buffer { func takeUnretainedValue() -> Buffer { self } }
struct MDDecodedFrame { var pixelBuffer: Buffer? }
struct Info {
    let width = 0, height = 0
    let transformA = 1.0, transformB = 0.0, transformC = 0.0, transformD = 1.0, transformTX = 0.0, transformTY = 0.0, sampleAspectRatio = 1.0
}
let MDDecodeFrame = 1
var alive = true
var success = true
func MDDecoderRead(_ decoder: OpaquePointer, _ frame: inout MDDecodedFrame) -> Int { frame.pixelBuffer = Buffer(); return success ? 1 : -1 }
func MDDecoderGetInfo(_ decoder: OpaquePointer) -> Info { Info() }
func MDDecoderClose(_ decoder: OpaquePointer) { precondition(alive); alive = false }
func MDDecodedFrameRelease(_ frame: inout MDDecodedFrame) { frame.pixelBuffer = nil }
func CVPixelBufferGetWidth(_ buffer: Buffer) -> Int { 1920 }
func CVPixelBufferGetHeight(_ buffer: Buffer) -> Int { 1080 }
enum MediaDecodeImages {
    static func validatedSourceSize(_ size: CGSize) -> CGSize? { size.width > 0 && size.height > 0 ? size : nil }
    static func firstFrameImage(_ buffer: Buffer, transform: CGAffineTransform, aspect: Double, maximumSize: CGSize) -> CGImage? {
        precondition(!alive, "Decoder reference buffers must be released before rasterization")
        return CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()
    }
}
enum Thumbnail {
    static func outputColorSpace(_ space: CGColorSpace?) -> CGColorSpace { space! }
    static func surface(_ image: CGImage, colorSpace: CGColorSpace) -> IOSurface? { IOSurface() }
    METHOD
}
for valid in [true, false] {
    alive = true; success = valid
    let output = Thumbnail.renderFirstFrame(decoder: OpaquePointer(bitPattern: 1)!, maximumSize: CGSize(width: 800, height: 800), colorSpace: { _, size in precondition(size == CGSize(width: 1920, height: 1080)) })
    precondition((output != nil) == valid && !alive)
}
