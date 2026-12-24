#if !os(macOS)
import Colors; import FoundationUtils; import ColorPalette
import Foundation
import LoomCore; import LoomGeometry; import LoomUI
import PlatformServices
import Strings
import Svg

public enum InterfaceDirection {
    public static let didChange = Notification.Name("TelegramTheme.InterfaceDirection.didChange")
    private static let lock = NSLock()
    private static var value = false

    public static var isRightToLeft: Bool {
        get { lock.withLock { value } }
        set {
            let isNew = lock.withLock { () -> Bool in
                defer { value = newValue }
                return value != newValue
            }
            if isNew { NotificationCenter.default.post(name: didChange, object: nil) }
        }
    }
}

enum InterfaceClock {
    static let changes: [Notification.Name] = [.NSCalendarDayChanged, .NSSystemTimeZoneDidChange]
}

func useThemeColorsInViews() {}

func finishAppearanceChange(isAnimated: Bool, _ finish: @escaping () -> Void) {
    if isAnimated { finish() }
}

func searchPlaceholder() -> String { L.searchField.search }

func systemMimeType(forExtension fileExtension: String) -> String? { Platform.current.filePanels.mimeType(forExtension: fileExtension) }

public extension PlatformColor {
    var cgColor: LoomColor {
        let color = sRGB
        return LoomColor(red: color.redComponent, green: color.greenComponent, blue: color.blueComponent, alpha: color.alpha)
    }

    init(_ color: LoomColor) {
        self.init(red: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
    }
}

enum ThemePictures {
    static let maximumSide: CGFloat = 8192
    static let queue = DispatchQueue(label: "org.telegram.ThemePictures", qos: .userInitiated)
    private static let maximumBytes = 64 << 20

    static func wallpaper(_ data: Data, side: Int) -> LoomPixelImage? {
        guard data.count <= maximumBytes, let image = LoomPictureBackends.current?.image(from: data, size: nil, scale: 1) else { return nil }
        let longest = max(image.width, image.height)
        guard longest > side else { return image }
        let part = CGFloat(side) / CGFloat(longest)
        var drawing = LoomPictureDrawing(size: CGSize(width: max(1, (CGFloat(image.width) * part).rounded()), height: max(1, (CGFloat(image.height) * part).rounded())))
        drawing.draw(image, in: drawing.bounds, quality: .high)
        return drawing.image()
    }

    static func size(of url: URL) -> CGSize? {
        guard let bytes = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes <= maximumBytes,
              let data = try? Data(contentsOf: url) else { return nil }
        return LoomPictureBackends.current?.image(from: data, size: nil, scale: 1)?.pixelSize
    }
}

func themeGlyphMask(_ svg: Data, size: CGSize) -> LoomPixelImage? { themePatternImage(svg, size: size) }

func themeVectorMask(_ svg: Data, size: CGSize, scale: CGFloat) -> LoomPixelImage? {
    themePatternImage(svg, size: CGSize(width: size.width * scale, height: size.height * scale))
}

func themeVectorTile(_ svg: Data, size: CGSize, scale: CGFloat, background: PlatformColor, foreground: PlatformColor) -> LoomPixelImage? {
    func ink(_ color: PlatformColor) -> SvgColor {
        let color = color.cgColor
        return SvgColor(red: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
    }
    return createSvgImage(svg, size, ink(background), ink(foreground), scale, true).flatMap { LoomPixelImage($0) }
}

func themePatternImage(_ svg: Data, size: CGSize) -> LoomPixelImage? {
    createSvgImageNano(svg, size, nil).flatMap { LoomPixelImage($0) }
}

extension LoomImage {
    var platformImage: PlatformImage {
        guard let source = cgImage(scale: System.backingScale) else { return .empty }
        var bytes = Data(capacity: source.width * source.height * 4)
        for row in 0 ..< source.height {
            for start in stride(from: row * source.bytesPerRow, to: row * source.bytesPerRow + source.width * 4, by: 4) {
                bytes.append(contentsOf: [source.pixels[start + 2], source.pixels[start + 1], source.pixels[start], source.pixels[start + 3]])
            }
        }
        return PlatformImage(width: source.width, height: source.height, scale: System.backingScale, pixels: PlatformPixels(premultipliedRGBA: bytes)) ?? .empty
    }
}

extension LoomPixelImage {
    convenience init?(_ image: SvgImage) {
        self.init(width: image.width, height: image.height, bytesPerRow: image.bytesPerRow, pixels: image.pixels)
    }

    var isInDeviceColorSpace: Bool { true }

    var averageColor: PlatformColor? {
        var sums = SIMD3<Int>.zero
        for row in 0 ..< height {
            for start in stride(from: row * bytesPerRow, to: row * bytesPerRow + width * 4, by: 4) {
                sums &+= SIMD3(Int(pixels[start + 2]), Int(pixels[start + 1]), Int(pixels[start]))
            }
        }
        let whole = CGFloat(width * height * 255)
        return PlatformColor(red: CGFloat(sums.x) / whole, green: CGFloat(sums.y) / whole, blue: CGFloat(sums.z) / whole)
    }

    func filtered(_ filter: ContentFilter, size: CGSize) -> LoomPixelImage? {
        var drawing = LoomPictureDrawing(size: size, space: LoomRasterSpace.sRGB)
        drawing.draw(self, in: drawing.bounds)
        return drawing.image { filter.applyBGRA(&$0, width: $1, height: $2, bytesPerRow: $3) }
    }
}

func drawThemeBackground(_ background: TableBackgroundMode, size: CGSize, scale: CGFloat, isDark: Bool, bubbled: Bool) -> LoomPixelImage? {
    var drawing = LoomPictureDrawing(size: size, scale: scale, space: deviceColorSpace)
    drawing.drawBackground(background, isDark: isDark, bubbled: bubbled)
    return drawing.image()
}

func drawThemeArtwork(_ size: CGSize, _ layers: [ThemeArtworkLayer], rotated: Bool, scale: CGFloat) -> LoomPixelImage? {
    ThemeArtworkCanvas.image(size, layers, rotated: rotated, scale: scale)
}

extension LoomArtwork {
    static func render(_ id: String, _ document: Document, state: [String: Value], colors: [String: LoomColor], images: LoomImageSource?, scale: CGFloat, space: LoomColorSpace) -> LoomPixelImage? {
        func render(_ document: Document, _ trust: LoomTrust, _ theme: LoomTheme) -> LoomPixelImage? {
            var theme = theme
            theme.colors.merge(colors) { _, next in next }
            if let images {
                theme.images = { name in
                    guard images.handles(name) else { return nil }
                    var picture: LoomPixelImage?
                    _ = images.loadImage(name, size: images.imageSize(name, scale: scale) ?? .zero, scale: scale) { image, _ in picture = image }
                    return picture
                }
            }
            let ink = LoomContextInk(document: document, trust: trust)
            ink.prepare(state: state, size: CGSize(width: CGFloat.infinity, height: CGFloat.infinity), theme: theme)
            return ink.renderedImage(scale: scale, colorSpace: space)
        }
        let value = current(id, document)
        return render(value.document, value.trust, value.theme) ?? render(document, .app, .light)
    }
}
#endif
