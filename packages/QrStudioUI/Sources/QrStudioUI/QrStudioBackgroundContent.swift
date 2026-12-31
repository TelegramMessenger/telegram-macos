import Dispatch
import Foundation
import ImageDecodeXPC
import InputDataUI
import LoomApp; import LoomCore
import LoomUI
import TelegramTheme
import TelegramCore
import PlatformServices; import Colors; import FoundationUtils

enum QrStudioClock {
    private static let epoch = ProcessInfo.processInfo.systemUptime
    static var now: Double { ProcessInfo.processInfo.systemUptime - self.epoch }
    static var uptime: Double { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000 }
}

protocol QrStudioBackgroundContent: AnyObject {
    var layer: SimpleLayer { get }
    var wantsFullFrameRate: Bool { get }

    func update(size: CGSize, revealCenter: CGPoint)
    func tick(time: Double, page: QrStudioPage)
    func beginReveal(at time: Double)
    func setVisible(_ isVisible: Bool)
}

extension QrStudioBackgroundContent {
    func tick(time: Double, page: QrStudioPage) {}
    func beginReveal(at time: Double) {}
    func setVisible(_ isVisible: Bool) {}
}

extension QrStudioColor {
    var cgColor: LoomColor { LoomColor.loomSRGB(red: self.r, green: self.g, blue: self.b, alpha: 1.0) }
    var platformColor: PlatformColor { PlatformColor(red: self.r, green: self.g, blue: self.b, alpha: 1.0) }
}

let qrStudioSRGB: LoomColorSpace = LoomRasterSpace.sRGB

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

func qrStudioInkImage(_ id: String, state: [String: Value], size: CGSize = CGSize(width: CGFloat.infinity, height: CGFloat.infinity), images: [String: LoomPixelImage] = [:], scale: CGFloat = 1.0, pixelSize: CGSize? = nil) -> LoomPixelImage? {
    guard let document = LoomArtwork.document(id, bundle: .module) else { return nil }
    let ink = LoomContextInk(document: document, trust: .app)
    ink.prepare(state: state, size: size, theme: .light, images: images)
    if let pixelSize {
        return ink.renderedImage(pixelWidth: Int(pixelSize.width), pixelHeight: Int(pixelSize.height), space: qrStudioSRGB, quality: .high, isOpaque: true)
    }
    return ink.renderedImage(scale: scale, colorSpace: qrStudioSRGB)
}

func qrStudioCardImage(state: QrStudioCardState, code: QrStudioCode?, plane: LoomPixelImage?, scale: CGFloat) -> LoomPixelImage? {
    guard state.size.width > 0.0, state.size.height > 0.0, scale > 0.0 else { return nil }
    return qrStudioInkImage("qr.card", state: state.ink(code: code, plane: plane == nil ? "" : "plane"), size: state.size, images: plane.map { ["plane": $0] } ?? [:], scale: scale)
}

func qrStudioPixelsImage(_ pixels: [UInt8], width: Int, height: Int, premultipliedAlpha: Bool) -> LoomPixelImage? {
    guard width > 0, height > 0 else { return nil }
    let (bytesPerRow, rowOverflow) = width.multipliedReportingOverflow(by: 4)
    let (expectedCount, totalOverflow) = bytesPerRow.multipliedReportingOverflow(by: height)
    guard !rowOverflow, !totalOverflow, pixels.count == expectedCount else { return nil }
    var bgra = [UInt8](repeating: 255, count: pixels.count)
    for i in stride(from: 0, to: pixels.count, by: 4) {
        bgra[i] = pixels[i + 2]
        bgra[i + 1] = pixels[i + 1]
        bgra[i + 2] = pixels[i]
        bgra[i + 3] = premultipliedAlpha ? pixels[i + 3] : 255
    }
    return LoomBitmap.image(bgra, width: width, height: height, bytesPerRow: bytesPerRow, space: qrStudioSRGB)
}

func qrStudioStickerPlaceholder(file: TelegramMediaFile, size: CGSize, scale: CGFloat, color: PlatformColor, ready: @escaping (LoomPixelImage) -> Void) -> ImageDecodeTask? {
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

func qrStudioSpriteTransform(scale: CGFloat, degrees: Double) -> CGAffineTransform {
    CGAffineTransform(scaleX: scale, y: scale).rotated(by: CGFloat(degrees * .pi / 180.0))
}
