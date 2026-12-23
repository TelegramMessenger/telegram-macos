import Foundation
import PlatformMac
import PlatformServices
import XCTest

func makeChatTestImage(_ size: CGSize, gray: CGFloat? = nil, alpha: CGFloat = 1) throws -> CGImage {
    let width = Int(size.width), height = Int(size.height), level = UInt8(((gray ?? 0) * alpha * 255).rounded())
    let pixel = gray == nil ? [0, 0, 0, 0] : [level, level, level, UInt8((alpha * 255).rounded())]
    let pixels = PlatformPixels(premultipliedRGBA: Data((0 ..< width * height).flatMap { _ in pixel }))
    return try XCTUnwrap(PlatformImage(width: width, height: height, pixels: pixels)?.cgImage)
}
