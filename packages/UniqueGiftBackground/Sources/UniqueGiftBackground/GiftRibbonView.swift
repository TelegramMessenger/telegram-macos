import Cocoa
import TelegramTheme
import LoomNative

public enum GiftRibbonPalette {
    public static func red(isDark: Bool) -> [NSColor] {
        return isDark ? [color(0x522124), color(0x653634)] : [color(0xed1c26), color(0xff5c55)]
    }

    public static func blue(isDark: Bool) -> [NSColor] {
        return isDark ? [color(0x142e42), color(0x354f5b)] : [color(0x34a4fc), color(0x6fd3ff)]
    }

    public static var purple: [NSColor] { [color(0x747bf6), color(0xe367d8)] }
    public static var green: [NSColor] { [color(0x4bb121), color(0x53d654)] }
    public static var orange: [NSColor] { [color(0xea8b01), color(0xfab625)] }
    public static var chatRed: [NSColor] { [color(0xd9433a), color(0xff645b)] }

    public static func collectible(outer: NSColor) -> [NSColor] {
        return [
            outer.withMultiplied(hue: 0.97, saturation: 1.45, brightness: 0.89),
            outer.withMultiplied(hue: 1.01, saturation: 1.22, brightness: 1.04)
        ]
    }

    private static func color(_ rgb: UInt32) -> NSColor {
        return presentation.contentFilter.apply(NSColor(srgbRed: CGFloat((rgb >> 16) & 0xff) / 255,
                       green: CGFloat((rgb >> 8) & 0xff) / 255,
                       blue: CGFloat(rgb & 0xff) / 255, alpha: 1))
    }

    public static func chatOverlay(isDark: Bool) -> [NSColor] {
        return [(isDark ? NSColor.white : NSColor.black).withAlphaComponent(0.12)]
    }
}

open class GiftRibbonView: View {
    private struct Style: Equatable {
        let text: String
        let colors: [NSColor]
        let textColor: NSColor
        let direction: GradientImageDirection
        let glass: Bool
    }

    private static let shape = TelegramThemeHooks.shared.image(.giftRibbon).precomposed()
    public static var naturalSize: NSSize { shape.systemSize }
    public static let cardSize = NSMakeSize(58, 58)

    public static func cardFrame(in size: NSSize) -> NSRect {
        return NSRect(origin: NSMakePoint(size.width - cardSize.width + 2, -2), size: cardSize)
    }

    private static let backgrounds = NSCache<NSString, CGImage>()
    private static let letterings = NSCache<NSString, CGImage>()
    private static let letteringQueue = DispatchQueue(label: "org.telegram.GiftRibbonView.lettering", qos: .userInitiated)

    private let artwork = ImageView()
    private let lettering = ImageView()
    private var glassView: LiquidGlassView?
    private var style: Style?

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isEventLess = true
        for view in [artwork, lettering] {
            view.isAccessibilityDecorative = true
            view.contentGravity = .resize
            view.isEventLess = true
            addSubview(view)
        }
    }

    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func update(text: String, colors: [NSColor], textColor: NSColor = .white, direction: GradientImageDirection = .mirroredDiagonal, glass: Bool = System.liquidGlass) {
        let style = Style(text: text, colors: colors, textColor: textColor, direction: direction, glass: glass)
        guard style != self.style else { return }
        self.style = style

        let size = Self.naturalSize
        if bounds.isEmpty {
            setFrameSize(size)
        }

        if style.glass {
            if glassView == nil {
                let glass = LiquidGlassView(frame: bounds, cornerRadius: 0, hasShadow: false, tintAlpha: 0.2, forceAppearance: .forceDark)
                let mask = CALayer()
                mask.contents = Self.shape
                mask.frame = glass.bounds
                glass.layer?.mask = mask
                addSubview(glass, positioned: .below, relativeTo: artwork)
                glassView = glass
            }
        } else {
            glassView?.removeFromSuperview()
            glassView = nil
        }

        let tint = style.glass ? colors.map { $0.withAlphaComponent(min($0.alphaComponent, 0.65)) } : colors
        artwork.image = Self.background(colors: tint, direction: direction)

        let key = "\(text)\u{1}\(textColor)" as NSString
        if let image = Self.letterings.object(forKey: key) {
            lettering.image = image
        } else {
            lettering.image = nil
            Self.letteringQueue.async { [weak self] in
                let image = Self.renderLettering(for: style, size: size)
                DispatchQueue.main.async {
                    if let image {
                        Self.letterings.setObject(image, forKey: key)
                    }
                    guard let self, self.style == style else { return }
                    self.lettering.image = image
                }
            }
        }
        needsLayout = true
    }

    public static func artwork(colors: [NSColor], direction: GradientImageDirection = .mirroredDiagonal, glass: Bool) -> CGImage? {
        let tint = glass ? colors.map { $0.withAlphaComponent(min($0.alphaComponent, 0.65)) } : colors
        return background(colors: tint, direction: direction)
    }

    public static func letteringImage(text: String, textColor: NSColor = .white) -> CGImage? {
        let key = "\(text)\u{1}\(textColor)" as NSString
        if let image = letterings.object(forKey: key) {
            return image
        }
        let style = Style(text: text, colors: [], textColor: textColor, direction: .mirroredDiagonal, glass: false)
        let image = renderLettering(for: style, size: naturalSize)
        if let image {
            letterings.setObject(image, forKey: key)
        }
        return image
    }

    private static func background(colors: [NSColor], direction: GradientImageDirection) -> CGImage? {
        let key = "\(colors)\u{1}\(direction)" as NSString
        if let image = backgrounds.object(forKey: key) {
            return image
        }
        let gradient = generateGradientTintedImage(image: shape, colors: colors, direction: direction)
        let image = generateImage(naturalSize, contextGenerator: { size, context in
            let rect = size.bounds
            context.clear(rect)
            if let gradient {
                context.draw(gradient, in: rect)
            }
            drawRim(in: context, rect: rect)
        })
        if let image {
            backgrounds.setObject(image, forKey: key)
        }
        return image
    }

    private static func renderLettering(for style: Style, size: NSSize) -> CGImage? {
        let text = lettering(for: style, size: size)
        guard let text, style.text.hasPrefix("#") else {
            return text
        }
        return generateImage(size, contextGenerator: { size, context in
            let rect = size.bounds
            context.clear(rect)
            context.draw(text, in: rect)
            drawInset(in: context, mask: text, rect: rect, color: .black.withAlphaComponent(0.46), offset: NSSize(width: 0, height: -0.75))
            drawInset(in: context, mask: text, rect: rect, color: .white.withAlphaComponent(0.66), offset: NSSize(width: 0, height: 0.55))
        })
    }

    private static func lettering(for style: Style, size: NSSize) -> CGImage? {
        let font = NSFont.digits(11, weight: .semibold)
        let color = style.textColor.withAlphaComponent(0.88)
        let text = TextNode.layoutText(.initialize(string: style.text, color: color, font: font), nil, 1, .end, NSMakeSize(.greatestFiniteMagnitude, 20), nil, false, .center)
        return generateImage(size, rotatedContext: { size, context in
            context.clear(size.bounds)
            context.translateBy(x: size.width / 2 + 7, y: size.height / 2 - 7)
            context.rotate(by: .pi / 4)
            let scale = min(1, 56 / max(1, text.0.size.width))
            context.scaleBy(x: scale, y: scale)
            text.1.draw(CGRect(x: -text.0.size.width / 2, y: -text.0.size.height / 2, width: text.0.size.width, height: text.0.size.height), in: context, backingScaleFactor: System.backingScale, backgroundColor: .clear)
        })
    }

    private static func drawRim(in context: CGContext, rect: NSRect) {
        drawInset(in: context, mask: shape, rect: rect, color: .white.withAlphaComponent(0.46), offset: NSSize(width: 0.9, height: -0.9))
        drawInset(in: context, mask: shape, rect: rect, color: .black.withAlphaComponent(0.45), offset: NSSize(width: -0.9, height: 0.9))
    }

    private static func drawInset(in context: CGContext, mask: CGImage, rect: NSRect, color: NSColor, offset: NSSize) {
        context.saveGState()
        context.clip(to: rect, mask: mask)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.setFillColor(color.cgColor)
        context.fill(rect)
        context.setBlendMode(.destinationOut)
        context.draw(mask, in: rect.offsetBy(dx: offset.width, dy: offset.height))
        context.endTransparencyLayer()
        context.restoreGState()
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }

    public override func layout() {
        super.layout()
        if let glassView, glassView.frame.size != bounds.size {
            glassView.frame = bounds
            glassView.layer?.mask?.frame = glassView.bounds
        }
        artwork.frame = bounds
        lettering.frame = bounds
    }
}
