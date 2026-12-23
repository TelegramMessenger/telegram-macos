import CanvasMetrics
import Cocoa
import Colors; import FoundationUtils
import LoomCore
import LoomUI
import TelegramTheme
import Accelerate

private let markerBrushImage: CGImage? = {
    return editCanvasImage("Icon_EditImageMarkerBrush")?.cgImage
}()

func editImageCanvasBlurredImage(_ image: CGImage) -> CGImage? {
    editImageCanvasBlurredImage(image, size: image.size, colorSpace: image.colorSpace)
}

extension EditImageCanvasEntity.TextAlignment {
    private static let nativeAlignments: [NSTextAlignment] = [.left, .center, .right]
    var nsAlignment: NSTextAlignment { Self.nativeAlignments[rawValue] }
}

func editImageCanvasBlurredImage(_ image: CGImage?, size: CGSize, colorSpace sourceSpace: CGColorSpace?) -> CGImage? {
    let fitted = size.fitted(CGSize(width: 256, height: 256))
    let width = max(1, Int(fitted.width))
    let height = max(1, Int(fitted.height))
    let colorSpace = sourceSpace?.model == .rgb ? sourceSpace! : CGColorSpace(name: CGColorSpace.displayP3)!
    let floatingPoint = image?.bitmapInfo.contains(.floatComponents) ?? false
    let bitsPerComponent = (image?.bitsPerComponent ?? 8) > 8 ? 16 : 8
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | (bitsPerComponent == 16 ? CGBitmapInfo.byteOrder16Little.rawValue : 0) | (floatingPoint ? CGBitmapInfo.floatComponents.rawValue : 0)
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: bitsPerComponent, bytesPerRow: 0, space: colorSpace, bitmapInfo: bitmapInfo) else {
        return nil
    }
    context.interpolationQuality = .medium
    context.setFillColor(PlatformColor.black.cgColor)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    if let image {
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    guard let small = context.makeImage() else {
        return nil
    }
    let rowBytes = width * 16
    let floatInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    guard let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB), let canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 32, bytesPerRow: rowBytes, space: linear, bitmapInfo: floatInfo) else {
        return nil
    }
    let bounds = CGRect(x: 0, y: 0, width: width, height: height)
    canvas.setBlendMode(.copy)
    canvas.draw(small, in: bounds)
    guard let unblurred = canvas.makeImage(), let blurred = editImageCanvasGaussianBlur(unblurred, sigma: 8) else {
        return nil
    }
    context.setBlendMode(.copy)
    context.draw(blurred, in: bounds)
    return context.makeImage()
}

func editImageCanvasGaussianBlur(_ image: CGImage, sigma: Double) -> CGImage? {
    guard image.bitsPerComponent == 32, image.bitsPerPixel == 128, image.bitmapInfo.contains(.floatComponents), let colorSpace = image.colorSpace, let blur = GaussianBlur(sigma: sigma) else {
        return nil
    }
    if #available(macOS 10.15, *) {
        return editImageCanvasAccelerateBlur(image, colorSpace: colorSpace, kernel: blur.kernel)
    }
    return editImageCanvasPortableBlur(image, colorSpace: colorSpace, blur: blur)
}

@available(macOS 10.15, *)
private func editImageCanvasAccelerateBlur(_ image: CGImage, colorSpace: CGColorSpace, kernel: [Float]) -> CGImage? {
    guard let format = vImage_CGImageFormat(bitsPerComponent: 32, bitsPerPixel: 128, colorSpace: colorSpace, bitmapInfo: image.bitmapInfo), var source = try? vImage_Buffer(cgImage: image, format: format) else {
        return nil
    }
    defer {
        source.free()
    }
    guard var target = try? vImage_Buffer(width: Int(source.width), height: Int(source.height), bitsPerPixel: format.bitsPerPixel) else {
        return nil
    }
    defer {
        target.free()
    }
    let flags = vImage_Flags(kvImageEdgeExtend)
    let background: [Float] = [0, 0, 0, 0]
    guard vImageConvolve_ARGBFFFF(&source, &target, nil, 0, 0, kernel, 1, UInt32(kernel.count), background, flags) == kvImageNoError,
          vImageConvolve_ARGBFFFF(&target, &source, nil, 0, 0, kernel, UInt32(kernel.count), 1, background, flags) == kvImageNoError else {
        return nil
    }
    return try? source.createCGImage(format: format)
}

func editImageCanvasFloatPixels(_ image: CGImage) -> [Float]? {
    guard let data = image.dataProvider?.data as Data? else {
        return nil
    }
    return GaussianBlur.unpackFloatRGBA([UInt8](data), width: image.width, height: image.height, bytesPerRow: image.bytesPerRow)
}

func editImageCanvasPortableBlur(_ image: CGImage, colorSpace: CGColorSpace, blur: GaussianBlur) -> CGImage? {
    guard let pixels = editImageCanvasFloatPixels(image), let blurred = blur.apply(to: pixels, width: image.width, height: image.height) else {
        return nil
    }
    let output = GaussianBlur.packFloatRGBA(blurred)
    guard let provider = CGDataProvider(data: Data(output) as CFData) else {
        return nil
    }
    return CGImage(width: image.width, height: image.height, bitsPerComponent: 32, bitsPerPixel: 128, bytesPerRow: image.width * 16, space: colorSpace, bitmapInfo: image.bitmapInfo, provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
}

func editImageCanvasDrawUpright(_ image: CGImage, in rect: CGRect, context: CGContext) {
    context.saveGState()
    context.translateBy(x: 0, y: rect.minY + rect.maxY)
    context.scaleBy(x: 1, y: -1)
    context.draw(image, in: rect)
    context.restoreGState()
}

private func baseOffset(_ offset: CGSize, context: CGContext) -> CGSize {
    let t = context.ctm
    return CGSize(width: t.a * offset.width + t.c * offset.height, height: t.b * offset.width + t.d * offset.height)
}

private func baseScale(_ context: CGContext) -> CGFloat {
    let t = context.ctm
    return sqrt(t.a * t.a + t.b * t.b)
}

private func canvasPoints(_ points: [CGPoint]) -> [CanvasPoint] {
    points.map { CanvasPoint(x: Double($0.x), y: Double($0.y)) }
}

private func cgPoint(_ point: CanvasPoint) -> CGPoint {
    CGPoint(x: CGFloat(point.x), y: CGFloat(point.y))
}

func editImageCanvasDensePoints(_ points: [CGPoint]) -> [CGPoint] {
    CanvasStrokeGeometry.densePoints(canvasPoints(points)).map(cgPoint)
}

private func strokeShape(_ points: [CGPoint], lineWidth: CGFloat) -> CGPath {
    guard let first = points.first, let last = points.last else { return CGMutablePath() }
    if points.count == 1 {
        return CGPath(ellipseIn: CGRect(x: first.x - lineWidth / 2.0, y: first.y - lineWidth / 2.0, width: lineWidth, height: lineWidth), transform: nil)
    }
    let path = CGMutablePath()
    path.move(to: first)
    for i in 1 ..< points.count - 1 {
        let mid = CGPoint(x: (points[i].x + points[i + 1].x) / 2.0, y: (points[i].y + points[i + 1].y) / 2.0)
        path.addQuadCurve(to: mid, control: points[i])
    }
    path.addLine(to: last)
    return path.copy(strokingWithWidth: lineWidth, lineCap: .round, lineJoin: .round, miterLimit: 0)
}

func editImageCanvasArrowHead(points: [CGPoint], lineWidth: CGFloat, canvasSize: CGSize) -> CGPath? {
    guard let head = CanvasStrokeGeometry.arrowHead(
        points: canvasPoints(points),
        lineWidth: Double(lineWidth),
        width: Double(canvasSize.width),
        height: Double(canvasSize.height)
    ) else {
        return nil
    }
    let path = CGMutablePath()
    path.move(to: cgPoint(head.start))
    path.addLine(to: cgPoint(head.tip))
    path.addLine(to: cgPoint(head.end))
    return path
}

private func tintedBrush(_ brush: CGImage, color: EditImageCanvasColor) -> CGImage? {
    let width = brush.width
    let height = brush.height
    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        return nil
    }
    let rect = CGRect(x: 0, y: 0, width: width, height: height)
    context.clip(to: rect, mask: brush)
    context.setFillColor(color.withAlpha(1.0).cgColor)
    context.fill(rect)
    return context.makeImage()
}

private func stampMarker(_ points: [CGPoint], lineWidth: CGFloat, color: EditImageCanvasColor, context: CGContext) {
    guard let brush = markerBrushImage, let tinted = tintedBrush(brush, color: color) else {
        context.addPath(strokeShape(points, lineWidth: lineWidth))
        context.setFillColor(color.withAlpha(color.alpha * 0.7).cgColor)
        context.fillPath()
        return
    }
    let stamps = CanvasStrokeGeometry.markerStamps(points: canvasPoints(points), lineWidth: Double(lineWidth), alpha: Double(color.alpha))
    let rect = CGRect(x: -lineWidth / 2.0, y: -lineWidth / 2.0, width: lineWidth, height: lineWidth)
    context.setAlpha(CGFloat(stamps.stampAlpha))
    for sample in stamps.positions {
        context.saveGState()
        context.translateBy(x: CGFloat(sample.x), y: CGFloat(sample.y))
        context.rotate(by: -0.55)
        context.draw(tinted, in: rect)
        context.restoreGState()
    }
}

private func drawNeon(_ points: [CGPoint], lineWidth: CGFloat, color: EditImageCanvasColor, imageSize: CGSize, context: CGContext) {
    var glowColor = color.withAlpha(1.0)
    var fillColor = EditImageCanvasColor.white
    let neon = CanvasStrokeGeometry.neonParameters(width: Double(imageSize.width), height: Double(imageSize.height), lightness: Double(glowColor.lightness))
    let strokeWidth = CGFloat(neon.strokeWidth)
    let shadowRadius = CGFloat(neon.shadowRadius)
    let corePath = strokeShape(points, lineWidth: lineWidth)
    let glowPath = strokeShape(points, lineWidth: lineWidth * 2.0)
    if neon.usesDarkFallback {
        fillColor = glowColor
        glowColor = EditImageCanvasColor(rgb: 0x440881)
    }
    let shift = CGFloat(neon.shift)
    context.saveGState()
    context.translateBy(x: -shift, y: -shift)
    context.addPath(glowPath)
    context.setFillColor(fillColor.cgColor)
    context.setStrokeColor(fillColor.cgColor)
    context.setLineWidth(strokeWidth * 0.5)
    context.setShadow(offset: baseOffset(CGSize(width: shift, height: shift), context: context), blur: shadowRadius * 1.9 * baseScale(context), color: glowColor.withAlpha(0.87).cgColor)
    context.drawPath(using: .fillStroke)
    context.restoreGState()

    context.addPath(corePath)
    context.setLineWidth(strokeWidth)
    context.setStrokeColor(fillColor.mixed(with: glowColor, fraction: 0.25).cgColor)
    context.strokePath()

    context.addPath(corePath)
    context.setFillColor(fillColor.cgColor)
    context.fillPath()
}

func applyPaints(_ touches: [EditImageDrawTouch], for context: CGContext, imageSize: CGSize, blurImage: CGImage?) {
    for touch in touches {
        applyPaint(touch, for: context, imageSize: imageSize, blurImage: blurImage)
    }
    context.setBlendMode(.normal)
}

func clipCanvasEraser(_ touch: EditImageDrawTouch, size: CGSize, context: CGContext) {
    let dx = size.width / max(1, touch.canvasSize.width), dy = size.height / max(1, touch.canvasSize.height)
    guard !touch.lines.isEmpty else { return }
    context.addRect(size.bounds)
    context.addPath(strokeShape(touch.lines.map { CGPoint(x: $0.x * dx, y: $0.y * dy) }, lineWidth: touch.width * (dx + dy) / 2))
    context.clip(using: .evenOdd)
}

func applyPaint(_ touch: EditImageDrawTouch, for context: CGContext, imageSize: CGSize, blurImage: CGImage?) {
    let multiplier = CGPoint(x: imageSize.width / max(1, touch.canvasSize.width), y: imageSize.height / max(1, touch.canvasSize.height))
    let lineWidth = touch.width * ((multiplier.x + multiplier.y) / 2.0)
    let points = touch.lines.map { CGPoint(x: $0.x * multiplier.x, y: $0.y * multiplier.y) }
    let rect = CGRect(x: 0, y: 0, width: imageSize.width, height: imageSize.height)
    let color = EditImageCanvasColor(touch.color)

    context.saveGState()
    defer {
        context.restoreGState()
    }
    context.setLineCap(.round)
    context.setLineJoin(.round)

    switch touch.action {
    case .draw, .drawArrow, .clear:
        guard !points.isEmpty else { return }
        let erasing = touch.action == .clear
        context.setBlendMode(erasing ? .clear : (color.alpha < 1.0 ? .copy : .normal))
        let stroke = strokeShape(points, lineWidth: lineWidth)
        if touch.action == .drawArrow {
            let path = CGMutablePath()
            path.addPath(stroke)
            if let head = editImageCanvasArrowHead(points: points, lineWidth: lineWidth, canvasSize: imageSize) {
                path.addPath(head.copy(strokingWithWidth: lineWidth, lineCap: .round, lineJoin: .round, miterLimit: 0))
            }
            context.addPath(path)
        } else {
            context.addPath(stroke)
        }
        context.setFillColor(erasing ? PlatformColor.black.cgColor : color.cgColor)
        context.fillPath()
    case .marker:
        guard !points.isEmpty else {
            return
        }
        context.setBlendMode(.normal)
        stampMarker(points, lineWidth: lineWidth, color: color, context: context)
    case .neon:
        guard !points.isEmpty else {
            return
        }
        context.setBlendMode(.normal)
        drawNeon(points, lineWidth: lineWidth, color: color, imageSize: imageSize, context: context)
    case .blur:
        guard !points.isEmpty, let blurImage = blurImage else {
            return
        }
        context.setBlendMode(.normal)
        context.addPath(strokeShape(points, lineWidth: lineWidth))
        context.clip()
        editImageCanvasDrawUpright(blurImage, in: rect, context: context)
    case .fill:
        context.setBlendMode(.normal)
        context.setFillColor(color.cgColor)
        context.fill(rect)
    case .eraseAll:
        context.clear(rect)
    case .blurAll:
        guard let blurImage = blurImage else {
            return
        }
        context.setBlendMode(.normal)
        editImageCanvasDrawUpright(blurImage, in: rect, context: context)
    }
}

private func trianglePath(_ triangle: (CanvasPoint, CanvasPoint, CanvasPoint)) -> CGPath {
    let path = CGMutablePath()
    path.move(to: cgPoint(triangle.0))
    path.addLine(to: cgPoint(triangle.1))
    path.addLine(to: cgPoint(triangle.2))
    path.closeSubpath()
    return path
}

func editImageCanvasVectorPath(_ vector: EditImageCanvasEntity.Vector, referenceSize: CGSize) -> CGPath {
    let lineWidth = EditImageCanvasMetrics.entityLineWidth(vector.lineWidth, referenceSize: referenceSize)
    let plan = CanvasVectorGeometry.curvePlan(
        start: CanvasPoint(x: Double(vector.start.x), y: Double(vector.start.y)),
        end: CanvasPoint(x: Double(vector.end.x), y: Double(vector.end.y)),
        mid: CanvasPoint(x: Double(vector.mid.x), y: Double(vector.mid.y)),
        lineWidth: Double(lineWidth),
        hasArrow: vector.type != .line,
        twoSided: vector.type == .twoSidedArrow
    )

    let linePath = CGMutablePath()
    linePath.move(to: cgPoint(plan.lineStart))
    linePath.addCurve(to: cgPoint(plan.midPoint), control1: cgPoint(plan.startControl), control2: cgPoint(plan.incoming))
    linePath.addCurve(to: cgPoint(plan.lineEnd), control1: cgPoint(plan.outgoing), control2: cgPoint(plan.endControl))

    let path = CGMutablePath()
    path.addPath(linePath.copy(strokingWithWidth: lineWidth, lineCap: .square, lineJoin: .round, miterLimit: 0))
    if let endArrow = plan.endArrow {
        path.addPath(trianglePath(endArrow))
    }
    if let startArrow = plan.startArrow {
        path.addPath(trianglePath(startArrow))
    }
    return path
}

final class EditImageCanvasTextLayout {
    let text: EditImageCanvasEntity.Text
    let referenceSize: CGSize
    let boxSize: CGSize
    let metrics: LoomRecord
    let color: PlatformColor
    private let planner: LoomLayoutPlan
    private let fragments: [Value]
    private let registry = LoomHostText(limit: 1, keepsTextForRegistration: false)
    private var spans: Value = .null

    init(text: EditImageCanvasEntity.Text, referenceSize: CGSize) {
        self.text = text
        self.referenceSize = referenceSize
        let unit = EditImageCanvasMetrics.unit(referenceSize)
        guard let document = LoomArtwork.document("imagecanvas.caption", bundle: .module) else { preconditionFailure("Missing caption document") }
        planner = LoomLayoutPlan(document: document)
        metrics = planner.evaluate("configure", [.double(max(referenceSize.width, referenceSize.height)), .double(text.fontSize),
            .int(text.style.rawValue), .double(text.color.lightness), .double(unit)])
        color = ["white": EditImageCanvasColor.white.platformColor, "black": EditImageCanvasColor.black.platformColor][metrics.layoutName("color")] ?? text.color.platformColor
        let font = text.font.font(size: metrics.dimension("size"))

        let string = text.string.isEmpty ? " " : text.string
        let content = LoomCoreTextBackend.Label(string, font: font, color: color.cgColor, alignment: text.alignment.nsAlignment)
        let native = LoomTextKitParagraph(content, width: max(1, text.width), padding: metrics.dimension("padding"))
        let boxWidth = planner.evaluate("measure", [.double(native.size.width), .double(unit)]).dimension("width")
        native.container.size.width = boxWidth
        let boxHeight = planner.evaluate("fit", [.double(native.size.height), .double(font.ascender), .double(font.descender)]).dimension("height")
        self.boxSize = CGSize(width: boxWidth, height: boxHeight)
        self.fragments = Self.lineFragments(native.container)
        if let layout = native.layout(size: boxSize) {
            let generation = registry.register("caption", layout)
            spans = LoomHostText.spans(id: "caption", generation: generation, text: text.string)
        }
    }

    func placement(in size: CGSize, scale: CGFloat, locked: CGFloat?) -> LoomRecord {
        planner.evaluate("place", [.double(size.width), .double(size.height), .double(boxSize.width),
            .double(boxSize.height), .double(scale), locked.map { .double($0) } ?? .null])
    }

    static func lineFragments(_ container: NSTextContainer) -> [Value] {
        guard let manager = container.layoutManager, let storage = manager.textStorage else { return [] }
        let string = storage.string as NSString
        var lines: [Value] = []
        manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(for: container)) { _, used, _, glyphs, _ in
            let range = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            let part = string.substring(with: range)
            lines.append(["x": .double(used.minX), "y": .double(used.minY), "w": .double(used.width), "h": .double(used.height),
                "blank": .bool(part.trimmingCharacters(in: .newlines).isEmpty), "space": .bool(part.hasSuffix(" "))])
        }
        return lines
    }

    static func caption(_ text: EditImageCanvasEntity.Text, fragments: [Value], size: CGSize, unit: CGFloat, scale: CGFloat, spans: Value = .null, registry: LoomHostText? = nil) -> LoomLayerHost? {
        let id = "imagecanvas.caption"
        guard let document = LoomArtwork.document(id, bundle: .module) else { return nil }
        return LoomArtwork.host(id, document: document, state: [
            "width": .double(size.width), "height": .double(size.height), "unit": .double(unit),
            "style": .int(text.style.rawValue), "right": .bool(text.alignment == .right), "empty": .bool(text.string.isEmpty),
            "ink": .string("#" + text.color.hexString), "alpha": .double(text.color.alpha),
            "lightness": .double(text.color.lightness), "lines": .list(fragments), "spans": spans
        ], size: size, scale: scale, hostTextRegistry: registry)
    }

    func draw(in context: CGContext, origin: CGPoint) {
        let unit = EditImageCanvasMetrics.unit(referenceSize)
        if let caption = Self.caption(text, fragments: fragments, size: boxSize, unit: unit, scale: baseScale(context), spans: spans, registry: registry) {
            LoomLayerSnapshot.render(caption, in: context, at: origin)
        }
    }
}

final class EditImageCanvasTextLayoutCache {
    private var layouts: [Int64: EditImageCanvasTextLayout] = [:]

    func layout(for id: Int64, text: EditImageCanvasEntity.Text, referenceSize: CGSize) -> EditImageCanvasTextLayout {
        if let current = layouts[id], current.text == text, current.referenceSize == referenceSize {
            return current
        }
        let layout = EditImageCanvasTextLayout(text: text, referenceSize: referenceSize)
        layouts[id] = layout
        return layout
    }

    func boxSize(for text: EditImageCanvasEntity.Text, referenceSize: CGSize) -> CGSize {
        for layout in layouts.values where layout.text == text && layout.referenceSize == referenceSize {
            return layout.boxSize
        }
        return EditImageCanvasTextLayout(text: text, referenceSize: referenceSize).boxSize
    }

    func prune(_ ids: Set<Int64>) {
        for key in layouts.keys where !ids.contains(key) {
            layouts.removeValue(forKey: key)
        }
    }
}

func applyEntities(_ entities: [EditImageCanvasEntity], for context: CGContext, size: CGSize) {
    guard !entities.isEmpty else { return }
    let media = EditImageCanvasMedia()
    guard let surface = media.overlay(entities, size: size) else { return }
    LoomLayerSnapshot.render(surface, in: context)
}

func editImageCanvasPaintBuffer(_ touches: [EditImageDrawTouch], size: CGSize, scale: CGFloat, blur: CGImage?, previous: CGImage? = nil) -> CGImage? {
    editImageCanvasGenerateImage(CGSize(width: size.width * scale, height: size.height * scale), colorSpace: deviceColorSpace, flipped: true) { _, context in
        context.scaleBy(x: scale, y: scale)
        if let previous { editImageCanvasDrawUpright(previous, in: CGRect(origin: .zero, size: size), context: context) }
        applyPaints(touches, for: context, imageSize: size, blurImage: blur)
    }
}

func editImageCanvasAsset(_ entity: EditImageCanvasEntity, cache: EditImageCanvasTextLayoutCache, frame: CGImage?, size: CGSize, scale: CGFloat, zoom: CGFloat) -> CGImage? {
    if case let .sticker(sticker) = entity.content { return frame ?? sticker.image }
    if let reaction = entity.storyReaction { return reaction.icon.image }
    let pixels = CGSize(width: size.width * scale, height: size.height * scale), reference = entity.referenceSize
    func badge(_ plan: EditImageCanvasBadgePlan, _ appearance: EditImageCanvasBadgeAppearance, icon: CGImage?) -> CGImage? {
        plan.image(appearance, icon: icon, size: pixels, scale: scale * zoom, colorSpace: deviceColorSpace)
    }
    switch entity.content {
    case let .link(link):
        return badge(link.layout(referenceSize: reference), link, icon: link.icon)
    case let .location(location):
        return badge(location.layout(referenceSize: reference), location, icon: location.flag == nil ? editCanvasImage("Icon_EditImageLocation")?.cgImage : nil)
    case let .weather(weather):
        return badge(weather.layout(referenceSize: reference), weather, icon: frame ?? weather.artwork?.image)
    case .text, .sticker, .reaction, .shape, .bubble, .vector:
        break
    }
    return editImageCanvasGenerateImage(pixels, colorSpace: deviceColorSpace, flipped: true) { pixels, context in
        guard case let .text(text) = entity.content else { return }
        context.translateBy(x: pixels.width / 2, y: pixels.height / 2)
        context.scaleBy(x: scale * zoom, y: scale * zoom)
        let layout = cache.layout(for: entity.id, text: text, referenceSize: reference)
        layout.draw(in: context, origin: CGPoint(x: -layout.boxSize.width / 2, y: -layout.boxSize.height / 2))
    }
}

public func editImageCanvasEmojiImage(_ emoji: String) -> CGImage? {
    LoomArtwork.image("imagecanvas.emoji", bundle: .module, state: ["emoji": .string(emoji)], scale: 1, space: deviceColorSpace)
}
