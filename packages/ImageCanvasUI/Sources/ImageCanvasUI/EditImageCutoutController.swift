import CoreGraphics
import OnDeviceSpeech

@available(macOS 14.0, *)
func editImageCanvasCutoutImage(_ subject: TextRecognizing.Subject) -> CGImage? {
    let rect = subject.rect
    guard rect.width > 0, rect.height > 0, let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
        return nil
    }
    let width = max(1, Int((CGFloat(subject.image.width) / rect.width).rounded()))
    let height = max(1, Int((CGFloat(subject.image.height) / rect.height).rounded()))
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        return nil
    }
    context.draw(subject.image, in: CGRect(x: rect.minX * CGFloat(width), y: rect.minY * CGFloat(height), width: CGFloat(subject.image.width), height: CGFloat(subject.image.height)))
    return context.makeImage()
}
