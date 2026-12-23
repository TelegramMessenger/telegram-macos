import ImageDecodeXPC
import InputDataUI
import LoomCore
import LoomUI
import TelegramTheme
import TelegramCore
import PlatformServices; import FoundationUtils

protocol QrStudioBackgroundContent: AnyObject {
    var layer: SimpleLayer { get }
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

extension QrStudioColor {
    var cgColor: CGColor { CGColor.loomSRGB(red: self.r, green: self.g, blue: self.b, alpha: 1.0) }
}

let qrStudioSRGB: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

func qrStudioNoActions(_ body: () -> Void) {
    Platform.current.compositor.batch(animated: false, body)
}

func qrStudioInstallTransition(using compositor: PlatformCompositor, install: () -> Void, completion: @escaping () -> Void) {
    var installed = false
    var completed = false
    var cleanup: (() -> Void)? = completion

    func finishIfReady() {
        guard installed, completed, let action = cleanup else { return }
        cleanup = nil
        action()
    }

    compositor.batch(animated: false) {
        compositor.afterAnimations {
            completed = true
            finishIfReady()
        }
        install()
        installed = true
        finishIfReady()
    }
}

func qrStudioMakeRootLayer(masksToBounds: Bool) -> SimpleLayer {
    let root = SimpleLayer()
    root.masksToBounds = masksToBounds
    return root
}

func qrStudioEnsureTopDown(_ layer: SimpleLayer) {
    if !layer.contentsAreFlipped() { layer.isGeometryFlipped = !layer.isGeometryFlipped }
}

func qrStudioDrawing(width: Int, height: Int, isOpaque: Bool = false) -> LoomPictureDrawing {
    LoomPictureDrawing(size: CGSize(width: width, height: height), space: qrStudioSRGB, isOpaque: isOpaque)
}

func qrStudioInkImage(_ id: String, state: [String: Value], size: CGSize = CGSize(width: CGFloat.infinity, height: CGFloat.infinity), images: [String: CGImage] = [:], scale: CGFloat = 1.0) -> CGImage? {
    guard let document = LoomArtwork.document(id, bundle: .module) else { return nil }
    let ink = LoomContextInk(document: document, trust: .app)
    ink.prepare(state: state, size: size, theme: .light, images: images)
    return ink.renderedImage(scale: scale, colorSpace: qrStudioSRGB)
}

func qrStudioCardImage(state: QrStudioCardState, code: QrStudioCode?, plane: CGImage?, scale: CGFloat) -> CGImage? {
    guard state.size.width > 0.0, state.size.height > 0.0, scale > 0.0 else { return nil }
    return qrStudioInkImage("qr.card", state: state.ink(code: code, plane: plane == nil ? "" : "plane"), size: state.size, images: plane.map { ["plane": $0] } ?? [:], scale: scale)
}

func qrStudioPixelsImage(_ pixels: [UInt8], width: Int, height: Int, premultipliedAlpha: Bool) -> CGImage? {
    guard width > 0, height > 0, pixels.count >= width * height * 4, let provider = CGDataProvider(data: Data(pixels) as CFData) else {
        return nil
    }
    let bitmapInfo = CGBitmapInfo(rawValue: (premultipliedAlpha ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue)
    return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: qrStudioSRGB, bitmapInfo: bitmapInfo, provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
}

func qrStudioStickerPlaceholder(file: TelegramMediaFile, size: CGSize, scale: CGFloat, color: PlatformColor, ready: @escaping (CGImage) -> Void) -> ImageDecodeTask? {
    guard let data = file.immediateThumbnailData else { return nil }
    let side = file.dimensions.map { CGFloat(max($0.width, $0.height)) } ?? 512
    return ImageDecodeClient.shared.stickerThumbnail(data, size: size, scale: scale, side: side, colorRGBA: color.sRGB.components.map { Double($0) }) { $0.map(ready) }
}

let qrStudioMotion = LoomMotionPlan("qr.motion", bundle: .module, tokens: ["qrFade", "qrReveal"])

func qrStudioFade(_ layer: SimpleLayer, key: String = "contents", label: Bool = false) {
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
