import Foundation
import Cocoa
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import ThemeSettings
import InputDataUI
import ColorPalette
import ImageDecodeXPC

final class QrStudioThemeBackgroundView: QrStudioBackgroundContent {
    let layer = qrStudioMakeRootLayer(masksToBounds: false)

    private let contentLayer = qrStudioMakeRootLayer(masksToBounds: false)
    private let baseColor: NSColor
    private let wallpaperDisposable = MetaDisposable()
    private var mode: TableBackgroundMode = .plain
    private var size = CGSize()
    private var gradientLayer: CAGradientLayer?
    private var previewLayer: CALayer?
    private var tileLayers: [CALayer] = []
    private var tileSpec: TileSpec?
    private weak var tileParent: CALayer?
    private var gradientColors: [NSColor] = []
    private var gradientRotation: Int32?

    let theme: QrStudioTheme
    let wantsFullFrameRate: Bool = false

    init(context: any AccountContextProtocol, theme: QrStudioTheme) {
        self.theme = theme
        self.baseColor = theme.colors.first?.nsColor ?? .white

        self.layer.backgroundColor = self.baseColor.cgColor
        self.layer.addSublayer(self.contentLayer)

        let wallpaper = Wallpaper(theme.wallpaper)
        let emoticonThemes = accountEmoticonThemes(for: context)
        switch wallpaper {
        case .image, .file, .custom:
            self.setMode(QrStudioThemeBackgroundView.fallbackMode(colors: theme.colors), animated: false)
            self.wallpaperDisposable.set(((AppActions.perform(.qrStudioMoveWallpaperToCache, context, wallpaper) ?? .single(wallpaper))
            |> deliverOn(Queue(queue: ImageDecodeClient.synchronousQueue))
            |> map { wallpaper in generateBackgroundMode(wallpaper, palette: dayClassicPalette, emoticonThemes: emoticonThemes) }
            |> deliverOnMainQueue).start(next: { [weak self] mode in
                guard let self = self else {
                    return
                }
                self.setMode(mode, animated: true)
            }))
        default:
            self.setMode(generateBackgroundMode(wallpaper, palette: dayClassicPalette, emoticonThemes: emoticonThemes), animated: false)
        }
    }

    deinit {
        self.wallpaperDisposable.dispose()
    }

    private static func fallbackMode(colors: [QrStudioColor]) -> TableBackgroundMode {
        if colors.count > 1 {
            return .gradient(colors: colors.map { $0.nsColor }, rotation: nil)
        } else if let color = colors.first {
            return .color(color: color.nsColor)
        } else {
            return .color(color: .white)
        }
    }

    private func setMode(_ mode: TableBackgroundMode, animated: Bool) {
        guard self.mode != mode else {
            return
        }
        self.mode = mode
        if animated {
            let transition = CATransition()
            transition.type = .fade
            transition.duration = 0.25
            transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            self.contentLayer.add(transition, forKey: "transition")
        }
        self.rebuild()
    }

    private struct TileSpec {
        let image: NSImage
        let intensity: Int32?
        let blends: Bool
        let shouldTile: Bool
    }

    private func clearSublayers() {
        self.gradientLayer?.removeFromSuperlayer()
        self.gradientLayer = nil
        self.previewLayer?.removeFromSuperlayer()
        self.previewLayer = nil
        for tile in self.tileLayers {
            tile.removeFromSuperlayer()
        }
        self.tileLayers = []
        self.tileSpec = nil
        self.tileParent = nil
        self.gradientColors = []
    }

    private func rebuild() {
        guard self.size.width > 0.0, self.size.height > 0.0 else {
            return
        }
        let size = self.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.clearSublayers()
        self.contentLayer.frame = CGRect(origin: CGPoint(), size: size)
        self.contentLayer.backgroundColor = nil
        switch self.mode {
        case let .color(color):
            self.contentLayer.backgroundColor = color.withAlphaComponent(1.0).cgColor
        case let .gradient(colors, rotation):
            self.buildGradient(colors: colors.map { $0.withAlphaComponent(1.0) }, rotation: rotation)
        case let .background(image, intensity, colors, rotation, _):
            let resolved = colors?.map { $0.withAlphaComponent(1.0) }
            var parent: CALayer = self.contentLayer
            if let resolved, !resolved.isEmpty {
                parent = self.buildGradient(colors: resolved, rotation: rotation)
            }
            let hasColors = !(resolved?.isEmpty ?? true)
            let invertsPattern = (resolved?.count ?? 0) == 1
            self.tileSpec = TileSpec(image: image, intensity: intensity, blends: hasColors && !invertsPattern, shouldTile: (resolved?.count ?? 0) > 1)
            self.tileParent = parent
        case .tiled, .plain:
            break
        }
        self.layoutContent()
        CATransaction.commit()
    }

    private func relayout() {
        guard self.size.width > 0.0, self.size.height > 0.0 else {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.layoutContent()
        CATransaction.commit()
    }

    private func layoutContent() {
        let size = self.size
        let bounds = CGRect(origin: CGPoint(), size: size)
        self.contentLayer.frame = bounds
        if let plane = self.previewLayer {
            let fitted = size.fitted(CGSize(width: 16.0, height: 16.0))
            plane.contents = AnimatedGradientBackgroundView.generatePreview(size: CGSize(width: max(1.0, floor(fitted.width)), height: max(1.0, floor(fitted.height))), colors: self.gradientColors)
            plane.frame = bounds
        }
        if let gradient = self.gradientLayer {
            gradient.frame = bounds
            let angle = CGFloat(self.gradientRotation ?? 0) * CGFloat.pi / 180.0
            let x = size.width * sin(angle) / size.height
            let y = cos(angle)
            let length = x * x + y * y
            if length > 0.0 {
                let dx = x / length / 2.0
                let dy = y / length / 2.0
                gradient.startPoint = CGPoint(x: 0.5 - dx, y: 0.5 + dy)
                gradient.endPoint = CGPoint(x: 0.5 + dx, y: 0.5 - dy)
            }
        }
        if let spec = self.tileSpec, let parent = self.tileParent {
            self.layoutTiles(spec: spec, parent: parent)
        }
    }

    @discardableResult
    private func buildGradient(colors: [NSColor], rotation: Int32?) -> CALayer {
        let scale = System.backingScale
        self.gradientColors = colors
        self.gradientRotation = rotation
        if colors.count > 2 {
            let plane = CALayer()
            plane.contentsGravity = .resize
            plane.contentsScale = scale
            self.contentLayer.addSublayer(plane)
            self.previewLayer = plane
            return plane
        }
        let gradient = CAGradientLayer()
        gradient.contentsScale = scale
        let cgColors = [colors.last, colors.first].compactMap { $0?.cgColor }
        if let first = cgColors.first, let last = cgColors.last {
            let space = CGColorSpaceCreateDeviceRGB()
            let stopCount = 9
            var stops: [CGColor] = []
            var locations: [NSNumber] = []
            if let from = first.converted(to: space, intent: .defaultIntent, options: nil)?.components, from.count == 4, let to = last.converted(to: space, intent: .defaultIntent, options: nil)?.components, to.count == 4 {
                for index in 0 ..< stopCount {
                    let fraction = CGFloat(index) / CGFloat(stopCount - 1)
                    var components = (0 ..< 4).map { from[$0] + (to[$0] - from[$0]) * fraction }
                    if let color = CGColor(colorSpace: space, components: &components) {
                        stops.append(color)
                        locations.append(NSNumber(value: Double(fraction)))
                    }
                }
            }
            if stops.count == stopCount {
                gradient.colors = stops
                gradient.locations = locations
            } else {
                gradient.colors = [first, last]
            }
        }
        self.contentLayer.addSublayer(gradient)
        self.gradientLayer = gradient
        return gradient
    }

    private func layoutTiles(spec: TileSpec, parent: CALayer) {
        var frame = CGRect(origin: CGPoint(), size: self.size)
        frame.size.height = max(500.0, frame.height)
        let imageSize = spec.image.size
        guard imageSize.width > 0.0, imageSize.height > 0.0 else {
            return
        }
        let tileSize = imageSize.aspectFitted(frame.size)
        var rects: [CGRect] = []
        if spec.shouldTile && tileSize.width > 0.0 && tileSize.width < frame.width {
            var x: CGFloat = 0.0
            while x < frame.width {
                rects.append(CGRect(origin: CGPoint(x: x, y: (frame.height - tileSize.height) / 2.0), size: tileSize))
                x += tileSize.width
            }
        } else {
            rects.append(frame.focus(imageSize.aspectFilled(frame.size)))
        }
        while self.tileLayers.count > rects.count {
            self.tileLayers.removeLast().removeFromSuperlayer()
        }
        while self.tileLayers.count < rects.count {
            let tile = SimpleLayer()
            tile.contents = spec.image
            tile.contentsScale = System.backingScale
            if spec.blends {
                tile.compositingFilter = "softLightBlendMode"
                tile.opacity = Float(abs(spec.intensity ?? 50)) / 100.0
            }
            parent.addSublayer(tile)
            self.tileLayers.append(tile)
        }
        for (index, rect) in rects.enumerated() {
            self.tileLayers[index].frame = rect
        }
    }

    func update(size: CGSize, revealCenter: CGPoint) {
        guard self.size != size, size.width > 0.0, size.height > 0.0 else {
            return
        }
        let isFirst = self.size.width <= 0.0 || self.size.height <= 0.0
        self.size = size
        if isFirst {
            self.rebuild()
        } else {
            self.relayout()
        }
    }

    func tick(time: Double, pan: QrStudioPan, drift: QrStudioDrift, tilt: SIMD2<Double>) {
    }

    func beginReveal(at time: Double) {
    }

    func setVisible(_ isVisible: Bool) {
    }

    func snapshotImage(scale: CGFloat) -> CGImage? {
        let size = self.size
        guard size.width > 0.0, size.height > 0.0, scale > 0.0 else {
            return nil
        }
        let width = max(1, Int(ceil(size.width * scale)))
        let height = max(1, Int(ceil(size.height * scale)))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            return nil
        }
        context.scaleBy(x: CGFloat(width) / size.width, y: CGFloat(height) / size.height)
        context.interpolationQuality = .high
        let bounds = CGRect(origin: CGPoint(), size: size)
        context.setFillColor(self.baseColor.cgColor)
        context.fill(bounds)

        switch self.mode {
        case let .color(color):
            context.setFillColor(color.withAlphaComponent(1.0).cgColor)
            context.fill(bounds)
        case let .gradient(colors, rotation):
            QrStudioThemeBackgroundView.drawGradient(colors: colors.map { $0.withAlphaComponent(1.0) }, rotation: rotation, size: size, in: context)
        case let .background(image, intensity, colors, rotation, _):
            var alpha: CGFloat = 1.0
            var blendMode: CGBlendMode = .normal
            var shouldTile = false
            if let colors = colors?.map({ $0.withAlphaComponent(1.0) }), !colors.isEmpty {
                QrStudioThemeBackgroundView.drawGradient(colors: colors, rotation: rotation, size: size, in: context)
                shouldTile = colors.count > 1
                if colors.count > 1 {
                    alpha = CGFloat(abs(intensity ?? 50)) / 100.0
                    blendMode = .softLight
                }
            }
            if let pattern = image._cgImage {
                QrStudioThemeBackgroundView.drawPattern(pattern, imageSize: image.size, shouldTile: shouldTile, alpha: alpha, blendMode: blendMode, size: size, in: context)
            }
        case .tiled, .plain:
            break
        }
        return context.makeImage()
    }

    private static func drawGradient(colors: [NSColor], rotation: Int32?, size: CGSize, in context: CGContext) {
        guard !colors.isEmpty else {
            return
        }
        let bounds = CGRect(origin: CGPoint(), size: size)
        if colors.count > 2 {
            let gradientSize = size.fitted(CGSize(width: 64.0, height: 64.0))
            let preview = AnimatedGradientBackgroundView.generatePreview(size: CGSize(width: max(1.0, floor(gradientSize.width)), height: max(1.0, floor(gradientSize.height))), colors: colors)
            context.draw(preview, in: bounds)
            return
        }
        let cgColors = Array([colors.first, colors.last].compactMap { $0?.cgColor }.reversed())
        guard let gradient = CGGradient.evenlySpaced(cgColors) else {
            return
        }
        context.saveGState()
        context.clip(to: bounds)
        context.translateBy(x: size.width / 2.0, y: size.height / 2.0)
        context.rotate(by: CGFloat(rotation ?? 0) * CGFloat.pi / -180.0)
        context.translateBy(x: -size.width / 2.0, y: -size.height / 2.0)
        context.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: 0.0), end: CGPoint(x: 0.0, y: size.height), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
    }

    private static func drawPattern(_ pattern: CGImage, imageSize: CGSize, shouldTile: Bool, alpha: CGFloat, blendMode: CGBlendMode, size: CGSize, in context: CGContext) {
        guard imageSize.width > 0.0, imageSize.height > 0.0 else {
            return
        }
        var frame = CGRect(origin: CGPoint(), size: size)
        frame.size.height = max(500.0, frame.height)
        var rects: [CGRect] = []
        let tileSize = imageSize.aspectFitted(frame.size)
        if shouldTile && tileSize.width < frame.width {
            var x: CGFloat = 0.0
            while x < frame.width {
                rects.append(CGRect(x: x, y: (frame.height - tileSize.height) / 2.0, width: tileSize.width, height: tileSize.height))
                x += tileSize.width
            }
        } else {
            let filled = imageSize.aspectFilled(frame.size)
            rects.append(CGRect(x: round((frame.width - filled.width) / 2.0), y: round((frame.height - filled.height) / 2.0), width: filled.width, height: filled.height))
        }
        context.saveGState()
        context.clip(to: CGRect(origin: CGPoint(), size: size))
        context.setBlendMode(blendMode)
        context.setAlpha(alpha)
        for rect in rects {
            context.draw(pattern, in: CGRect(x: rect.minX, y: size.height - rect.maxY, width: rect.width, height: rect.height))
        }
        context.restoreGState()
    }
}
