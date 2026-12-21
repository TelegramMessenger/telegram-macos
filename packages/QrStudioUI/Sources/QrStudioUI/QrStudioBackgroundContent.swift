import ImageDecodeXPC
import InputDataUI
import LoomUI
import Cocoa
import QuartzCore
import TelegramCore
import LoomAppKit; import FoundationUtils

protocol QrStudioBackgroundContent: AnyObject {
    var layer: CALayer { get }
    var wantsFullFrameRate: Bool { get }

    func update(size: CGSize, revealCenter: CGPoint)
    func tick(time: Double, pan: QrStudioPan, drift: QrStudioDrift, tilt: SIMD2<Double>)
    func beginReveal(at time: Double)
    func setVisible(_ isVisible: Bool)
}

extension QrStudioBackgroundContent {
    func tick(time: Double, pan: QrStudioPan, drift: QrStudioDrift, tilt: SIMD2<Double>) {}
    func beginReveal(at time: Double) {}
    func setVisible(_ isVisible: Bool) {}
}

let qrStudioSRGB: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

func qrStudioNoActions(_ body: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    body()
    CATransaction.commit()
}

func qrStudioMakeRootLayer(masksToBounds: Bool) -> CALayer {
    let root = CALayer()
    root.masksToBounds = masksToBounds
    root.actions = ["bounds": NSNull(), "position": NSNull(), "sublayers": NSNull()]
    return root
}

func qrStudioEnsureTopDown(_ layer: CALayer) {
    if !layer.contentsAreFlipped() { layer.isGeometryFlipped = !layer.isGeometryFlipped }
}

func qrStudioBitmapImage(width: Int, height: Int, opaque: Bool = false, _ draw: (CGContext) -> Void) -> CGImage? {
    guard width > 0, height > 0 else { return nil }
    let alpha: CGImageAlphaInfo = opaque ? .noneSkipFirst : .premultipliedFirst
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: qrStudioSRGB, bitmapInfo: alpha.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
        return nil
    }
    draw(context)
    return context.makeImage()
}

func qrStudioRenderFlippedImage(size: CGSize, scale: CGFloat, _ draw: (CGContext) -> Void) -> CGImage? {
    let width = Int(ceil(size.width * scale))
    let height = Int(ceil(size.height * scale))
    return qrStudioBitmapImage(width: width, height: height) { context in
        context.translateBy(x: 0.0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        draw(context)
    }
}

func qrStudioDrawFlipped(_ image: CGImage, in rect: CGRect, context: CGContext) {
    context.saveGState()
    context.translateBy(x: rect.minX, y: rect.maxY)
    context.scaleBy(x: 1.0, y: -1.0)
    context.draw(image, in: CGRect(origin: .zero, size: rect.size))
    context.restoreGState()
}

func qrStudioPixelsImage(_ pixels: [UInt8], width: Int, height: Int, premultipliedAlpha: Bool) -> CGImage? {
    guard width > 0, height > 0, pixels.count >= width * height * 4, let provider = CGDataProvider(data: Data(pixels) as CFData) else {
        return nil
    }
    let bitmapInfo = CGBitmapInfo(rawValue: (premultipliedAlpha ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue)
    return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: qrStudioSRGB, bitmapInfo: bitmapInfo, provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
}

func qrStudioStickerPlaceholder(file: TelegramMediaFile, size: CGSize, scale: CGFloat, color: NSColor, ready: @escaping (CGImage) -> Void) -> ImageDecodeTask? {
    guard let data = file.immediateThumbnailData else { return nil }
    let side = file.dimensions.map { CGFloat(max($0.width, $0.height)) } ?? 512
    return ImageDecodeClient.shared.stickerThumbnail(data, size: size, scale: scale, side: side, color: color) { $0.map(ready) }
}

let qrStudioMotion = LoomMotionPlan("qr.motion", bundle: .module, tokens: ["qrFade", "qrReveal"])

func qrStudioFade(_ layer: CALayer, key: String = "contents", label: Bool = false) {
    LoomHostedKeyframes.transition(qrStudioMotion("fade", .bool(label)), on: layer, key: key)
}

func qrStudioSpriteLayer(side: CGFloat) -> SimpleLayer {
    let layer = SimpleLayer()
    layer.bounds = CGRect(x: 0.0, y: 0.0, width: side, height: side)
    layer.contentsGravity = .resizeAspect
    return layer
}

func qrStudioSpriteTransform(scale: CGFloat, degrees: Double) -> CATransform3D {
    CATransform3DRotate(CATransform3DMakeScale(scale, scale, 1.0), CGFloat(degrees * .pi / 180.0), 0.0, 0.0, 1.0)
}

func qrStudioDrawGiftGradient(inner: QrStudioColor, outer: QrStudioColor, center: CGPoint, radius: CGFloat, in bounds: CGRect, context: CGContext) {
    context.setFillColor(outer.cgColor)
    context.fill(bounds)
    if let gradient = CGGradient(colorsSpace: qrStudioSRGB, colors: [inner.cgColor, outer.cgColor] as CFArray, locations: [0.0, 1.0]) {
        context.drawRadialGradient(gradient, startCenter: center, startRadius: 0.0, endCenter: center, endRadius: radius, options: [.drawsAfterEndLocation])
    }
}
