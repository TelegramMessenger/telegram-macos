import Foundation
import PlatformServices

func editImageCanvasCutoutImage(_ subject: PlatformImage, in rect: CGRect) -> PlatformImage? {
    let width = (CGFloat(subject.width) / rect.width).rounded(), height = (CGFloat(subject.height) / rect.height).rounded()
    let frame = CGRect(x: (rect.minX * width).rounded(), y: ((1 - rect.maxY) * height).rounded(), width: CGFloat(subject.width), height: CGFloat(subject.height))
    guard rect.width > 0, rect.height > 0, [width, height, abs(frame.minX), abs(frame.minY)].allSatisfy({ $0 <= 4096 }) else { return nil }
    let visible = frame.intersection(CGRect(x: 0, y: 0, width: width, height: height))
    guard !visible.isEmpty,
          let pixels = subject.pixels(width: subject.width, height: subject.height, colorSpace: .sRGB)?.premultipliedRGBA else { return nil }
    let row = subject.width * 4, stride = Int(width) * 4, count = Int(visible.width) * 4
    var canvas = Data(count: stride * Int(height))
    for line in Int(visible.minY) ..< Int(visible.maxY) {
        let source = pixels.startIndex + (line - Int(frame.minY)) * row + Int(visible.minX - frame.minX) * 4, target = line * stride + Int(visible.minX) * 4
        canvas.replaceSubrange(target ..< target + count, with: pixels[source ..< source + count])
    }
    return PlatformImage(width: Int(width), height: Int(height), pixels: PlatformPixels(premultipliedRGBA: canvas))
}
