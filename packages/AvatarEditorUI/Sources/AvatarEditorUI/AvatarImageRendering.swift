import Foundation
import CoreGraphics
import CoreVideo
import LoomCore
import TelegramTheme

func avatarBackgroundImage(_ colors: [Int], side: Int) -> CGImage? {
    avatarStillImage(["stops": .list(colors.map { .int($0) })], size: CGSize(width: side, height: side))
}

func avatarMonogramImage(_ text: String, size: CGFloat, background: CGImage) -> CGImage? {
    avatarStillImage(["label": .string(text), "labelSize": .double(size)], size: CGSize(width: background.width, height: background.height), images: ["backdrop": background])
}

func avatarCompositedImage(from image: CGImage, zoom: CGFloat, offset: CGPoint, background: CGImage) -> CGImage? {
    avatarStillImage(["zoom": .double(zoom), "x": .double(offset.x), "y": .double(offset.y)], size: CGSize(width: image.width, height: image.height),
        images: ["backdrop": background, "source": image])
}

private func avatarStillImage(_ state: [String: Value], size: CGSize, images: [String: CGImage] = [:]) -> CGImage? {
    let state = images.keys.reduce(into: state.merging(["width": .double(size.width), "height": .double(size.height)]) { $1 }) { $0[$1] = .string($1) }
    return TelegramThemeInk.avatarStill.renderIfPossible(state: state, theme: .light, images: images, size: size) { $0.renderedImage(scale: 1) }
}

func avatarPixelBuffer(_ image: CGImage) -> CVPixelBuffer? {
    let attributes = [kCVPixelBufferCGImageCompatibilityKey: kCFBooleanTrue, kCVPixelBufferCGBitmapContextCompatibilityKey: kCFBooleanTrue] as CFDictionary
    var buffer: CVPixelBuffer?
    guard CVPixelBufferCreate(kCFAllocatorDefault, image.width, image.height, kCVPixelFormatType_32ARGB, attributes, &buffer) == kCVReturnSuccess, let buffer else { return nil }
    guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { return nil }
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    guard let data = CVPixelBufferGetBaseAddress(buffer), let context = CGContext(data: data, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue) else { return nil }
    let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
    context.clear(rect)
    context.draw(image, in: rect)
    return buffer
}
