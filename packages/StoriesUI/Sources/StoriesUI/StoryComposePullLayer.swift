import AppKit
import CoreImage
import CoreText
import QuartzCore

public final class StoryComposePullLayer: CALayer {
    public static let avatarDiameter: CGFloat = 52

    private static let canvasSize = CGSize(width: 160, height: 84)
    private static let blobHeight: CGFloat = 60
    private static let avatarCenterX: CGFloat = 165
    private static let context = CIContext(options: [.workingColorSpace: NSNull()])

    private static let blobKernel = CIColorKernel(source: """
        float blobSmoothMin(float a, float b, float k) {
            float h = pow(clamp(0.5 + 0.5 * (a - b) / k, 0.0, 1.0), 0.6);
            return mix(a, b, h) - k * h * (1.0 - h);
        }

        kernel vec4 storyComposeBlob(vec2 resolution, float offset, float emptyAvatar, vec3 accent, vec3 top, vec3 bottom) {
            float aspect = resolution.x / resolution.y;
            vec2 position = destCoord() / resolution * 2.0 - 1.0;
            position.x *= aspect;
            vec2 primary = vec2(85.0 / 30.0, 0.0);
            vec2 secondary = vec2((85.0 - offset) / 30.0, 0.0);
            float primarySize = mix(60.0, 52.0 * (0.96 + clamp((offset - 20.0) / 10.0, 0.0, 1.0) * 0.04), emptyAvatar);
            float secondaryBase = mix(0.68, 0.62, emptyAvatar);
            float secondaryScale = offset < 20.0
                ? secondaryBase + offset / 20.0 * 0.2
                : clamp(max(secondaryBase + 0.2, offset / 75.0), 0.0, 1.0);
            float binding = 0.45 * (1.0 + 1.1 * smoothstep(0.0, 2.0, length(primary - secondary)));
            float primaryDistance = length(position - primary);
            float secondaryDistance = length(position - secondary);
            float shape = blobSmoothMin(blobSmoothMin(1.0, primaryDistance - primarySize / 60.0, binding),
                                        secondaryDistance - 55.0 * secondaryScale / 60.0, binding);
            float aa = 2.0 / resolution.y;
            float alpha = 1.0 - smoothstep(-aa, aa, shape);
            float influence = 1.0 - smoothstep(-aa, aa, primaryDistance - primarySize / 60.0 * 1.2);
            if (emptyAvatar > 0.5) {
                float cutRadius = (60.0 + clamp((offset - 48.0) / 20.0, 0.0, 1.0) * 14.0) / 60.0;
                float featheredDistance = length(position - vec2(primary.x * 1.131, 0.0));
                float feather = smoothstep(cutRadius - 0.21, cutRadius + 0.21, featheredDistance);
                float rightFade = 1.0 - smoothstep(0.0, 0.22, position.x - 0.94 * aspect);
                alpha *= mix(1.0, feather, influence) * rightFade * clamp(offset / 10.0, 0.0, 1.0);
            } else {
                float hole = smoothstep(-aa, aa, primaryDistance - 58.0 / 60.0);
                alpha *= mix(1.0, hole, influence);
            }

            vec2 fraction = destCoord() / resolution;
            float accentFraction = 1.0 - clamp((fraction.x - 0.5) / 0.34, 0.0, 1.0);
            vec3 color = mix(mix(bottom, top, fraction.y), accent, accentFraction);
            return vec4(color * alpha, alpha);
        }
        """)

    private var icon: CIImage?
    private var label: CIImage?
    private var accent: CIVector?
    private var top: CIVector?
    private var bottom: CIVector?
    private var scale: CGFloat = 1
    private var emptyAvatar = true

    public init(avatarScale: CGFloat, backingScale: CGFloat, accent: NSColor, foreground: NSColor, text: NSColor, title: String, storyColors: (NSColor, NSColor)?) {
        super.init()
        scale = avatarScale * backingScale
        emptyAvatar = storyColors == nil
        self.accent = Self.components(accent)
        top = Self.components(storyColors?.0 ?? accent)
        bottom = Self.components(storyColors?.1 ?? accent)
        if let image = Self.drawImage(size: CGSize(width: 30, height: 30), scale: scale, draw: { context in
            Self.drawPlus(in: context, size: 30, lineLength: 19, lineWidth: 3, color: foreground)
        }) {
            icon = CIImage(cgImage: image)
        }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: title, attributes: [.font: NSFont.normal(11), .foregroundColor: text]))
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds).integral
        if let image = Self.drawImage(size: bounds.size, scale: scale, draw: { context in
            context.textPosition = CGPoint(x: -bounds.minX, y: -bounds.minY)
            CTLineDraw(line, context)
        }) {
            label = CIImage(cgImage: image)
        }
        contentsScale = backingScale
        zPosition = 1001
    }

    public override init(layer: Any) {
        super.init(layer: layer)
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func update(distance: CGFloat, avatarCenter: CGPoint, captionCenterY: CGFloat, avatarScale: CGFloat) {
        let blobSize = CGSize(width: (Self.canvasSize.width * scale).rounded(), height: (Self.blobHeight * scale).rounded())
        let blobBounds = CGRect(origin: .zero, size: blobSize)
        guard let accent, let top, let bottom,
              var image = Self.blobKernel?.apply(extent: blobBounds, arguments: [
                CIVector(x: blobSize.width, y: blobSize.height), distance, emptyAvatar ? 1.0 : 0.0, accent, top, bottom
              ]) else {
            return
        }

        let canvasHeight = (Self.canvasSize.height * scale).rounded()
        let captionY = (captionCenterY - avatarCenter.y) * contentsScale
        let canvasBounds = CGRect(x: 0, y: blobSize.height - canvasHeight, width: blobSize.width, height: canvasHeight)
        let iconOffset = max(0, distance - 35)
        let opacity = min(1, iconOffset / 15)
        let blur = max(0, 8 - iconOffset / 20 * 8) * scale
        let centerX = (Self.avatarCenterX - distance) * scale

        if opacity > 0 {
            if let icon {
                let overlay = Self.position(icon, x: centerX, y: blobSize.height / 2, opacity: opacity, blur: blur)
                image = overlay.applyingFilter("CISourceAtopCompositing", parameters: [kCIInputBackgroundImageKey: image])
            }
            if let label {
                let caption = Self.position(label, x: centerX, y: blobSize.height / 2 - captionY, opacity: opacity, blur: blur)
                image = caption.composited(over: image)
            }
        }

        frame = CGRect(x: avatarCenter.x - Self.avatarCenterX * avatarScale,
                       y: avatarCenter.y - Self.blobHeight * avatarScale / 2,
                       width: canvasBounds.width / contentsScale,
                       height: canvasBounds.height / contentsScale)
        contents = Self.context.createCGImage(image, from: canvasBounds)
    }

    public static func badgeFrame(in avatar: CGRect) -> CGRect {
        let scale = avatar.width / avatarDiameter
        return CGRect(x: avatar.maxX - 17 * scale, y: avatar.maxY - 18 * scale,
                      width: 16 * scale, height: 16 * scale)
    }

    public static func badgeCutoutFrame(in avatar: CGRect, backingScale: CGFloat) -> CGRect {
        let scale = avatar.width / avatarDiameter
        let pixel = 1 / backingScale
        let size = (18 + pixel * 2) * scale
        return CGRect(x: avatar.maxX - size + pixel * scale, y: avatar.maxY - size + (pixel - 1) * scale,
                      width: size, height: size)
    }

    public static func badgeImage(avatarScale: CGFloat, backingScale: CGFloat, fill: NSColor, foreground: NSColor) -> CGImage? {
        let size: CGFloat = 16
        return drawImage(size: CGSize(width: size, height: size), scale: avatarScale * backingScale) { context in
            context.setFillColor(fill.cgColor)
            context.fillEllipse(in: CGRect(x: 0, y: 0, width: size, height: size))
            let pixel = 1 / backingScale
            drawPlus(in: context, size: size, lineLength: 9 + pixel, lineWidth: 3 * pixel, color: foreground)
        }
    }

    private static func position(_ image: CIImage, x: CGFloat, y: CGFloat, opacity: CGFloat, blur: CGFloat) -> CIImage {
        return image
            .transformed(by: CGAffineTransform(translationX: x - image.extent.midX, y: y - image.extent.midY))
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: blur])
            .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: opacity)])
    }

    private static func components(_ color: NSColor) -> CIVector {
        let rgb = color.usingColorSpace(.sRGB) ?? .white
        return CIVector(x: rgb.redComponent, y: rgb.greenComponent, z: rgb.blueComponent)
    }

    private static func drawImage(size: CGSize, scale: CGFloat, draw: (CGContext) -> Void) -> CGImage? {
        guard size.width > 0, size.height > 0,
              let context = CGContext(data: nil, width: Int(ceil(size.width * scale)), height: Int(ceil(size.height * scale)),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        context.clear(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        context.scaleBy(x: CGFloat(context.width) / size.width, y: CGFloat(context.height) / size.height)
        draw(context)
        return context.makeImage()
    }

    private static func drawPlus(in context: CGContext, size: CGFloat, lineLength: CGFloat, lineWidth: CGFloat, color: NSColor) {
        let center = size / 2
        let start = (size - lineLength) / 2
        let end = start + lineLength
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(lineWidth)
        context.setLineCap(.round)
        context.move(to: CGPoint(x: center, y: start))
        context.addLine(to: CGPoint(x: center, y: end))
        context.strokePath()
        context.move(to: CGPoint(x: start, y: center))
        context.addLine(to: CGPoint(x: end, y: center))
        context.strokePath()
    }
}
