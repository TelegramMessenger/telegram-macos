import Foundation
import Cocoa
import CoreText
import TGUIKit
import LoomUI

func qrStudioUsernameFont(size: CGFloat, weight: NSFont.Weight) -> NSFont {
    if #available(macOS 10.15, *) {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        if let descriptor = base.fontDescriptor.withDesign(.rounded), let font = NSFont(descriptor: descriptor, size: size) {
            return font
        }
        return base
    }
    let name = weight == .heavy ? ".SFCompactRounded-Heavy" : ".SFCompactRounded-Bold"
    return NSFont(name: name, size: size) ?? NSFont.systemFont(ofSize: size, weight: weight)
}

private func qrStudioFontLineHeight(_ font: NSFont) -> CGFloat {
    return font.ascender - font.descender + font.leading
}

private func qrStudioUsernameText(_ username: String, size: CGFloat, color: NSColor) -> NSAttributedString {
    let text = NSMutableAttributedString()
    text.append(NSAttributedString(string: "@", attributes: [
        .font: qrStudioUsernameFont(size: size, weight: .heavy),
        .foregroundColor: color,
        .kern: -0.24
    ]))
    text.append(NSAttributedString(string: username.uppercased(), attributes: [
        .font: qrStudioUsernameFont(size: size, weight: .bold),
        .foregroundColor: color,
        .kern: -0.24
    ]))
    return text
}

struct QrStudioUsernameHostText {
    let attributed: NSAttributedString
    let layout: LoomHostTextLayout?
    let origin: CGPoint
}

struct QrStudioUsernameLabel {
    let username: String
    let frame: CGRect
    let fontSize: CGFloat
    let origin: CGPoint

    static func make(username: String, cardSize: CGSize) -> QrStudioUsernameLabel {
        let codeSide = QrStudioCardMetrics.codeSide
        let font = qrStudioUsernameFont(size: 24.0, weight: .bold)
        let lineHeight = qrStudioFontLineHeight(font)
        let height = ceil(lineHeight)
        let midY = (50.0 + codeSide + cardSize.height) * 0.5
        let baseline = midY + font.capHeight * 0.5
        let y = baseline - font.ascender - (height - lineHeight) * 0.5
        let scale = System.backingScale
        let frame = CGRect(x: 20.0, y: (y * scale).rounded() / scale, width: cardSize.width - 40.0, height: height)

        var fontSize: CGFloat = 24.0
        var width = QrStudioUsernameLabel.lineWidth(username: username, size: fontSize)
        var attempts = 0
        while width > frame.width, fontSize > 12.0, attempts < 8 {
            fontSize = max(12.0, min(fontSize - 0.25, floor(fontSize * frame.width / width * 4.0) / 4.0))
            width = QrStudioUsernameLabel.lineWidth(username: username, size: fontSize)
            attempts += 1
        }
        let fitted = qrStudioUsernameFont(size: fontSize, weight: .bold)
        let baselineY = (frame.height - qrStudioFontLineHeight(fitted)) * 0.5 + fitted.ascender
        return QrStudioUsernameLabel(username: username, frame: frame, fontSize: fontSize, origin: CGPoint(x: 0.0, y: baselineY))
    }

    private static func lineWidth(username: String, size: CGFloat) -> CGFloat {
        let line = CTLineCreateWithAttributedString(qrStudioUsernameText(username, size: size, color: .black))
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    func line(color: NSColor) -> CTLine {
        let line = CTLineCreateWithAttributedString(qrStudioUsernameText(self.username, size: self.fontSize, color: color))
        if CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) <= self.frame.width {
            return line
        }
        let token = CTLineCreateWithAttributedString(NSAttributedString(string: "\u{2026}", attributes: [
            .font: qrStudioUsernameFont(size: self.fontSize, weight: .bold),
            .foregroundColor: color
        ]))
        return CTLineCreateTruncatedLine(line, Double(self.frame.width), .end, token) ?? line
    }

    func image(color: NSColor, scale: CGFloat) -> CGImage? {
        let line = self.line(color: color)
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let x = (self.frame.width - width) * 0.5
        return qrStudioRenderFlippedImage(size: self.frame.size, scale: scale, { context in
            context.textMatrix = .identity
            context.saveGState()
            context.translateBy(x: x, y: self.origin.y)
            context.scaleBy(x: 1.0, y: -1.0)
            context.textPosition = CGPoint()
            CTLineDraw(line, context)
            context.restoreGState()
        })
    }

    func hostText(color: NSColor) -> QrStudioUsernameHostText {
        let attributed = qrStudioUsernameText(self.username, size: self.fontSize, color: color)
        let layout = TextSystem.shapeAttributedText(attributed, maxWidth: self.frame.width, alignment: .natural, lineLimit: 1)
        let width = CGFloat(CTLineGetTypographicBounds(self.line(color: color), nil, nil, nil))
        let baseline = layout?.origins.first?.y ?? 0.0
        let scale = System.backingScale
        let x = ((self.frame.minX + (self.frame.width - width) * 0.5) * scale).rounded() / scale
        let y = ((self.frame.minY + self.origin.y - baseline) * scale).rounded() / scale
        return QrStudioUsernameHostText(attributed: attributed, layout: layout, origin: CGPoint(x: x, y: y))
    }
}
