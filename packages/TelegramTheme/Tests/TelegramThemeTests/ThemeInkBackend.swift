#if !os(macOS)
import Foundation
import LoomApp; import LoomCore; import LoomGeometry; import LoomUI
@testable import TelegramTheme

final class ThemeInkBackend: LoomInkBackend {
    private let lock = NSLock()
    private var drawn: [LoomInkScene] = []
    var scenes: [LoomInkScene] { lock.withLock { drawn } }
    private let drawsLabels: Bool
    private let lopsidedPictures: Bool
    private let tracesPictures: Bool

    init(drawsLabels: Bool = false, lopsidedPictures: Bool = false, tracesPictures: Bool = false) {
        (self.drawsLabels, self.lopsidedPictures, self.tracesPictures) = (drawsLabels, lopsidedPictures, tracesPictures)
    }

    func image(of picture: LoomVectorPicture) -> LoomPixelImage? {
        if tracesPictures { return traced(picture) }
        var drawing = LoomPictureDrawing(size: picture.size, scale: picture.scale)
        var covered = drawing.bounds
        if lopsidedPictures { covered.size.width /= 2 }
        drawing.fill(covered, picture.tint ?? .white)
        return drawing.image()
    }
    func draw(_ scene: LoomInkScene, in context: LoomDrawingContext, dirtyRect: CGRect) -> Bool { false }

    private func traced(_ picture: LoomVectorPicture) -> LoomPixelImage? {
        let content = picture.vector.content, box = content.viewBox.map { CGFloat($0) }
        let x = picture.size.width / box[2], y = picture.size.height / box[3]
        let width = Int((picture.size.width * picture.scale).rounded()), height = Int((picture.size.height * picture.scale).rounded())
        var coverage = [Double](repeating: 0, count: width * height)
        var groups: [(end: Int, transform: CGAffineTransform, opacity: Float, clip: Int32)] = []
        func mask(_ node: VectorNode, _ transform: CGAffineTransform, _ paint: String) -> [Double]? {
            var path = "", point = Int(node.pointStart)
            for verb in content.verbs[Int(node.verbStart) ..< Int(node.verbStart + node.verbCount)] {
                path += ["M", "L", "Q", "C", "Z"][Int(verb)]
                for _ in 0 ..< (VectorVerb(rawValue: verb)?.pointCount ?? 0) {
                    path += "\(content.points[point]) \(content.points[point + 1]) "
                    point += 2
                }
            }
            let svg = "<path transform=\"matrix(\(transform.a) \(transform.b) \(transform.c) \(transform.d) \(transform.tx) \(transform.ty))\" d=\"\(path)\" \(paint)/>"
            guard let mask = ThemeShapeMasks.shared.mask(svg, size: picture.size, scale: picture.scale), mask.width == width, mask.height == height else { return nil }
            return (0 ..< width * height).map { Double(mask.pixels[$0 / width * mask.bytesPerRow + $0 % width * 4 + 3]) / 255 }
        }
        for (index, node) in content.nodes.enumerated() {
            while let last = groups.last, last.end <= index { groups.removeLast() }
            let parent = groups.last
            let transform = content.transform(node.transform).concatenating(parent?.transform ?? CGAffineTransform(a: x, b: 0, c: 0, d: y, tx: -box[0] * x, ty: -box[1] * y))
            let opacity = node.opacity * (parent?.opacity ?? 1), clip = node.clip >= 0 ? node.clip : parent?.clip ?? -1
            if node.group {
                groups.append((Int(node.end), transform, opacity, clip))
                continue
            }
            let fill = node.fill.isNone ? "fill=\"none\"" : "fill=\"#000\" fill-opacity=\"\(node.fillOpacity)\" fill-rule=\"\(node.evenOdd ? "evenodd" : "nonzero")\""
            let stroke = node.stroke.isNone ? "" : "stroke=\"#000\" stroke-opacity=\"\(node.strokeOpacity)\" stroke-width=\"\(node.strokeWidth)\""
            guard var shape = mask(node, transform, fill + " " + stroke) else { continue }
            if clip >= 0 {
                let area = content.clips[Int(clip)]
                var inside = [Double](repeating: 0, count: width * height)
                for part in content.clipNodes[Int(area.start) ..< Int(area.end)] {
                    let place = content.transform(part.transform).concatenating(content.transform(area.transform)).concatenating(transform)
                    if let next = mask(part, place, "fill=\"#000\"") { inside = zip(inside, next).map { max($0, $1) } }
                }
                shape = zip(shape, inside).map { $0 * $1 }
            }
            coverage = zip(coverage, shape).map { $0 + $1 * Double(opacity) * (1 - $0) }
        }
        let tint = picture.tint ?? .black
        let color = [tint.blue, tint.green, tint.red, 1].map { Double($0 * tint.alpha) }
        let pixels = coverage.flatMap { part in color.map { UInt8(($0 * part * 255).rounded()) } }
        return LoomPixelImage(width: width, height: height, bytesPerRow: width * 4, pixels: pixels)
    }

    func image(of scene: LoomInkScene, width: Int, height: Int, space: LoomColorSpace?, over previous: LoomPixelImage?) -> LoomPixelImage? {
        lock.withLock { drawn.append(scene) }
        var canvas = Canvas(size: scene.frame.size, scale: CGFloat(width) / scene.frame.width, width: width, height: height, theme: scene.theme)
        canvas.drawsLabels = drawsLabels
        canvas.draw(scene.root, origin: .zero, placement: Placement())
        return LoomPixelImage(width: width, height: height, bytesPerRow: width * 4, pixels: canvas.pixels.flatMap { pixel in
            (0 ..< 4).map { channel -> UInt8 in UInt8(max(0, min(255, (pixel[channel] * 255).rounded()))) }
        })
    }

    private struct Placement {
        var direction: CGFloat = 1
        var shift: CGFloat = 0

        func flipped(about middle: CGFloat) -> Placement { Placement(direction: -direction, shift: shift + 2 * middle * direction) }
    }

    private struct Canvas {
        let size: CGSize
        let scale: CGFloat
        let width: Int
        let height: Int
        let theme: LoomTheme
        var pixels: [SIMD4<Double>]
        var drawsLabels = false

        init(size: CGSize, scale: CGFloat, width: Int, height: Int, theme: LoomTheme) {
            (self.size, self.scale, self.width, self.height, self.theme) = (size, scale, width, height, theme)
            pixels = Array(repeating: .zero, count: width * height)
        }

        mutating func draw(_ element: Element, origin: CGPoint, placement: Placement) {
            let style = element.style
            guard !style.hidden else { return }
            guard !element.kind.isTransparent else { return element.children.forEach { draw($0, origin: origin, placement: placement) } }
            let frame = element.frame.offsetBy(dx: origin.x + style.offsetX, dy: origin.y + style.offsetY)
            let placement = style.scaleX < 0 ? placement.flipped(about: frame.midX) : placement
            if element.kind == .image {
                drawPicture(style, in: frame)
            } else if element.kind == .text && drawsLabels {
                drawLabel(style, in: frame)
            } else {
                drawShape(element, in: frame, placement: placement)
            }
            element.children.forEach { draw($0, origin: frame.origin, placement: placement) }
        }

        private mutating func drawShape(_ element: Element, in frame: CGRect, placement: Placement) {
            let style = element.style, isShape = [.rect, .circle].contains(element.kind) || !style.pathData.isEmpty
            let colors: [LoomColor]
            if case let .record(gradient) = style.gradient, case let .list(stops)? = gradient["colors"] {
                colors = stops.compactMap { theme.colorOrNil(ColorRef($0)) }
            } else {
                colors = theme.colorOrNil(style.background ?? (isShape ? style.foreground : nil)).map { [$0] } ?? []
            }
            guard !colors.isEmpty, let mask = coverage(outline(element, frame), placement) else { return }
            for index in pixels.indices where mask[index] > 0 {
                let part = max(0, min(1, place(index, in: frame).y)) * Double(colors.count - 1)
                let first = min(Int(part), colors.count - 1), last = min(first + 1, colors.count - 1), blend = part - Double(first)
                let color: SIMD4<Double> = premultiplied(colors[first]) * (1 - blend) + premultiplied(colors[last]) * blend
                let source = color * mask[index]
                pixels[index] *= 1 - source.w
                if style.blend != "destinationOut" { pixels[index] += source }
            }
        }

        private mutating func drawLabel(_ style: ElementStyle, in frame: CGRect) {
            guard !style.text.isEmpty, let color = theme.colorOrNil(style.foreground) else { return }
            let shade = Double(style.text.unicodeScalars.reduce(UInt32(0)) { $0 &* 31 &+ $1.value } % 128 + 128) / 255
            let source = premultiplied(color) * shade
            for index in pixels.indices {
                let (x, y) = place(index, in: frame)
                guard (0 ..< 1).contains(x), (0 ..< 1).contains(y) else { continue }
                pixels[index] *= 1 - source.w
                pixels[index] += source
            }
        }

        private mutating func drawPicture(_ style: ElementStyle, in frame: CGRect) {
            guard let picture = theme.images?(style.image) else { return }
            let size = CGSize(width: picture.width, height: picture.height)
            let frame = LoomImagePlacement(style.contentMode) == .fit || style.fit ? LoomImagePlacement.fit.rect(of: size, in: frame) : frame
            let tint = theme.colorOrNil(style.tint).map(premultiplied)
            for index in pixels.indices {
                let (x, y) = place(index, in: frame)
                guard (0 ..< 1).contains(x), (0 ..< 1).contains(y) else { continue }
                let start = Int(y * Double(picture.height)) * picture.bytesPerRow + Int(x * Double(picture.width)) * 4
                var source = SIMD4<Double>.zero
                for channel in 0 ..< 4 { source[channel] = Double(picture.pixels[start + channel]) / 255 }
                if let tint { source = tint * source.w }
                pixels[index] *= 1 - source.w
                pixels[index] += source
            }
        }

        private func place(_ index: Int, in frame: CGRect) -> (x: Double, y: Double) {
            let x = (Double(index % width) + 0.5) / Double(scale), y = (Double(index / width) + 0.5) / Double(scale)
            return ((x - Double(frame.minX)) / Double(frame.width), (y - Double(frame.minY)) / Double(frame.height))
        }

        private func premultiplied(_ color: LoomColor) -> SIMD4<Double> {
            SIMD4(Double(color.blue * color.alpha), Double(color.green * color.alpha), Double(color.red * color.alpha), Double(color.alpha))
        }

        private func outline(_ element: Element, _ frame: CGRect) -> String {
            let style = element.style, start = "<g transform=\"translate(\(frame.minX) \(frame.minY))\"><path d=\"", end = "\"/></g>"
            if case let .record(mask) = style.mask, let path = mask["path"]?.asString { return start + path + end }
            if !style.pathData.isEmpty { return start + style.pathData + end }
            if element.kind == .circle {
                return "<ellipse cx=\"\(frame.midX)\" cy=\"\(frame.midY)\" rx=\"\(frame.width / 2)\" ry=\"\(frame.height / 2)\"/>"
            }
            let limit = min(frame.width, frame.height) / 2, corners = LoomCornerGeometry(style.corners, fallback: style.cornerRadius)
            let (a, b, c, d) = (min(limit, corners?.topLeading ?? style.cornerRadius), min(limit, corners?.topTrailing ?? style.cornerRadius),
                                min(limit, corners?.bottomTrailing ?? style.cornerRadius), min(limit, corners?.bottomLeading ?? style.cornerRadius))
            func arc(_ radius: CGFloat, _ x: CGFloat, _ y: CGFloat) -> String { radius > 0 ? "A\(radius) \(radius) 0 0 1 \(x) \(y)" : "L\(x) \(y)" }
            return "<path d=\"M\(frame.minX + a) \(frame.minY)L\(frame.maxX - b) \(frame.minY)" + arc(b, frame.maxX, frame.minY + b)
                + "L\(frame.maxX) \(frame.maxY - c)" + arc(c, frame.maxX - c, frame.maxY) + "L\(frame.minX + d) \(frame.maxY)"
                + arc(d, frame.minX, frame.maxY - d) + "L\(frame.minX) \(frame.minY + a)" + arc(a, frame.minX + a, frame.minY) + "Z\"/>"
        }

        private func coverage(_ outline: String, _ placement: Placement) -> [Double]? {
            let svg = placement.direction == 1 && placement.shift == 0 ? outline : "<g transform=\"matrix(\(placement.direction) 0 0 1 \(placement.shift) 0)\">\(outline)</g>"
            guard let mask = ThemeShapeMasks.shared.mask(svg, size: size, scale: scale), mask.width == width, mask.height == height else { return nil }
            return pixels.indices.map { Double(mask.pixels[$0 / width * mask.bytesPerRow + $0 % width * 4 + 3]) / 255 }
        }
    }
}

extension LoomPixelImage {
    func argb(_ x: Int, _ y: Int, scale: Int = 1) -> UInt32 {
        let start = y * scale * bytesPerRow + x * scale * 4, alpha = UInt32(pixels[start + 3])
        guard alpha > 0 else { return 0 }
        func channel(_ index: Int) -> UInt32 { min(255, (UInt32(pixels[start + index]) * 255 + alpha / 2) / alpha) }
        return alpha << 24 | channel(2) << 16 | channel(1) << 8 | channel(0)
    }

    func alpha(_ x: Int, _ y: Int, scale: Int = 1) -> CGFloat { CGFloat(argb(x, y, scale: scale) >> 24) / 255 }
}
#endif
