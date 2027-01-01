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

enum QrStudioBackdrop {
    case color(QrStudioPalette)
    case emoji([TelegramMediaFile], palette: QrStudioPalette)
    case gift(QrStudioGift)

    var key: String {
        switch self {
        case let .color(palette): return "color-\(palette.name)"
        case let .emoji(_, palette): return "emoji-\(palette.name)"
        case let .gift(gift): return "gift-\(gift.id)"
        }
    }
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

func qrStudioNoActions(_ body: () -> Void) {
    Platform.current.compositor.batch(animated: false, body)
}

func qrStudioEnsureTopDown(_ layer: SimpleLayer) {
    if !layer.contentsAreFlipped() { layer.isGeometryFlipped = !layer.isGeometryFlipped }
}

func qrStudioDrawing(width: Int, height: Int, isOpaque: Bool = false) -> LoomPictureDrawing {
    LoomPictureDrawing(size: CGSize(width: width, height: height), space: LoomRasterSpace.sRGB, isOpaque: isOpaque)
}

func qrStudioInkImage(_ id: String, state: [String: Value], size: CGSize = CGSize(width: CGFloat.infinity, height: CGFloat.infinity), images: [String: LoomPixelImage] = [:], scale: CGFloat = 1.0, pixelSize: CGSize? = nil) -> LoomPixelImage? {
    guard let document = LoomArtwork.document(id, bundle: .module) else { return nil }
    let ink = LoomContextInk(document: document, trust: .app)
    ink.prepare(state: state, size: size, theme: .light, images: images)
    if let pixelSize {
        return ink.renderedImage(pixelWidth: Int(pixelSize.width), pixelHeight: Int(pixelSize.height), space: LoomRasterSpace.sRGB, quality: .high, isOpaque: true)
    }
    return ink.renderedImage(scale: scale, colorSpace: LoomRasterSpace.sRGB)
}

func qrStudioCardImage(_ card: LoomRecord, height: CGFloat, plane: LoomPixelImage?, scale: CGFloat) -> LoomPixelImage? {
    var state: [String: Value] = ["height": .double(height), "plane": plane == nil ? "" : "plane"]
    for key in ["ink", "shape", "logo", "line"] { state[key] = card[key] ?? .null }
    return qrStudioInkImage("qr.card", state: state, size: CGSize(width: 300.0, height: height), images: plane.map { ["plane": $0] } ?? [:], scale: scale)
}

func qrStudioStickerPlaceholder(file: TelegramMediaFile, size: CGSize, scale: CGFloat, color: PlatformColor, ready: @escaping (LoomPixelImage) -> Void) -> ImageDecodeTask? {
    guard let data = file.immediateThumbnailData else { return nil }
    let side = file.dimensions.map { CGFloat(max($0.width, $0.height)) } ?? 512
    return ImageDecodeClient.shared.stickerThumbnail(data, size: size, scale: scale, side: side, colorRGBA: color.sRGB.components.map { Double($0) }) { $0.map(ready) }
}

let qrStudioMotion = LoomMotionPlan("qr.motion", bundle: .module, tokens: ["qrFade"])

func qrStudioFade(_ layer: SimpleLayer) {
    LoomHostedKeyframes.transition(qrStudioMotion("fade", .bool(false)), on: layer, key: "contents")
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
