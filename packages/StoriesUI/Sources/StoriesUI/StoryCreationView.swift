import AppKit
import TGUIKit

struct StoryCameraDismissal {
    static func begins(with translation: CGPoint) -> Bool {
        return translation.x < -12 && abs(translation.x) > abs(translation.y)
    }

    static func progress(translation: CGFloat, width: CGFloat) -> CGFloat {
        return min(1, max(0, -translation / max(1, width)))
    }

    static func completes(progress: CGFloat, cancelled: Bool) -> Bool {
        return progress > 0.3 && !cancelled
    }
}

enum StoryEditorDismissal {
    case dismiss
    case confirmDraft

    static func begins(with translation: CGPoint) -> Bool {
        abs(translation.y) > 10 && abs(translation.y) > abs(translation.x)
    }

    private static let draftThreshold: CGFloat = 20

    func offset(_ translation: CGFloat, height: CGFloat) -> CGFloat {
        let limit = self == .confirmDraft ? Self.draftThreshold : height
        return min(limit, max(-limit, translation))
    }

    func requestsDraftConfirmation(translation: CGFloat) -> Bool {
        return self == .confirmDraft && abs(translation) > Self.draftThreshold
    }

    func completes(translation: CGFloat, velocity: CGFloat, height: CGFloat, cancelled: Bool) -> Bool {
        guard self == .dismiss, !cancelled else { return false }
        return abs(translation) > height * 0.33 || (abs(translation) > 10 && translation * velocity > 0 && abs(velocity) > 1000)
    }
}

enum StoryCreationView {
    private static let previewInset: CGFloat = 10
    static let previewCornerRadius: CGFloat = 19
    private static let cameraFooterHeight: CGFloat = 78

    static func preferredSize(in availableSize: CGSize) -> CGSize {
        let height = min(790, max(360, availableSize.height - 28))
        let previewWidth = (height - cameraFooterHeight - previewInset) * StoryCreationRendering.aspectRatio
        let width = min(max(260, availableSize.width - 24), max(260, previewWidth + 2 * previewInset))
        let fittingHeight = (width - 2 * previewInset) / StoryCreationRendering.aspectRatio + cameraFooterHeight + previewInset
        return CGSize(width: width, height: min(height, fittingHeight))
    }

    static func durationIcon(_ period: Int) -> NSImage? {
        guard let ring = NSImage(named: "Icon_StoryEditorTimeout") else { return nil }
        let value = String(period)
        let font = NSFont.semibold(value.count == 1 ? 12 : 10)
        let rounded: NSFont
        if #available(macOS 10.15, *), let descriptor = font.fontDescriptor.withDesign(.rounded) {
            rounded = NSFont(descriptor: descriptor, size: font.pointSize) ?? font
        } else {
            rounded = font
        }
        let number = NSAttributedString(string: value, attributes: [.font: rounded, .foregroundColor: NSColor.white])
        let size = CGSize(width: 20, height: 20)
        return NSImage(size: size, flipped: false) { rect in
            ring.draw(in: rect)
            let textSize = number.size()
            number.draw(at: CGPoint(x: rect.midX - textSize.width / 2 + 0.5,
                                    y: rect.midY - textSize.height / 2 + (value.count == 1 ? -0.5 : 0.5)))
            return true
        }
    }

    static func cameraPreviewFrame(in size: CGSize) -> CGRect {
        previewFrame(in: size, footer: cameraFooterHeight)
    }

    static func editorPreviewFrame(in size: CGSize) -> CGRect {
        previewFrame(in: size, footer: 62)
    }

    private static func previewFrame(in size: CGSize, footer: CGFloat) -> CGRect {
        let inset = Self.previewInset
        let height = max(1, min(size.height - footer - inset, (size.width - 2 * inset) / StoryCreationRendering.aspectRatio))
        let width = height * StoryCreationRendering.aspectRatio
        return CGRect(x: (size.width - width) / 2, y: inset, width: width, height: height)
    }
}

extension StoryPhotoCollage {
    func icon(scale: CGFloat, color: NSColor = .white, compact: Bool = false, selected: Bool = false) -> NSImage? {
        let side: CGFloat = compact ? 18 : 36
        let size = CGSize(width: side, height: side)
        let bounds = CGRect(origin: .zero, size: size)
        let glyphScale: CGFloat = compact ? 8.0 / 9.0 : 1
        let iconBounds = bounds.insetBy(dx: (side - 14 * glyphScale) / 2, dy: (side - 18 * glyphScale) / 2)
        let radius = 3 * glyphScale
        guard let glyph = generateImage(size, scale: scale, rotatedContext: { _, context in
            context.clear(bounds)
            context.setLineWidth(2 - 1 / scale)
            context.setStrokeColor(color.cgColor)
            context.addPath(CGPath(roundedRect: iconBounds, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.strokePath()
            context.addPath(dividers(in: iconBounds))
            context.strokePath()
        }) else { return nil }
        let artwork: CGImage
        if selected, let cutout = generateImage(size, contextGenerator: { _, context in
            context.clear(bounds)
            context.setFillColor(color.cgColor)
            context.fillEllipse(in: bounds)
            context.setBlendMode(.clear)
            context.clip(to: bounds.offsetBy(dx: 0, dy: -1), mask: glyph)
            context.fill(bounds)
        }, scale: scale) {
            artwork = cutout
        } else {
            artwork = glyph
        }
        let image = NSImage(cgImage: artwork, size: size)
        image.isTemplate = !compact
        return image
    }
}
