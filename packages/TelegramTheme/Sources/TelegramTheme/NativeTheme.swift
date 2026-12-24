#if os(macOS)
import Colors; import FoundationUtils; import ColorPalette
import Foundation
import ImageDecodeXPC
import LoomCore; import LoomGeometry; import LoomNavigation; import LoomUI
import PlatformServices
import Strings
import Svg

public enum InterfaceDirection {
    public static var isRightToLeft: Bool { LoomNavigationStage.rightToLeft }
    public static var didChange: Notification.Name { LoomNavigationStage.directionDidChange }
}

enum InterfaceClock {
    static let changes: [Notification.Name] = [.NSCalendarDayChanged, .NSSystemClockDidChange, .NSSystemTimeZoneDidChange]
}

public protocol AppearanceViewProtocol: LoomAppearanceView { func updateLocalizationAndTheme(theme: PresentationTheme) }
public extension AppearanceViewProtocol {
    func applyAppearance(_ theme: AnyObject) { if let theme = theme as? PresentationTheme { updateLocalizationAndTheme(theme: theme) } }
}
extension LoomHostView: AppearanceViewProtocol { public func updateLocalizationAndTheme(theme: PresentationTheme) { applyAppearance(theme) } }
public extension LoomScreenHost { func updateLocalizationAndTheme(theme: PresentationTheme) { applyAppearance(theme) } }

func useThemeColorsInViews() {
    LoomView.defaultBackgroundColor = { presentation.colors.background.cgColor }
    LoomView.defaultListBackgroundColor = { presentation.colors.listBackground.cgColor }
}

func finishAppearanceChange(isAnimated: Bool, _ finish: @escaping () -> Void) {
    if isAnimated || LoomView.isReplacingAppearance { LoomView.afterAppearanceChange(finish) }
}

func searchPlaceholder() -> String { localizedString("SearchField.Search") }

func systemMimeType(forExtension fileExtension: String) -> String? {
    let identifier = UTTypeCreatePreferredIdentifierForTag(kUTTagClassFilenameExtension, fileExtension as CFString, nil)
    return identifier.flatMap { UTTypeCopyPreferredTagWithClass($0.takeRetainedValue(), kUTTagClassMIMEType)?.takeRetainedValue() as String? }
}

enum ThemePictures {
    static let maximumSide = CGFloat(ImageDecodeLimits.maximumSide)
    static var queue: DispatchQueue { ImageDecodeClient.synchronousQueue }

    static func wallpaper(_ data: Data, side: Int) -> LoomPixelImage? {
        isolatedCGImage(data: data, maxPixelSize: side, preservingSourceColorSpace: true, preservingSourceBitDepth: true)
    }

    static func size(of url: URL) -> CGSize? {
        senderOptionsHeaderImageSize(url) ?? isolatedCGImage(contentsOf: url).map { CGSize(width: $0.width, height: $0.height) }
    }
}

private let senderOptionsHeaderImageExtensions: Set<String> = ["jpg", "jpeg", "jpe", "jfif", "png", "heic", "heif"]

private func senderOptionsHeaderImageSize(_ url: URL) -> NSSize? {
    guard !url.lastPathComponent.contains("@"), senderOptionsHeaderImageExtensions.contains(url.pathExtension.lowercased()) else {
        return nil
    }
    guard let source = remoteImageSourceCreateWithURL(url as CFURL, nil), remoteImageSourceGetCount(source) == 1, let type = remoteImageSourceGetType(source) as String?, ["public.jpeg", "public.heic", "public.heif", "public.png"].contains(type) else {
        return nil
    }
    guard let properties = remoteImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any], let width = (properties["PixelWidth"] as? NSNumber)?.intValue, let height = (properties["PixelHeight"] as? NSNumber)?.intValue, width > 0, height > 0 else {
        return nil
    }
    let dpiWidth = (properties["DPIWidth"] as? NSNumber)?.doubleValue
    let dpiHeight = (properties["DPIHeight"] as? NSNumber)?.doubleValue
    guard dpiWidth == nil || dpiWidth == 72, dpiHeight == nil || dpiHeight == 72 else {
        return nil
    }
    let orientation = (properties["Orientation"] as? NSNumber)?.intValue ?? 1
    guard orientation >= 1 && orientation <= 8 else {
        return nil
    }
    return orientation >= 5 ? NSMakeSize(CGFloat(height), CGFloat(width)) : NSMakeSize(CGFloat(width), CGFloat(height))
}

func themeGlyphMask(_ svg: Data, size: CGSize) -> LoomPixelImage? { LoomImage(data: svg)?.cgImage ?? themePatternImage(svg, size: size) }

func themeVectorMask(_ svg: Data, size: CGSize, scale: CGFloat) -> LoomPixelImage? {
    LoomImage(data: svg)?.cgImage(scale: scale, size: size) ?? themePatternImage(svg, size: CGSize(width: size.width * scale, height: size.height * scale))
}

func themeVectorTile(_ svg: Data, size: CGSize, scale: CGFloat, background: PlatformColor, foreground: PlatformColor) -> LoomPixelImage? {
    createSvgImage(svg, size, background.cgColor, foreground.cgColor, scale, true)
}

func themePatternImage(_ svg: Data, size: CGSize) -> LoomPixelImage? { createSvgImageNano(svg, size, nil) }

extension LoomImage {
    var platformImage: PlatformImage {
        pixels.flatMap { PlatformImage(width: $0.width, height: $0.height, scale: $0.scale, pixels: PlatformPixels(premultipliedRGBA: $0.premultipliedRGBA)) } ?? .empty
    }
}

extension LoomPixelImage {
    var isInDeviceColorSpace: Bool { colorSpace.map { CFEqual($0, deviceColorSpace) } ?? false }
    var averageColor: PlatformColor? { Platform.current.averageColor(of: self, in: PlatformColorSpace(deviceColorSpace) ?? .sRGB) }

    func filtered(_ filter: ContentFilter, size: CGSize) -> LoomPixelImage? {
        LoomRaster.image(in: size.bounds, scale: 1, flipped: false, space: LoomRasterSpace.sRGB) { context in
            context.draw(self, in: size.bounds)
            filter.apply(toNative: context)
        }
    }
}

func drawThemeBackground(_ background: TableBackgroundMode, size: CGSize, scale: CGFloat, isDark: Bool, bubbled: Bool) -> LoomPixelImage? {
    LoomRaster.image(in: size.bounds, scale: scale, flipped: false, space: deviceColorSpace) { drawBg(background, isDark: isDark, bubbled: bubbled, rect: size.bounds, in: $0) }
}

func drawThemeArtwork(_ size: CGSize, _ layers: [ThemeArtworkLayer], rotated: Bool, scale: CGFloat) -> LoomPixelImage? {
    LoomRaster.image(in: size.bounds, scale: scale, flipped: false, space: deviceColorSpace, draw: { [canvasSize = size] ctx in
        let bounds = canvasSize.bounds
        ctx.clear(bounds)
        func beginDrawing(save: Bool = true) {
            if save { ctx.saveGState() }
            if rotated {
                ctx.translateBy(x: 0, y: canvasSize.height)
                ctx.scaleBy(x: 1, y: -1)
            }
        }
        for layer in layers {
            switch layer {
            case let .shape(svg, color, copy):
                guard let mask = ThemeShapeMasks.shared.mask(svg, size: size, scale: scale) else { continue }
                ctx.saveGState()
                ctx.clip(to: bounds, mask: mask)
                ctx.setBlendMode(copy ? .copy : .normal)
                ctx.setFillColor(color.cgColor)
                ctx.fill(bounds)
                ctx.restoreGState()
            case let .clip(svg):
                guard let mask = ThemeShapeMasks.shared.mask(svg, size: size, scale: scale) else { continue }
                ctx.clip(to: bounds, mask: mask)
            case let .mask(image):
                beginDrawing(save: false)
                ctx.clip(to: bounds, mask: image)
            case .difference:
                ctx.setBlendMode(.difference)
            case let .fill(color):
                ctx.setFillColor(color)
                ctx.fill(bounds)
            case .clear:
                ctx.clear(bounds)
            case let .stroke(color, lineWidth, inset):
                beginDrawing()
                ctx.setStrokeColor(color.cgColor)
                ctx.setLineWidth(lineWidth)
                ctx.strokeEllipse(in: bounds.insetBy(dx: inset, dy: inset))
                ctx.restoreGState()
            case let .gradient(colors, cornerRadius):
                beginDrawing()
                if let radius = cornerRadius {
                    ctx.addPath(LoomImageOptions(radius: radius).cornerPath(in: bounds))
                    ctx.clip()
                }
                let start = CGPoint(x: 0, y: cornerRadius == nil ? 0 : canvasSize.height)
                let end = CGPoint(x: cornerRadius == nil ? 0 : canvasSize.width, y: canvasSize.height)
                Platform.current.drawGradient(colors, from: start, to: end, in: ctx)
                ctx.restoreGState()
            case let .image(source, frame), let .imageCutout(source, frame):
                beginDrawing()
                if case .imageCutout = layer {
                    ctx.clip(to: frame, mask: source)
                    ctx.clear(bounds)
                } else {
                    ctx.draw(source, in: frame)
                }
                ctx.restoreGState()
            }
        }
    })
}

public extension LoomArtwork {
    static func host(_ id: String, document: Document, state: [String: Value], size: CGSize, scale: CGFloat, images: LoomImageSource? = nil, rendersInitially: Bool = true, hostTextRegistry: LoomHostText? = nil, colors: [String: LoomColor] = [:]) -> LoomLayerHost {
        let value = current(id, document)
        var theme = value.theme
        theme.colors.merge(colors) { _, next in next }
        let context = LoomUIContext(theme: theme, localize: { $0 })
        return LoomLayerHost(document: value.document, context: context, initialState: state, size: size, images: images, trust: value.trust, scale: scale, startsSources: false, rendersInitially: rendersInitially, hostTextRegistry: hostTextRegistry)
    }

    internal static func render(_ id: String, _ document: Document, state: [String: Value], colors: [String: LoomColor], images: LoomImageSource?, scale: CGFloat, space: LoomColorSpace) -> LoomPixelImage? {
        func render(_ host: LoomLayerHost) -> LoomPixelImage? {
            host.sizesToFit = true
            host.updateNow()
            return LoomLayerSnapshot.image(of: host, space: space)
        }
        if let output = render(host(id, document: document, state: state, size: .zero, scale: scale, images: images, rendersInitially: false, colors: colors)) { return output }
        var theme = LoomTheme.light
        theme.colors.merge(colors) { _, next in next }
        return render(LoomLayerHost(document: document, theme: theme, initialState: state, images: images, trust: .app, scale: scale, startsSources: false, rendersInitially: false))
    }
}
#endif
