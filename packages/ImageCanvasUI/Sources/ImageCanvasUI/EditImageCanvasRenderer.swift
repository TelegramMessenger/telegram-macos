import CanvasMetrics
import Cocoa
import Colors; import FoundationUtils
import LoomCore
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramTheme

extension EditImageCanvasEntity.TextAlignment {
    private static let nativeAlignments: [NSTextAlignment] = [.left, .center, .right]
    var nsAlignment: NSTextAlignment { Self.nativeAlignments[rawValue] }
}

func editImageCanvasBlurredImage(_ image: LoomPixelImage) -> LoomPixelImage? {
    let pictures = Platform.current.pictures, source = PlatformImage(image), fitted = image.size.fitted(CGSize(width: 256, height: 256))
    let bounds = CGRect(x: 0, y: 0, width: max(1, floor(fitted.width)), height: max(1, floor(fitted.height)))
    let small = image.bitmapInfo.contains(.floatComponents) ? source : source.resized(width: Int(bounds.width), height: Int(bounds.height)) ?? source
    let backdrop = pictures.color(PlatformColor(red: 0, green: 0, blue: 0)).cropped(to: bounds)
    let picture = pictures.picture(small).resized(to: bounds.size).composited(over: backdrop).applying(.blur(sigma: 8))
    return pictures.renderer(matching: source, blendsInLinearLight: true).image(picture, in: bounds)?.cgImage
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

func editImageCanvasArrowHead(points: [CGPoint], lineWidth: CGFloat, canvasSize: CGSize) -> [CGPoint]? {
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
    return [CGPoint(x: last.x + arrowLength * cos(angle - 0.45), y: last.y + arrowLength * sin(angle - 0.45)), last,
            CGPoint(x: last.x + arrowLength * cos(angle + 0.45), y: last.y + arrowLength * sin(angle + 0.45))]
}

enum EditImageCanvasPaint {
    enum Part: String { case all, ink, blur, glow }
    private static let brush = editCanvasImage("Icon_EditImageMarkerBrush")?.cgImage
    private static let document = LoomArtwork.document("imagecanvas.paint", bundle: .module)
    private static let idle = Atomic<[LoomContextInk]>(value: [])

    static func image(_ touches: [EditImageDrawTouch], size: CGSize, scale: CGFloat, blur: LoomPixelImage?, part: Part = .all,
                      space: LoomColorSpace = deviceColorSpace, over previous: LoomPixelImage? = nil) -> LoomPixelImage? {
        guard size.width > 0, size.height > 0 else { return nil }
        var images = blur.map { ["blur": $0] } ?? [:]
        let marks = touches.flatMap { marks(of: $0, size: size, images: &images) }
        var result = previous
        for start in stride(from: 0, to: max(1, marks.count), by: 32) {
            result = render(Array(marks[start ..< min(marks.count, start + 32)]), size: size, scale: min(scale, 4095 / sqrt(size.width * size.height)), part: part, images: images, space: space, over: result)
            if result == nil { return nil }
        }
        return result
    }

    private static func render(_ marks: [Value], size: CGSize, scale: CGFloat, part: Part, images: [String: LoomPixelImage], space: LoomColorSpace, over previous: LoomPixelImage? = nil) -> LoomPixelImage? {
        var known: LoomContextInk?
        _ = idle.modify { known = $0.last; return Array($0.dropLast()) }
        guard let ink = known ?? document.map({ LoomContextInk(document: $0, trust: .app) }) else { return nil }
        ink.prepare(state: ["width": .double(size.width), "height": .double(size.height), "part": .string(part.rawValue), "touches": .list(marks)], size: size, theme: .light, images: images)
        defer {
            if !images.isEmpty { ink.prepare(state: ["touches": .list([])], size: size, theme: .light) }
            _ = idle.modify { Array($0.prefix(1)) + [ink] }
        }
        return ink.renderedImage(scale: scale, colorSpace: space, over: previous)
    }

    private static func marks(of touch: EditImageDrawTouch, size: CGSize, images: inout [String: LoomPixelImage]) -> [Value] {
        let fills = [.fill, .eraseAll, .blurAll].contains(touch.action), blurs = touch.action == .blur || touch.action == .blurAll
        guard fills || !touch.lines.isEmpty, !blurs || images["blur"] != nil else { return [] }
        let x = size.width / max(1, touch.canvasSize.width), y = size.height / max(1, touch.canvasSize.height)
        let weight = touch.width * (x + y) / 2, points = touch.lines.map { CGPoint(x: $0.x * x, y: $0.y * y) }, color = EditImageCanvasColor(touch.color)
        func list(_ points: [CGPoint]) -> Value { .list(points.map { [.double($0.x), .double($0.y)] }) }
        var mark: LoomRecord = ["action": .string(touch.action.rawValue), "ink": .string("#" + color.hexString), "alpha": .double(color.alpha),
            "lightness": .double(color.lightness), "weight": .double(weight), "points": list(points)]
        if touch.action == .drawArrow { mark["tip"] = editImageCanvasArrowHead(points: points, lineWidth: weight, canvasSize: size).map(list) }
        let name = "brush.\(images.count)"
        if touch.action == .neon {
            images[name] = render([.record(mark)], size: size, scale: min(1, 220 / min(size.width, size.height)), part: .glow, images: [:], space: LoomRasterSpace.sRGB)
            mark["brush"] = .string(name)
        }
        guard touch.action == .marker, let brush else { return [.record(mark)] }
        let step = max(1, weight / 16)
        images[name] = LoomImageTransform.tinted(brush, color: color.withAlpha(min(1, color.alpha / max(1, weight / step) * 5.5)).cgColor, space: LoomRasterSpace.sRGB)
        mark["brush"] = .string(name)
        var stamps: [CGPoint] = []
        for sample in editImageCanvasDensePoints(points) where stamps.last.map({ hypot(sample.x - $0.x, sample.y - $0.y) >= step }) ?? true { stamps.append(sample) }
        return stride(from: 0, to: stamps.count, by: 1024).map { start in
            mark["stamps"] = list(Array(stamps[start ..< min(stamps.count, start + 1024)]))
            return .record(mark)
        }
    }
}

private func editImageCanvasDistance(_ point: CGPoint, _ line: [CGPoint]) -> CGFloat {
    zip(line, line.dropFirst()).map { a, b in
        let dx = b.x - a.x, dy = b.y - a.y, length = dx * dx + dy * dy
        let t = length == 0 ? 0 : max(0, min(1, ((point.x - a.x) * dx + (point.y - a.y) * dy) / length))
        return hypot(point.x - a.x - dx * t, point.y - a.y - dy * t)
    }.min() ?? .infinity
}

extension EditImageCanvasEntity.Vector {
    func contains(_ point: CGPoint, tolerance: CGFloat, referenceSize: CGSize) -> Bool {
        let weight = EditImageCanvasMetrics.entityLineWidth(lineWidth, referenceSize: referenceSize)
        let mid = editImageCanvasVectorMidPoint(start: start, end: end, mid: mid), dx = (end.x - start.x) / 6, dy = (end.y - start.y) / 6
        func arc(_ from: CGPoint, _ side: CGFloat) -> [CGPoint] {
            let near = CGPoint(x: mid.x + dx * side, y: mid.y + dy * side), far = CGPoint(x: (from.x + near.x) / 2, y: (from.y + near.y) / 2)
            return (0 ... 24).map {
                let t = CGFloat($0) / 24, u = 1 - t, weights = [u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t]
                return zip(weights, [from, far, near, mid]).reduce(.zero) { CGPoint(x: $0.x + $1.0 * $1.1.x, y: $0.y + $1.0 * $1.1.y) }
            }
        }
        func head(_ tip: CGPoint, _ control: CGPoint) -> Bool {
            let length = max(0.00001, hypot(control.x - tip.x, control.y - tip.y)), x = (control.x - tip.x) / length, y = (control.y - tip.y) / length
            let along = (point.x - tip.x) * x + (point.y - tip.y) * y, across = abs((point.y - tip.y) * x - (point.x - tip.x) * y)
            let base = CGPoint(x: tip.x + 3 * weight * x, y: tip.y + 3 * weight * y), half = 1.5 * weight
            let corners = [tip, CGPoint(x: base.x - half * y, y: base.y + half * x), CGPoint(x: base.x + half * y, y: base.y - half * x), tip]
            return (0 ... 3 * weight).contains(along) && across <= along / 2 || editImageCanvasDistance(point, corners) <= tolerance
        }
        return editImageCanvasDistance(point, arc(start, -1)) <= weight / 2 + tolerance || editImageCanvasDistance(point, arc(end, 1)) <= weight / 2 + tolerance
            || (type != .line && head(end, CGPoint(x: mid.x + dx, y: mid.y + dy)))
            || (type == .twoSidedArrow && head(start, CGPoint(x: (start.x + mid.x - dx) / 2, y: (start.y + mid.y - dy) / 2)))
    }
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

    static func caption(_ text: EditImageCanvasEntity.Text, fragments: [Value], size: CGSize, unit: CGFloat, scale: CGFloat, pad: CGFloat = 0, spans: Value = .null, registry: LoomHostText? = nil) -> LoomLayerHost? {
        let id = "imagecanvas.caption"
        guard let document = LoomArtwork.document(id, bundle: .module) else { return nil }
        return LoomArtwork.host(id, document: document, state: [
            "width": .double(size.width), "height": .double(size.height), "unit": .double(unit), "pad": .double(pad),
            "style": .int(text.style.rawValue), "right": .bool(text.alignment == .right), "empty": .bool(text.string.isEmpty),
            "ink": .string("#" + text.color.hexString), "alpha": .double(text.color.alpha),
            "lightness": .double(text.color.lightness), "lines": .list(fragments), "spans": spans
        ], size: CGSize(width: size.width + 2 * pad, height: size.height + 2 * pad), scale: scale, hostTextRegistry: registry)
    }

    func image(scale: CGFloat) -> LoomPixelImage? {
        let unit = EditImageCanvasMetrics.unit(referenceSize)
        return Self.caption(text, fragments: fragments, size: boxSize, unit: unit, scale: scale, pad: 20 * unit, spans: spans, registry: registry)
            .flatMap { LoomLayerSnapshot.image(of: $0, space: deviceColorSpace) }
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

func editImageCanvasAsset(_ entity: EditImageCanvasEntity, cache: EditImageCanvasTextLayoutCache, frame: LoomPixelImage?, scale: CGFloat) -> LoomPixelImage? {
    if let reaction = entity.storyReaction { return reaction.icon.image }
    let reference = entity.referenceSize
    func badge(_ plan: EditImageCanvasBadgePlan, _ appearance: EditImageCanvasBadgeAppearance, icon: LoomPixelImage?) -> LoomPixelImage? {
        plan.image(appearance, icon: icon, scale: scale, colorSpace: deviceColorSpace)
    }
    switch entity.content {
    case let .sticker(sticker): return frame ?? sticker.image
    case let .link(link): return badge(link.layout(referenceSize: reference), link, icon: link.icon)
    case let .location(location):
        return badge(location.layout(referenceSize: reference), location, icon: location.flag == nil ? editCanvasImage("Icon_EditImageLocation")?.cgImage : nil)
    case let .weather(weather): return badge(weather.layout(referenceSize: reference), weather, icon: frame ?? weather.artwork?.image)
    case let .text(text): return cache.layout(for: entity.id, text: text, referenceSize: reference).image(scale: scale)
    case .reaction, .shape, .bubble, .vector: return nil
    }
}

public func editImageCanvasEmojiImage(_ emoji: String) -> LoomPixelImage? {
    LoomArtwork.image("imagecanvas.emoji", bundle: .module, state: ["emoji": .string(emoji)], scale: 1, space: deviceColorSpace)
}
