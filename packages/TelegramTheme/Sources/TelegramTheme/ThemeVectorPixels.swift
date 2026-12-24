import Foundation
import LoomCore
import LoomUI
import PlatformServices
import Colors
import Svg

func themeVectorPixels(_ svg: Data, _ size: CGSize) -> LoomPixelImage? {
    #if canImport(CoreGraphics)
    return createSvgImageNano(svg, size, nil)
    #else
    guard let image = createSvgImageNano(svg, size, nil) else { return nil }
    var pixels = image.pixels
    for index in stride(from: 0, to: image.bytesPerRow * image.height, by: 4) { pixels.swapAt(index, index + 2) }
    return LoomPixelImage(width: image.width, height: image.height, bytesPerRow: image.bytesPerRow, pixels: pixels)
    #endif
}

func themeAverageColor(_ image: LoomPixelImage) -> PlatformColor? {
    #if canImport(CoreGraphics)
    return Platform.current.averageColor(of: image, in: PlatformColorSpace(deviceColorSpace) ?? .sRGB)
    #else
    var sums = [0, 0, 0]
    for row in 0 ..< image.height {
        for start in stride(from: row * image.bytesPerRow, to: row * image.bytesPerRow + image.width * 4, by: 4) {
            for channel in 0 ..< 3 { sums[channel] += Int(image.pixels[start + channel]) }
        }
    }
    let whole = CGFloat(image.width * image.height * 255)
    return PlatformColor(red: CGFloat(sums[2]) / whole, green: CGFloat(sums[1]) / whole, blue: CGFloat(sums[0]) / whole)
    #endif
}

func themeCheckerboard(scale: Int) -> LoomPixelImage {
    let light = PlatformColor(0xfdfdfd).cgColor, dark = PlatformColor(0xcbcbcb).cgColor
    var drawing = LoomPictureDrawing(size: CGSize(width: 20, height: 20), scale: CGFloat(scale), isOpaque: true)
    drawing.fill(drawing.bounds, light)
    for corner in [CGPoint.zero, CGPoint(x: 10, y: 10)] { drawing.fill(CGRect(origin: corner, size: CGSize(width: 10, height: 10)), dark) }
    return drawing.image()!
}
