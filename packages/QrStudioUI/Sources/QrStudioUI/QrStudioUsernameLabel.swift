import Cocoa
import CoreText
import LoomAppKit; import Colors
import LoomUI

extension QrStudioColor {
    var nsColor: NSColor { NSColor(srgbRed: self.r, green: self.g, blue: self.b, alpha: 1.0) }
}

func qrStudioUsernameFont(size: CGFloat, weight: NSFont.Weight) -> NSFont {
    if #available(macOS 10.15, *) {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        return base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? base
    }
    return NSFont(name: weight == .heavy ? ".SFCompactRounded-Heavy" : ".SFCompactRounded-Bold", size: size) ?? NSFont.systemFont(ofSize: size, weight: weight)
}

private func qrStudioFontLineHeight(_ font: NSFont) -> CGFloat {
    font.ascender - font.descender + font.leading
}

private func qrStudioUsernameText(_ username: String, size: CGFloat, color: NSColor) -> LoomCoreTextBackend.Label {
    var sign = LoomCoreTextBackend.Label.Span("@", font: qrStudioUsernameFont(size: size, weight: .heavy), color: color)
    sign.kern = -0.24
    return LoomCoreTextBackend.Label(spans: [sign, sign.replacingText(username.uppercased(), font: qrStudioUsernameFont(size: size, weight: .bold))])
}

struct QrStudioUsernameHostText {
    struct Identity: Hashable {
        let username: String
        let fontSize: CGFloat
        let color: NSColor
    }
    let text: LoomCoreTextBackend.Label
    let layout: LoomHostTextLayout?
    let origin: CGPoint
    let identity: Identity
    var string: String { self.text.string }
}

struct QrStudioUsernameLabel {
    let username: String
    let frame: CGRect
    let fontSize: CGFloat
    let origin: CGPoint

    static func make(username: String, cardSize: CGSize) -> QrStudioUsernameLabel {
        let font = qrStudioUsernameFont(size: 24.0, weight: .bold)
        let lineHeight = qrStudioFontLineHeight(font), height = ceil(lineHeight)
        let baseline = (50.0 + QrStudioCardMetrics.codeSide + cardSize.height) * 0.5 + font.capHeight * 0.5
        let y = baseline - font.ascender - (height - lineHeight) * 0.5
        let scale = System.backingScale
        let frame = CGRect(x: 20.0, y: (y * scale).rounded() / scale, width: cardSize.width - 40.0, height: height)

        var fontSize: CGFloat = 24.0
        var width = lineWidth(username: username, size: fontSize)
        var attempts = 0
        while width > frame.width, fontSize > 12.0, attempts < 8 {
            fontSize = max(12.0, min(fontSize - 0.25, floor(fontSize * frame.width / width * 4.0) / 4.0))
            width = lineWidth(username: username, size: fontSize)
            attempts += 1
        }
        let fitted = qrStudioUsernameFont(size: fontSize, weight: .bold)
        return QrStudioUsernameLabel(username: username, frame: frame, fontSize: fontSize, origin: CGPoint(x: 0.0, y: (frame.height - qrStudioFontLineHeight(fitted)) * 0.5 + fitted.ascender))
    }

    private static func lineWidth(username: String, size: CGFloat) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(qrStudioUsernameText(username, size: size, color: .black).line, nil, nil, nil))
    }

    func line(color: NSColor) -> CTLine {
        let line = qrStudioUsernameText(self.username, size: self.fontSize, color: color).line
        if CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) <= self.frame.width { return line }
        let token = LoomCoreTextBackend.Label("\u{2026}", font: qrStudioUsernameFont(size: self.fontSize, weight: .bold), color: color).line
        return CTLineCreateTruncatedLine(line, Double(self.frame.width), .end, token) ?? line
    }

    func image(color: QrStudioColor, scale: CGFloat) -> CGImage? {
        let line = self.line(color: color.nsColor)
        let x = (self.frame.width - CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))) * 0.5
        return qrStudioRenderFlippedImage(size: self.frame.size, scale: scale) { context in
            context.textMatrix = .identity
            context.saveGState()
            context.translateBy(x: x, y: self.origin.y)
            context.scaleBy(x: 1.0, y: -1.0)
            context.textPosition = .zero
            CTLineDraw(line, context)
            context.restoreGState()
        }
    }

    func hostText(color: NSColor) -> QrStudioUsernameHostText {
        let text = qrStudioUsernameText(self.username, size: self.fontSize, color: color)
        let layout = text.layout(width: self.frame.width, lineLimit: 1, alignment: .natural)
        let width = CGFloat(CTLineGetTypographicBounds(self.line(color: color), nil, nil, nil))
        let scale = System.backingScale
        let x = ((self.frame.minX + (self.frame.width - width) * 0.5) * scale).rounded() / scale
        let y = ((self.frame.minY + self.origin.y - (layout?.origins.first?.y ?? 0.0)) * scale).rounded() / scale
        return QrStudioUsernameHostText(text: text, layout: layout, origin: CGPoint(x: x, y: y), identity: .init(username: self.username, fontSize: self.fontSize, color: color))
    }
}
