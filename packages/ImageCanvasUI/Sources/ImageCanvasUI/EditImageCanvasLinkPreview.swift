import ImageDecodeXPC
import Cocoa
import CoreText
import ImageIO

public struct EditImageCanvasLinkPreview: Codable, Equatable {
    private struct Thumbnail: Codable, Equatable {
        let data: Data
        let image: CGImage

        init?(data: Data) {
            guard let source = remoteImageSourceCreateWithData(data as CFData, nil),
                  let image = remoteImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 720
                  ] as CFDictionary) else { return nil }
            self.data = data
            self.image = image
        }

        init(data: Data, image: CGImage) {
            self.data = data
            self.image = image
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            let data = try container.decode(Data.self)
            guard let thumbnail = Self(data: data) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid link thumbnail")
            }
            self = thumbnail
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(data)
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            return lhs.data == rhs.data
        }
    }

    public let site: String
    public let headline: String
    public let summary: String
    public var isVisible = true
    public var positionBelowText = false
    public var largeMedia = true
    private var thumbnail: Thumbnail?

    public init(site: String, headline: String, summary: String) {
        self.site = String(site.prefix(120))
        self.headline = String(headline.prefix(160))
        self.summary = String(summary.prefix(300))
    }

    public var hasImage: Bool { thumbnail != nil }

    public mutating func setThumbnail(_ bytes: Data) {
        guard let thumbnail = Thumbnail(data: bytes) else { return }
        let encoded = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(encoded, "public.jpeg" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, thumbnail.image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        if CGImageDestinationFinalize(destination) {
            self.thumbnail = Thumbnail(data: encoded as Data, image: thumbnail.image)
        }
    }

    struct Layout {
        let size: CGSize
        let radius: CGFloat
        let labelFrame: CGRect
        let bodyFrame: CGRect
        let imageFrame: CGRect?
        let textOrigin: CGPoint
        let lines: [CTLine]
        let label: CTLine
        let unit: CGFloat
    }

    func layout(label: String, referenceSize: CGSize, dark: Bool) -> Layout {
        let unit = max(0.2, referenceSize.width / 1080)
        let width = 620 * unit
        let padding = 20 * unit
        let inset = 16 * unit
        let labelHeight = 48 * unit
        let labelFrame = CGRect(x: padding, y: 0, width: width - 2 * padding, height: labelHeight)
        let bodyWidth = labelFrame.width
        let smallSide = 106 * unit
        let thumbWidth = hasImage && !largeMedia ? smallSide + inset : 0
        let textWidth = bodyWidth - 2 * inset - thumbWidth
        let linkColor = dark ? NSColor(srgbRed: 0.39, green: 0.82, blue: 1, alpha: 1) : NSColor(srgbRed: 0.04, green: 0.52, blue: 1, alpha: 1)
        let contentColor = dark ? NSColor.white : NSColor(calibratedWhite: 0.1, alpha: 1)
        let lines = textLines(site, size: 25 * unit, weight: .semibold, color: linkColor, width: textWidth, maximum: 1)
            + textLines(headline, size: 29 * unit, weight: .semibold, color: contentColor, width: textWidth, maximum: 2)
            + textLines(summary, size: 25 * unit, weight: .regular, color: contentColor, width: textWidth, maximum: 2)
        let textHeight = max(1, CGFloat(lines.count)) * 34 * unit
        var bodyHeight = 2 * inset + max(textHeight, thumbWidth > 0 ? smallSide : 0)
        var imageFrame: CGRect?
        if let image = thumbnail?.image {
            if largeMedia {
                let imageWidth = bodyWidth - 2 * inset
                let ratio = CGFloat(image.height) / CGFloat(image.width)
                let imageHeight = min(315 * unit, max(140 * unit, imageWidth * ratio))
                imageFrame = CGRect(x: inset, y: bodyHeight, width: imageWidth, height: imageHeight)
                bodyHeight += imageHeight + inset
            } else {
                imageFrame = CGRect(x: bodyWidth - inset - smallSide, y: inset, width: smallSide, height: smallSide)
            }
        }
        let gap = 8 * unit
        let bodyY = positionBelowText ? padding + labelHeight + gap : padding
        let labelY = positionBelowText ? padding : bodyY + bodyHeight + gap
        let bodyFrame = CGRect(x: padding, y: bodyY, width: bodyWidth, height: bodyHeight)
        let height = padding * 2 + bodyHeight + gap + labelHeight
        let centered = CGVector(dx: -width / 2, dy: -height / 2)
        let labelLine = textLines(label, size: 32 * unit, weight: .medium, color: linkColor,
                                  width: labelFrame.width, maximum: 1).first ?? CTLineCreateWithAttributedString(NSAttributedString(string: ""))
        return Layout(size: CGSize(width: width, height: height), radius: 32 * unit,
            labelFrame: labelFrame.offsetBy(dx: centered.dx, dy: centered.dy + labelY),
            bodyFrame: bodyFrame.offsetBy(dx: centered.dx, dy: centered.dy),
            imageFrame: imageFrame?.offsetBy(dx: padding + centered.dx, dy: bodyY + centered.dy),
            textOrigin: CGPoint(x: padding + inset + centered.dx, y: bodyY + inset + 25 * unit + centered.dy),
            lines: lines, label: labelLine, unit: unit)
    }

    func draw(_ layout: Layout, dark: Bool, in context: CGContext) {
        let frame = CGRect(x: -layout.size.width / 2, y: -layout.size.height / 2, width: layout.size.width, height: layout.size.height)
        let unit = layout.unit
        context.setFillColor((dark ? NSColor(srgbRed: 0.11, green: 0.15, blue: 0.19, alpha: 1) : NSColor.white).cgColor)
        context.addPath(CGPath(roundedRect: frame, cornerWidth: layout.radius, cornerHeight: layout.radius, transform: nil))
        context.fillPath()
        let accent = dark ? NSColor(srgbRed: 0.39, green: 0.82, blue: 1, alpha: 1) : NSColor(srgbRed: 0.04, green: 0.52, blue: 1, alpha: 1)
        context.setFillColor(accent.withAlphaComponent(0.10).cgColor)
        context.addPath(CGPath(roundedRect: layout.bodyFrame, cornerWidth: 12 * unit, cornerHeight: 12 * unit, transform: nil))
        context.fillPath()
        context.setFillColor(accent.cgColor)
        let rule = CGRect(x: layout.bodyFrame.minX, y: layout.bodyFrame.minY + 4 * unit,
                          width: 4 * unit, height: layout.bodyFrame.height - 8 * unit)
        context.addPath(CGPath(roundedRect: rule, cornerWidth: 2 * unit, cornerHeight: 2 * unit, transform: nil))
        context.fillPath()
        if let image = thumbnail?.image, let rect = layout.imageFrame {
            context.saveGState()
            context.addPath(CGPath(roundedRect: rect, cornerWidth: 10 * unit, cornerHeight: 10 * unit, transform: nil))
            context.clip()
            let scale = max(rect.width / CGFloat(image.width), rect.height / CGFloat(image.height))
            let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
            context.translateBy(x: rect.midX, y: rect.midY)
            context.scaleBy(x: 1, y: -1)
            context.draw(image, in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
            context.restoreGState()
        }
        for (index, line) in layout.lines.enumerated() {
            draw(line, at: CGPoint(x: layout.textOrigin.x, y: layout.textOrigin.y + CGFloat(index) * 34 * unit), in: context)
        }
        draw(layout.label, at: CGPoint(x: layout.labelFrame.minX, y: layout.labelFrame.minY + 33 * unit), in: context)
    }

    private func draw(_ line: CTLine, at position: CGPoint, in context: CGContext) {
        context.saveGState()
        context.translateBy(x: position.x, y: position.y)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        context.textPosition = .zero
        CTLineDraw(line, context)
        context.restoreGState()
    }

    private func textLines(_ text: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, width: CGFloat, maximum: Int) -> [CTLine] {
        let flattened = text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        guard !flattened.isEmpty else { return [] }
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): NSFont.systemFont(ofSize: size, weight: weight),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor
        ]
        let value = NSAttributedString(string: flattened, attributes: attributes)
        let typesetter = CTTypesetterCreateWithAttributedString(value)
        let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
        var offset = 0
        var lines: [CTLine] = []
        while offset < value.length, lines.count < maximum {
            let count = max(1, CTTypesetterSuggestLineBreak(typesetter, offset, width))
            if lines.count == maximum - 1 {
                let last = CTTypesetterCreateLine(typesetter, CFRange(location: offset, length: value.length - offset))
                lines.append(CTLineCreateTruncatedLine(last, width, .end, ellipsis) ?? last)
                break
            }
            lines.append(CTTypesetterCreateLine(typesetter, CFRange(location: offset, length: count)))
            offset += count
        }
        return lines
    }
}
