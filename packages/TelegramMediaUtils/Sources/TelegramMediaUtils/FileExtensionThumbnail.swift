import AppKit
import CoreText
import LoomUI
import SwiftSignalKit
import TGUIKit

private let extensionImageCache = Atomic<[String: CGImage]>(value: [:])
private let extensionImageCacheLimit = 64

private let redColors: (UInt32, UInt32) = (0xf0625d, 0xde524e)
private let greenColors: (UInt32, UInt32) = (0x72ce76, 0x54b658)
private let blueColors: (UInt32, UInt32) = (0x60b0e8, 0x4597d1)
private let yellowColors: (UInt32, UInt32) = (0xf5c565, 0xe5a64e)

private let extensionColorsMap: [String: (UInt32, UInt32)] = [
    "ppt": redColors,
    "pptx": redColors,
    "pdf": redColors,
    "key": redColors,

    "xls": greenColors,
    "xlsx": greenColors,
    "csv": greenColors,

    "zip": yellowColors,
    "rar": yellowColors,
    "gzip": yellowColors,
    "ai": yellowColors
]

private func generateExtensionImage(colors: (UInt32, UInt32), ext: String) -> CGImage? {
    return generateImage(CGSize(width: 42.0, height: 42.0), contextGenerator: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))

        context.round(CGRect(origin: CGPoint(), size: size), flags: [.left, .bottom, .right])

        context.translateBy(x: size.width / 2.0, y: size.height / 2.0)
        context.scaleBy(x: 1.0, y: -1.0)
        context.translateBy(x: -size.width / 2.0 + 1.0, y: -size.height / 2.0 + 1.0)

        let radius: CGFloat = .cornerRadius
        let cornerSize: CGFloat = 10.0

        context.setFillColor(NSColor(rgb: colors.0).cgColor)
        context.beginPath()
        context.move(to: CGPoint(x: 0.0, y: radius))
        if !radius.isZero {
            context.addArc(tangent1End: CGPoint(x: 0.0, y: 0.0), tangent2End: CGPoint(x: radius, y: 0.0), radius: radius)
        }
        context.addLine(to: CGPoint(x: size.width - cornerSize, y: 0.0))
        context.addLine(to: CGPoint(x: size.width - cornerSize + cornerSize / 4.0, y: cornerSize - cornerSize / 4.0))
        context.addLine(to: CGPoint(x: size.width, y: cornerSize))
        context.addLine(to: CGPoint(x: size.width, y: size.height - radius))
        if !radius.isZero {
            context.addArc(tangent1End: CGPoint(x: size.width, y: size.height), tangent2End: CGPoint(x: size.width - radius, y: size.height), radius: radius)
        }
        context.addLine(to: CGPoint(x: radius, y: size.height))

        if !radius.isZero {
            context.addArc(tangent1End: CGPoint(x: 0.0, y: size.height), tangent2End: CGPoint(x: 0.0, y: size.height - 5), radius: 5)
        }
        context.closePath()
        context.fillPath()

        context.setFillColor(NSColor(rgb: colors.1).cgColor)
        context.beginPath()
        context.move(to: CGPoint(x: size.width - cornerSize, y: 0.0))
        context.addLine(to: CGPoint(x: size.width, y: cornerSize))
        context.addLine(to: CGPoint(x: size.width - cornerSize + radius, y: cornerSize))

        if !radius.isZero {
            context.addArc(tangent1End: CGPoint(x: size.width - cornerSize, y: cornerSize), tangent2End: CGPoint(x: size.width - cornerSize, y: cornerSize - radius), radius: radius)
        }

        context.closePath()
        context.fillPath()

        let text = NSAttributedString.initialize(string: ext, color: .white, font: .medium(.short))
        guard let layout = TextSystem.shapeAttributedText(text, maxWidth: size.width - 4, alignment: .leading,
                                                          lineLimit: 1, truncation: .middle),
              let line = layout.lines.first else { return }
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.textPosition = NSMakePoint(
            floorToScreenPixels(System.backingScale, (size.width - layout.size.width) / 2) - 1,
            floorToScreenPixels(System.backingScale, size.height / 2) + 4
        )
        CTLineDraw(line, context)
    })
}

public func extensionImage(fileExtension: String) -> CGImage? {
    let colors: (UInt32, UInt32)
    if let extensionColors = extensionColorsMap[fileExtension] {
        colors = extensionColors
    } else {
        colors = blueColors
    }

    if let cachedImage = (extensionImageCache.with { dict in
        return dict[fileExtension]
    }), cachedImage.width == Int(42.0 * System.backingScale) {
        return cachedImage
    } else if let image = generateExtensionImage(colors: colors, ext: fileExtension) {
        let _ = extensionImageCache.modify { dict in
            var dict = dict
            if dict[fileExtension] == nil, dict.count >= extensionImageCacheLimit {
                dict.removeAll()
            }
            dict[fileExtension] = image
            return dict
        }
        return image
    } else {
        return nil
    }
}
