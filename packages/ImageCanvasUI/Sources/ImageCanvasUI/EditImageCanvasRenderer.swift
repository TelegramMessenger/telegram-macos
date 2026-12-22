import Cocoa
import LoomAppKit; import Colors; import FoundationUtils
import LoomCore
import LoomUI
import TelegramTheme
import Accelerate

private let markerBrushImage: CGImage? = {
    return editCanvasImage("Icon_EditImageMarkerBrush")?.cgImage(forProposedRect: nil, context: nil, hints: nil)
}()

func editImageCanvasBlurredImage(_ image: CGImage) -> CGImage? {
    editImageCanvasBlurredImage(image, size: image.size, colorSpace: image.colorSpace)
}

func editImageCanvasBlurredImage(_ image: CGImage?, size: CGSize, colorSpace sourceSpace: CGColorSpace?) -> CGImage? {
    let fitted = size.fitted(NSMakeSize(256, 256))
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
    context.setFillColor(NSColor.black.cgColor)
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

func editImageCanvasGaussianKernel(sigma: Double) -> [Float] {
    let radius = max(1, Int(ceil(sigma * 3)))
    let kernel = (-radius ... radius).map { Float(exp(-Double($0 * $0) / (2 * sigma * sigma))) }
    let total = kernel.reduce(0, +)
    return kernel.map { $0 / total }
}

func editImageCanvasGaussianBlur(_ image: CGImage, sigma: Double) -> CGImage? {
    guard image.bitsPerComponent == 32, image.bitsPerPixel == 128, image.bitmapInfo.contains(.floatComponents), let colorSpace = image.colorSpace else {
        return nil
    }
    let kernel = editImageCanvasGaussianKernel(sigma: sigma)
    if #available(macOS 10.15, *) {
        return editImageCanvasAccelerateBlur(image, colorSpace: colorSpace, kernel: kernel)
    }
    return editImageCanvasPortableBlur(image, colorSpace: colorSpace, kernel: kernel)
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

func editImageCanvasPortableBlur(_ image: CGImage, colorSpace: CGColorSpace, kernel: [Float]) -> CGImage? {
    let width = image.width
    let height = image.height
    let rowBytes = image.bytesPerRow
    guard width > 0, height > 0, rowBytes >= width * 16, let data = image.dataProvider?.data as Data?, data.count >= rowBytes * (height - 1) + width * 16 else {
        return nil
    }
    let bytes = [UInt8](data)
    var pixels = [Float](repeating: 0, count: width * height * 4)
    for y in 0 ..< height {
        for x in 0 ..< width * 4 {
            let offset = y * rowBytes + x * 4
            pixels[y * width * 4 + x] = Float(bitPattern: UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8 | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24)
        }
    }
    let radius = kernel.count / 2
    var horizontal = [Float](repeating: 0, count: pixels.count)
    for y in 0 ..< height {
        for x in 0 ..< width {
            for channel in 0 ..< 4 {
                var sum: Float = 0
                for k in 0 ..< kernel.count {
                    let sx = min(width - 1, max(0, x + k - radius))
                    sum += kernel[k] * pixels[(y * width + sx) * 4 + channel]
                }
                horizontal[(y * width + x) * 4 + channel] = sum
            }
        }
    }
    var output = [UInt8](repeating: 0, count: width * height * 16)
    for y in 0 ..< height {
        for x in 0 ..< width {
            for channel in 0 ..< 4 {
                var sum: Float = 0
                for k in 0 ..< kernel.count {
                    let sy = min(height - 1, max(0, y + k - radius))
                    sum += kernel[k] * horizontal[(sy * width + x) * 4 + channel]
                }
                let bits = sum.bitPattern
                let offset = ((y * width + x) * 4 + channel) * 4
                output[offset] = UInt8(truncatingIfNeeded: bits)
                output[offset + 1] = UInt8(truncatingIfNeeded: bits >> 8)
                output[offset + 2] = UInt8(truncatingIfNeeded: bits >> 16)
                output[offset + 3] = UInt8(truncatingIfNeeded: bits >> 24)
            }
        }
    }
    guard let provider = CGDataProvider(data: Data(output) as CFData) else {
        return nil
    }
    return CGImage(width: width, height: height, bitsPerComponent: 32, bitsPerPixel: 128, bytesPerRow: width * 16, space: colorSpace, bitmapInfo: image.bitmapInfo, provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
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

func editImageCanvasDensePoints(_ points: [CGPoint]) -> [CGPoint] {
    guard points.count > 2 else {
        return points
    }
    var result: [CGPoint] = [points[0]]
    var current = points[0]
    for i in 1 ..< points.count - 1 {
        let control = points[i]
        let end = CGPoint(x: (points[i].x + points[i + 1].x) / 2.0, y: (points[i].y + points[i + 1].y) / 2.0)
        let length = hypot(control.x - current.x, control.y - current.y) + hypot(end.x - control.x, end.y - control.y)
        let steps = max(2, min(48, Int(length / 2.0)))
        for step in 1 ... steps {
            let t = CGFloat(step) / CGFloat(steps)
            let x = (1 - t) * (1 - t) * current.x + 2 * (1 - t) * t * control.x + t * t * end.x
            let y = (1 - t) * (1 - t) * current.y + 2 * (1 - t) * t * control.y + t * t * end.y
            result.append(CGPoint(x: x, y: y))
        }
        current = end
    }
    result.append(points[points.count - 1])
    return result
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
    let dense = editImageCanvasDensePoints(points)
    guard dense.count > 4, let last = dense.last else {
        return nil
    }
    let longSide = max(canvasSize.width, canvasSize.height)
    let arrowLength = max(max(10.0, longSide * 0.02), lineWidth * 3.0)
    var origin: CGPoint?
    for point in dense.reversed().prefix(200) {
        if hypot(point.x - last.x, point.y - last.y) > arrowLength * 0.5 {
            origin = point
            break
        }
    }
    guard let origin = origin else {
        return nil
    }
    let angle = atan2(last.y - origin.y, last.x - origin.x) + .pi
    let path = CGMutablePath()
    path.move(to: CGPoint(x: last.x + arrowLength * cos(angle - 0.45), y: last.y + arrowLength * sin(angle - 0.45)))
    path.addLine(to: last)
    path.addLine(to: CGPoint(x: last.x + arrowLength * cos(angle + 0.45), y: last.y + arrowLength * sin(angle + 0.45)))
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
    let step = max(1.0, lineWidth / 16.0)
    let alpha = min(1.0, color.alpha / max(1.0, lineWidth / step) * 5.5)
    let rect = CGRect(x: -lineWidth / 2.0, y: -lineWidth / 2.0, width: lineWidth, height: lineWidth)
    context.setAlpha(alpha)
    var last: CGPoint?
    for sample in editImageCanvasDensePoints(points) {
        if let last, hypot(sample.x - last.x, sample.y - last.y) < step {
            continue
        }
        last = sample
        context.saveGState()
        context.translateBy(x: sample.x, y: sample.y)
        context.rotate(by: -0.55)
        context.draw(tinted, in: rect)
        context.restoreGState()
    }
}

private func drawNeon(_ points: [CGPoint], lineWidth: CGFloat, color: EditImageCanvasColor, imageSize: CGSize, context: CGContext) {
    let minDimension = min(imageSize.width, imageSize.height)
    let strokeWidth = minDimension * 0.008
    let shadowRadius = minDimension * 0.02
    let corePath = strokeShape(points, lineWidth: lineWidth)
    let glowPath = strokeShape(points, lineWidth: lineWidth * 2.0)
    var glowColor = color.withAlpha(1.0)
    var fillColor = EditImageCanvasColor.white
    if glowColor.lightness < 0.01 {
        fillColor = glowColor
        glowColor = EditImageCanvasColor(rgb: 0x440881)
    }
    let shift = max(imageSize.width, imageSize.height) * 2.0 + 1000.0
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

func applyPaints(_ touches: [EditImageDrawTouch], for context: CGContext, imageSize: NSSize, blurImage: CGImage?) {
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

func applyPaint(_ touch: EditImageDrawTouch, for context: CGContext, imageSize: NSSize, blurImage: CGImage?) {
    let multiplier = NSMakePoint(imageSize.width / max(1, touch.canvasSize.width), imageSize.height / max(1, touch.canvasSize.height))
    let lineWidth = touch.width * ((multiplier.x + multiplier.y) / 2.0)
    let points = touch.lines.map { NSMakePoint($0.x * multiplier.x, $0.y * multiplier.y) }
    let rect = NSMakeRect(0, 0, imageSize.width, imageSize.height)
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
        context.setFillColor(erasing ? NSColor.black.cgColor : color.cgColor)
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

private func pointAt(_ point: CGPoint, distance: CGFloat, angle: CGFloat) -> CGPoint {
    return CGPoint(x: distance * cos(angle) + point.x, y: distance * sin(angle) + point.y)
}

private func angleBetween(_ from: CGPoint, _ to: CGPoint) -> CGFloat {
    return atan2(to.y - from.y, to.x - from.x)
}

private func arrowPath(from point: CGPoint, controlPoint: CGPoint, width: CGFloat, height: CGFloat) -> CGPath {
    let angle = atan2(point.y - controlPoint.y, point.x - controlPoint.x)
    let angleAdjustment = atan2(width, -height)
    let distance = hypot(width, height)
    let path = CGMutablePath()
    path.move(to: point)
    path.addLine(to: pointAt(point, distance: distance, angle: angle - angleAdjustment))
    path.addLine(to: pointAt(point, distance: distance, angle: angle + angleAdjustment))
    path.closeSubpath()
    return path
}

func editImageCanvasVectorPath(_ vector: EditImageCanvasEntity.Vector, referenceSize: CGSize) -> CGPath {
    let lineWidth = EditImageCanvasMetrics.entityLineWidth(vector.lineWidth, referenceSize: referenceSize)
    let arrowSize: CGSize? = vector.type == .line ? nil : CGSize(width: lineWidth * 1.5, height: lineWidth * 3.0)
    let twoSided = vector.type == .twoSidedArrow
    let start = vector.start
    let end = vector.end
    let mid = editImageCanvasVectorMidPoint(start: start, end: end, mid: vector.mid)

    let halfStartPlusMid = CGPoint(x: (start.x + 2 * mid.x) / 2, y: (start.y + 2 * mid.y) / 2)
    let outgoing = CGPoint(x: (8 * mid.x + end.x - 2 * halfStartPlusMid.x) / 6, y: (8 * mid.y + end.y - 2 * halfStartPlusMid.y) / 6)
    let incoming = CGPoint(x: 2 * mid.x - outgoing.x, y: 2 * mid.y - outgoing.y)
    let startControl = CGPoint(x: halfStartPlusMid.x - 0.5 * outgoing.x, y: halfStartPlusMid.y - 0.5 * outgoing.y)
    let endControl = CGPoint(x: 0.5 * (end.x + outgoing.x), y: 0.5 * (end.y + outgoing.y))

    let linePath = CGMutablePath()
    var lineStart = start
    if let arrowSize = arrowSize, twoSided {
        lineStart = pointAt(start, distance: -arrowSize.height * 0.5, angle: angleBetween(startControl, start))
    }
    linePath.move(to: lineStart)
    linePath.addCurve(to: mid, control1: startControl, control2: incoming)
    var lineEnd = end
    if let arrowSize = arrowSize {
        lineEnd = pointAt(end, distance: -arrowSize.height * 0.5, angle: angleBetween(outgoing, end))
    }
    linePath.addCurve(to: lineEnd, control1: outgoing, control2: endControl)

    let path = CGMutablePath()
    path.addPath(linePath.copy(strokingWithWidth: lineWidth, lineCap: .square, lineJoin: .round, miterLimit: 0))
    if let arrowSize = arrowSize {
        path.addPath(arrowPath(from: end, controlPoint: outgoing, width: arrowSize.width, height: arrowSize.height))
        if twoSided {
            path.addPath(arrowPath(from: start, controlPoint: startControl, width: arrowSize.width, height: arrowSize.height))
        }
    }
    return path
}

final class EditImageCanvasTextLayout {
    let text: EditImageCanvasEntity.Text
    let referenceSize: CGSize
    let boxSize: CGSize
    let metrics: LoomRecord
    let color: NSColor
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
        color = ["white": EditImageCanvasColor.white.nsColor, "black": EditImageCanvasColor.black.nsColor][metrics.layoutName("color")] ?? text.color.nsColor
        let font = text.font.font(size: metrics.dimension("size"))

        let string = text.string.isEmpty ? " " : text.string
        let content = LoomCoreTextBackend.Label(string, font: font, color: color, alignment: text.alignment.nsAlignment)
        let native = LoomTextKitParagraph(content, width: max(1, text.width), padding: metrics.dimension("padding"))
        let boxWidth = planner.evaluate("measure", [.double(native.size.width), .double(unit)]).dimension("width")
        native.container.size.width = boxWidth
        let boxHeight = planner.evaluate("fit", [.double(native.size.height), .double(font.ascender), .double(font.descender)]).dimension("height")
        self.boxSize = NSMakeSize(boxWidth, boxHeight)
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

func applyEntities(_ entities: [EditImageCanvasEntity], for context: CGContext, size: NSSize) {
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
    return editImageCanvasGenerateImage(CGSize(width: size.width * scale, height: size.height * scale), colorSpace: deviceColorSpace, flipped: true) { pixels, context in
        context.translateBy(x: pixels.width / 2, y: pixels.height / 2)
        context.scaleBy(x: scale * zoom, y: scale * zoom)
        let referenceSize = entity.referenceSize
        func drawBadge(_ plan: EditImageCanvasBadgePlan, _ appearance: EditImageCanvasBadgeAppearance, icon: CGImage?) {
            let ink = plan.ink(appearance, icon: icon)
            context.scaleBy(x: plan.unit, y: plan.unit)
            context.translateBy(x: -ink.size.width / 2, y: -ink.size.height / 2)
            ink.draw(in: context, dirtyRect: CGRect(origin: .zero, size: ink.size), flipped: true)
        }
        switch entity.content {
        case let .text(text):
            let layout = cache.layout(for: entity.id, text: text, referenceSize: referenceSize)
            layout.draw(in: context, origin: CGPoint(x: -layout.boxSize.width / 2, y: -layout.boxSize.height / 2))
        case let .link(link):
            link.draw(in: context, referenceSize: referenceSize)
        case let .location(location):
            drawBadge(location.layout(referenceSize: referenceSize), location, icon: location.flag == nil ? editCanvasImage("Icon_EditImageLocation")?._cgImage : nil)
        case let .weather(weather):
            drawBadge(weather.layout(referenceSize: referenceSize), weather, icon: frame ?? weather.artwork?.image)
        case .sticker, .reaction, .shape, .bubble, .vector:
            break
        }
    }
}

public func editImageCanvasEmojiImage(_ emoji: String) -> CGImage? {
    LoomArtwork.image("imagecanvas.emoji", bundle: .module, state: ["emoji": .string(emoji)], scale: 1, space: deviceColorSpace)
}
