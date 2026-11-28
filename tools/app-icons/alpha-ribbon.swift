import AppKit
import CoreText

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let sourceSet = root.appendingPathComponent("Telegram-Mac/Assets.xcassets/AppIcon.appiconset")
let alphaSet = root.appendingPathComponent("Telegram-Mac/Assets.xcassets/AppIconAlpha.appiconset")
let teleharnessLayer = root.appendingPathComponent("tools/agent-harness/App/Teleharness.icon/Assets/AlphaRibbon.svg")

let label = "ALPHA"
let ribbonTop = CGColor(srgbRed: 1.0, green: 0.553, blue: 0.247, alpha: 1)
let ribbonBottom = CGColor(srgbRed: 0.925, green: 0.271, blue: 0.188, alpha: 1)
let ribbonEdge = CGColor(srgbRed: 0.659, green: 0.153, blue: 0.098, alpha: 1)

struct Ribbon {
    var distance: CGFloat
    var width: CGFloat
    var showsLabel: Bool

    static func forPixels(_ pixels: Int) -> Ribbon {
        switch pixels {
        case ...16: return Ribbon(distance: 0.27, width: 0.26, showsLabel: false)
        case ...32: return Ribbon(distance: 0.28, width: 0.22, showsLabel: false)
        case ...64: return Ribbon(distance: 0.29, width: 0.19, showsLabel: true)
        case ...128: return Ribbon(distance: 0.29, width: 0.17, showsLabel: true)
        default: return Ribbon(distance: 0.29, width: 0.155, showsLabel: true)
        }
    }
}

func labelFont(size: CGFloat) -> CTFont {
    let base = NSFont.systemFont(ofSize: size, weight: .heavy)
    let rounded = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? base
    return rounded as CTFont
}

func labelLine(fontSize: CGFloat) -> CTLine {
    let attributes: [NSAttributedString.Key: Any] = [
        .font: labelFont(size: fontSize),
        .kern: fontSize * 0.14,
        .foregroundColor: CGColor(gray: 1, alpha: 1)
    ]
    return CTLineCreateWithAttributedString(NSAttributedString(string: label, attributes: attributes))
}

func labelMetrics(box: CGFloat, ribbon: Ribbon) -> (fontSize: CGFloat, width: CGFloat, capHeight: CGFloat) {
    let band = ribbon.width * box
    let probe: CGFloat = 100
    let probeFont = labelFont(size: probe)
    let capRatio = CTFontGetCapHeight(probeFont) / probe
    var fontSize = band * 0.5 / capRatio
    let chord = 2 * (ribbon.distance * box - band * 0.25) * 0.78
    let probeWidth = CGFloat(CTLineGetTypographicBounds(labelLine(fontSize: probe), nil, nil, nil)) - probe * 0.14
    fontSize = min(fontSize, chord / probeWidth * probe)
    let width = CGFloat(CTLineGetTypographicBounds(labelLine(fontSize: fontSize), nil, nil, nil)) - fontSize * 0.14
    return (fontSize, width, CTFontGetCapHeight(labelFont(size: fontSize)))
}

func drawRibbon(in context: CGContext, box: CGRect, ribbon: Ribbon, pixels: Int) {
    let side = box.width
    let d = ribbon.distance * side
    let band = ribbon.width * side
    let center = CGPoint(x: box.maxX - d / sqrt(2), y: box.maxY - d / sqrt(2))
    let edge = max(0.6, side * 0.0035)

    context.saveGState()
    context.translateBy(x: center.x, y: center.y)
    context.rotate(by: -.pi / 4)
    let length = side * 2
    let rect = CGRect(x: -length / 2, y: -band / 2, width: length, height: band)

    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -side * 0.006), blur: max(1, side * 0.02), color: CGColor(gray: 0, alpha: 0.28))
    context.setFillColor(ribbonBottom)
    context.fill(rect)
    context.restoreGState()

    context.saveGState()
    context.clip(to: rect)
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [ribbonBottom, ribbonTop] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: rect.minY), end: CGPoint(x: 0, y: rect.maxY), options: [])
    context.restoreGState()

    if pixels >= 64 {
        context.setFillColor(CGColor(gray: 1, alpha: 0.28))
        context.fill(CGRect(x: rect.minX, y: rect.maxY - edge * 2, width: rect.width, height: edge))
    }
    context.setFillColor(ribbonEdge)
    context.fill(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: edge))
    context.fill(CGRect(x: rect.minX, y: rect.maxY - edge, width: rect.width, height: edge))

    if ribbon.showsLabel {
        let metrics = labelMetrics(box: side, ribbon: ribbon)
        let line = labelLine(fontSize: metrics.fontSize)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -max(0.5, side * 0.002)), blur: max(0.5, side * 0.004), color: CGColor(srgbRed: 0.5, green: 0.1, blue: 0.05, alpha: 0.55))
        context.textPosition = CGPoint(x: -metrics.width / 2, y: -metrics.capHeight / 2)
        CTLineDraw(line, context)
        context.restoreGState()
    }
    context.restoreGState()
}

func squircleMask(from image: CGImage) -> CGImage {
    let w = image.width, h = image.height
    let gray = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    gray.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    let pixels = gray.data!.assumingMemoryBound(to: UInt8.self)
    let mask = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
    let out = mask.data!.assumingMemoryBound(to: UInt8.self)
    for y in 0..<h {
        for x in 0..<w {
            let alpha = CGFloat(pixels[(y * w + x) * 4 + 3]) / 255
            let value = min(1, max(0, (alpha - 0.45) / 0.5))
            out[y * w + x] = UInt8((value * 255).rounded())
        }
    }
    return mask.makeImage()!
}

func squircleBox(in image: CGImage) -> CGRect {
    let w = image.width, h = image.height
    let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    let pixels = context.data!.assumingMemoryBound(to: UInt8.self)
    let row = h / 2
    var minX = w, maxX = 0
    for x in 0..<w where pixels[(row * w + x) * 4 + 3] > 200 {
        minX = min(minX, x)
        maxX = max(maxX, x + 1)
    }
    let column = w / 2
    var minY = h, maxY = 0
    for y in 0..<h where pixels[(y * w + column) * 4 + 3] > 200 {
        minY = min(minY, y)
        maxY = max(maxY, y + 1)
    }
    return CGRect(x: CGFloat(minX), y: CGFloat(h - maxY), width: CGFloat(maxX - minX), height: CGFloat(maxY - minY))
}

func loadImage(_ url: URL) -> CGImage {
    let source = CGImageSourceCreateWithURL(url as CFURL, nil)!
    return CGImageSourceCreateImageAtIndex(source, 0, nil)!
}

func writePNG(_ image: CGImage, to url: URL) {
    let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    precondition(CGImageDestinationFinalize(destination))
}

func ribboned(_ image: CGImage, referenceBox: CGRect) -> CGImage {
    let w = image.width, h = image.height
    let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.interpolationQuality = .high
    let bounds = CGRect(x: 0, y: 0, width: w, height: h)
    context.draw(image, in: bounds)
    context.saveGState()
    context.clip(to: bounds, mask: squircleMask(from: image))
    let scale = CGFloat(w) / 1024
    let box = CGRect(x: referenceBox.minX * scale, y: referenceBox.minY * scale, width: referenceBox.width * scale, height: referenceBox.height * scale)
    drawRibbon(in: context, box: box, ribbon: Ribbon.forPixels(w), pixels: w)
    context.restoreGState()
    return context.makeImage()!
}

func svgPath(_ path: CGPath) -> String {
    var parts: [String] = []
    func f(_ p: CGPoint) -> String { String(format: "%.2f %.2f", p.x, p.y) }
    path.applyWithBlock { element in
        let points = element.pointee.points
        switch element.pointee.type {
        case .moveToPoint: parts.append("M" + f(points[0]))
        case .addLineToPoint: parts.append("L" + f(points[0]))
        case .addQuadCurveToPoint: parts.append("Q" + f(points[0]) + " " + f(points[1]))
        case .addCurveToPoint: parts.append("C" + f(points[0]) + " " + f(points[1]) + " " + f(points[2]))
        case .closeSubpath: parts.append("Z")
        @unknown default: break
        }
    }
    return parts.joined()
}

func labelPath(box: CGFloat, ribbon: Ribbon) -> CGPath {
    let metrics = labelMetrics(box: box, ribbon: ribbon)
    let line = labelLine(fontSize: metrics.fontSize)
    let path = CGMutablePath()
    let runs = CTLineGetGlyphRuns(line) as! [CTRun]
    for run in runs {
        let count = CTRunGetGlyphCount(run)
        let attributes = CTRunGetAttributes(run) as! [CFString: Any]
        let font = attributes[kCTFontAttributeName] as! CTFont
        var glyphs = [CGGlyph](repeating: 0, count: count)
        var positions = [CGPoint](repeating: .zero, count: count)
        CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
        CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
        for index in 0..<count {
            guard let glyph = CTFontCreatePathForGlyph(font, glyphs[index], nil) else { continue }
            let transform = CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: positions[index].x - metrics.width / 2, y: -metrics.capHeight / 2)
            path.addPath(glyph, transform: transform)
        }
    }
    return path
}

func teleharnessSVG() -> String {
    let side: CGFloat = 1024
    let ribbon = Ribbon(distance: 0.25, width: 0.145, showsLabel: true)
    let d = ribbon.distance * side
    let band = ribbon.width * side
    let cx = side - d / sqrt(2)
    let cy = d / sqrt(2)
    let edge = side * 0.0035
    let length = side * 2
    func hex(_ c: CGColor) -> String {
        let p = c.components!
        return String(format: "#%02X%02X%02X", Int((p[0] * 255).rounded()), Int((p[1] * 255).rounded()), Int((p[2] * 255).rounded()))
    }
    let half = band / 2
    return """
    <svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
    <defs>
    <linearGradient id="band" x1="0" y1="\(-half)" x2="0" y2="\(half)" gradientUnits="userSpaceOnUse">
    <stop offset="0" stop-color="\(hex(ribbonTop))"/>
    <stop offset="1" stop-color="\(hex(ribbonBottom))"/>
    </linearGradient>
    </defs>
    <g transform="translate(\(String(format: "%.2f %.2f", cx, cy))) rotate(45)">
    <rect x="\(-length / 2)" y="\(-half)" width="\(length)" height="\(band)" fill="url(#band)"/>
    <rect x="\(-length / 2)" y="\(-half + edge * 2)" width="\(length)" height="\(edge)" fill="#FFFFFF" fill-opacity="0.28"/>
    <rect x="\(-length / 2)" y="\(-half)" width="\(length)" height="\(edge)" fill="\(hex(ribbonEdge))"/>
    <rect x="\(-length / 2)" y="\(half - edge)" width="\(length)" height="\(edge)" fill="\(hex(ribbonEdge))"/>
    <path d="\(svgPath(labelPath(box: side, ribbon: ribbon)))" fill="#FFFFFF"/>
    </g>
    </svg>

    """
}

let reference = loadImage(sourceSet.appendingPathComponent("Logo_1024.png"))
let referenceBox = squircleBox(in: reference)
try FileManager.default.createDirectory(at: alphaSet, withIntermediateDirectories: true)
let contents = try Data(contentsOf: sourceSet.appendingPathComponent("Contents.json"))
try contents.write(to: alphaSet.appendingPathComponent("Contents.json"))
let manifest = try JSONSerialization.jsonObject(with: contents) as! [String: Any]
for entry in manifest["images"] as! [[String: Any]] {
    let name = entry["filename"] as! String
    let image = loadImage(sourceSet.appendingPathComponent(name))
    writePNG(ribboned(image, referenceBox: referenceBox), to: alphaSet.appendingPathComponent(name))
}
try teleharnessSVG().write(to: teleharnessLayer, atomically: true, encoding: .utf8)
print("box \(referenceBox)")
