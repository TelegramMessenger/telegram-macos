import Cocoa
import LoomUI; import PlatformServices; import FoundationUtils
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import ThemeSettings
import ColorPalette
import ImageDecodeXPC

final class QrStudioThemeBackgroundView: QrStudioBackgroundContent {
    let layer = qrStudioMakeRootLayer(masksToBounds: false)
    let wantsFullFrameRate = false

    private let contentLayer = qrStudioMakeRootLayer(masksToBounds: false)
    private let baseColor: PlatformColor
    private let wallpaperDisposable = MetaDisposable()
    private var mode: TableBackgroundMode = .plain
    private var size = CGSize.zero
    private var gradientLayer: CAGradientLayer?
    private var previewLayer: CALayer?
    private var tileLayers: [CALayer] = []
    private var gradientColors: [CGColor] = []
    private var gradientRotation: Int32?

    init(context: any AccountContextProtocol, theme: QrStudioTheme) {
        self.baseColor = theme.colors.first?.platformColor ?? .white
        self.layer.backgroundColor = self.baseColor.cgColor
        self.layer.addSublayer(self.contentLayer)

        let wallpaper = Wallpaper(theme.wallpaper)
        let emoticonThemes = accountEmoticonThemes(for: context)
        switch wallpaper {
        case .image, .file, .custom:
            let fallback: TableBackgroundMode = theme.colors.count > 1 ? .gradient(colors: theme.colors.map { $0.platformColor.cgColor }, rotation: nil) : .color(color: self.baseColor.cgColor)
            self.setMode(fallback, animated: false)
            self.wallpaperDisposable.set(((AppActions.perform(.qrStudioMoveWallpaperToCache, context, wallpaper) ?? .single(wallpaper))
            |> deliverOn(Queue(queue: ImageDecodeClient.synchronousQueue))
            |> map { wallpaper in generateBackgroundMode(wallpaper, palette: dayClassicPalette, emoticonThemes: emoticonThemes) }
            |> deliverOnMainQueue).start(next: { [weak self] mode in
                self?.setMode(mode, animated: true)
            }))
        default:
            self.setMode(generateBackgroundMode(wallpaper, palette: dayClassicPalette, emoticonThemes: emoticonThemes), animated: false)
        }
    }

    deinit {
        self.wallpaperDisposable.dispose()
    }

    private func setMode(_ mode: TableBackgroundMode, animated: Bool) {
        guard self.mode != mode else { return }
        self.mode = mode
        if animated { qrStudioFade(self.contentLayer, key: "transition") }
        self.rebuild()
    }

    private func clearSublayers() {
        self.gradientLayer?.removeFromSuperlayer()
        self.gradientLayer = nil
        self.previewLayer?.removeFromSuperlayer()
        self.previewLayer = nil
        for tile in self.tileLayers { tile.removeFromSuperlayer() }
        self.tileLayers = []
        self.gradientColors = []
    }

    private func rebuild() {
        guard self.size.width > 0.0, self.size.height > 0.0 else { return }
        qrStudioNoActions {
            self.clearSublayers()
            self.contentLayer.backgroundColor = nil
            switch self.mode {
            case let .color(color):
                self.contentLayer.backgroundColor = color.copy(alpha: 1.0)
            case let .gradient(colors, rotation):
                self.buildGradient(colors: colors, rotation: rotation)
            case let .background(_, _, colors, rotation):
                if let colors, !colors.isEmpty {
                    self.buildGradient(colors: colors, rotation: rotation)
                }
            case .tiled, .plain:
                break
            }
            self.layoutContent()
        }
    }

    private func layoutContent() {
        let size = self.size
        let bounds = CGRect(origin: .zero, size: size)
        self.contentLayer.frame = bounds
        if let plane = self.previewLayer {
            plane.contents = self.gradientPreview(side: 16.0)
            plane.frame = bounds
        }
        if let gradient = self.gradientLayer {
            gradient.frame = bounds
            let angle = CGFloat(self.gradientRotation ?? 0) * CGFloat.pi / 180.0
            let x = size.width * sin(angle) / size.height, y = cos(angle)
            let length = x * x + y * y
            if length > 0.0 {
                let dx = x / length / 2.0, dy = y / length / 2.0
                gradient.startPoint = CGPoint(x: 0.5 - dx, y: 0.5 + dy)
                gradient.endPoint = CGPoint(x: 0.5 + dx, y: 0.5 - dy)
            }
        }
        if case let .background(image, intensity, _, _) = self.mode {
            self.layoutTiles(image: image, intensity: intensity)
        }
    }

    private func gradientPreview(side: CGFloat) -> CGImage {
        let fitted = self.size.fitted(CGSize(width: side, height: side))
        return LoomWallpaperGradient.preview(size: CGSize(width: max(1.0, floor(fitted.width)), height: max(1.0, floor(fitted.height))), colors: self.gradientColors)
    }

    private var gradientEndpoints: [CGColor] {
        [self.gradientColors.last, self.gradientColors.first].compactMap { $0 }
    }

    private func buildGradient(colors: [CGColor], rotation: Int32?) {
        let scale = System.backingScale
        self.gradientColors = colors.map { $0.copy(alpha: 1.0) ?? $0 }
        self.gradientRotation = rotation
        if colors.count > 2 {
            let plane = CALayer()
            plane.contentsGravity = .resize
            plane.contentsScale = scale
            self.contentLayer.addSublayer(plane)
            self.previewLayer = plane
            return
        }
        let gradient = CAGradientLayer()
        gradient.contentsScale = scale
        let cgColors = self.gradientEndpoints
        if let first = cgColors.first, let last = cgColors.last {
            let space = CGColorSpaceCreateDeviceRGB()
            let stopCount = 9
            if let from = first.converted(to: space, intent: .defaultIntent, options: nil)?.components, from.count == 4,
               let to = last.converted(to: space, intent: .defaultIntent, options: nil)?.components, to.count == 4 {
                var stops: [CGColor] = []
                var locations: [NSNumber] = []
                for index in 0 ..< stopCount {
                    let f = CGFloat(index) / CGFloat(stopCount - 1)
                    var components = (0 ..< 4).map { from[$0] + (to[$0] - from[$0]) * f }
                    if let color = CGColor(colorSpace: space, components: &components) {
                        stops.append(color)
                        locations.append(NSNumber(value: Double(f)))
                    }
                }
                if stops.count == stopCount {
                    gradient.colors = stops
                    gradient.locations = locations
                } else {
                    gradient.colors = [first, last]
                }
            } else {
                gradient.colors = [first, last]
            }
        }
        self.contentLayer.addSublayer(gradient)
        self.gradientLayer = gradient
    }

    private var shouldTile: Bool { self.gradientColors.count > 1 }

    private func patternRects(imageSize: CGSize) -> [CGRect] {
        let size = self.size
        guard imageSize.width > 0.0, imageSize.height > 0.0 else { return [] }
        let frame = CGRect(x: 0.0, y: 0.0, width: size.width, height: max(500.0, size.height))
        let tileSize = imageSize.aspectFitted(frame.size)
        if self.shouldTile && tileSize.width > 0.0 && tileSize.width < frame.width {
            return stride(from: CGFloat(0.0), to: frame.width, by: tileSize.width).map {
                CGRect(x: $0, y: (frame.height - tileSize.height) / 2.0, width: tileSize.width, height: tileSize.height)
            }
        }
        let filled = imageSize.aspectFilled(frame.size)
        return [CGRect(x: round((frame.width - filled.width) / 2.0), y: round((frame.height - filled.height) / 2.0), width: filled.width, height: filled.height)]
    }

    private func layoutTiles(image: LoomImage, intensity: Int32?) {
        let parent = self.previewLayer ?? self.gradientLayer ?? self.contentLayer
        let rects = self.patternRects(imageSize: image.size)
        while self.tileLayers.count > rects.count { self.tileLayers.removeLast().removeFromSuperlayer() }
        while self.tileLayers.count < rects.count {
            let tile = SimpleLayer()
            tile.contents = image.nsImage
            tile.contentsScale = System.backingScale
            if self.shouldTile {
                tile.compositingFilter = "softLightBlendMode"
                tile.opacity = Float(abs(intensity ?? 50)) / 100.0
            }
            parent.addSublayer(tile)
            self.tileLayers.append(tile)
        }
        for (index, rect) in rects.enumerated() { self.tileLayers[index].frame = rect }
    }

    func update(size: CGSize, revealCenter: CGPoint) {
        guard self.size != size, size.width > 0.0, size.height > 0.0 else { return }
        let isFirst = self.size.width <= 0.0 || self.size.height <= 0.0
        self.size = size
        if isFirst { self.rebuild() } else { qrStudioNoActions { self.layoutContent() } }
    }

    func snapshotImage(scale: CGFloat) -> CGImage? {
        let size = self.size
        guard size.width > 0.0, size.height > 0.0, scale > 0.0 else { return nil }
        let width = max(1, Int(ceil(size.width * scale))), height = max(1, Int(ceil(size.height * scale)))
        return qrStudioBitmapImage(width: width, height: height, opaque: true) { context in
            context.scaleBy(x: CGFloat(width) / size.width, y: CGFloat(height) / size.height)
            context.interpolationQuality = .high
            let bounds = CGRect(origin: .zero, size: size)
            context.setFillColor(self.contentLayer.backgroundColor ?? self.baseColor.cgColor)
            context.fill(bounds)
            if self.gradientColors.count > 2 {
                context.draw(self.gradientPreview(side: 64.0), in: bounds)
            } else if !self.gradientColors.isEmpty, let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: self.gradientEndpoints as CFArray, locations: nil) {
                context.saveGState()
                context.clip(to: bounds)
                context.translateBy(x: size.width / 2.0, y: size.height / 2.0)
                context.rotate(by: CGFloat(self.gradientRotation ?? 0) * CGFloat.pi / -180.0)
                context.translateBy(x: -size.width / 2.0, y: -size.height / 2.0)
                context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0.0, y: size.height), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                context.restoreGState()
            }
            if case let .background(image, intensity, _, _) = self.mode, let pattern = image.cgImage {
                context.clip(to: bounds)
                context.setBlendMode(self.shouldTile ? .softLight : .normal)
                context.setAlpha(self.shouldTile ? CGFloat(abs(intensity ?? 50)) / 100.0 : 1.0)
                for rect in self.patternRects(imageSize: image.size) {
                    context.draw(pattern, in: CGRect(x: rect.minX, y: size.height - rect.maxY, width: rect.width, height: rect.height))
                }
            }
        }
    }
}
