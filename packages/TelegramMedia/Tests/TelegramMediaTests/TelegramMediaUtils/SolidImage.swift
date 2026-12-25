import LoomCore
import LoomUI

func makeSolidImage(width: Int = 16, height: Int = 16, red: CGFloat = 1, green: CGFloat = 0, blue: CGFloat = 0) -> LoomPixelImage {
    let pixel = [blue, green, red, 1].map { UInt8($0 * 255) }
    let pixels = Array(repeating: pixel, count: width * height).flatMap { $0 }
    return LoomBitmap.image(pixels, width: width, height: height, bytesPerRow: width * 4, space: deviceColorSpace)!
}
