import Cocoa
import TelegramCore
import TelegramTheme

public struct EditImageCanvasReaction: Codable, Equatable {
    private static let outline = TelegramThemeHooks.shared.image(.iconStoryInlineReaction)
    private static let shadow = TelegramThemeHooks.shared.image(.iconStoryInlineReactionShadow)

    public let reaction: MessageReaction.Reaction
    private let icon: EditImageCanvasEntity.Sticker
    var isDark = false
    private let isTemplate: Bool

    public init(reaction: MessageReaction.Reaction, image: CGImage, isTemplate: Bool = false) {
        self.reaction = reaction
        self.icon = EditImageCanvasEntity.Sticker(image: image, baseSize: CGSize(width: image.width, height: image.height), fileId: nil)
        self.isTemplate = isTemplate
    }

    static func size(in referenceSize: CGSize) -> CGSize {
        let side = max(10, min(referenceSize.width, referenceSize.height) * 0.25)
        return CGSize(width: side, height: side)
    }

    static func heart() -> Self? {
        return editImageCanvasEmojiImage("❤️").map { Self(reaction: .builtin("❤"), image: $0) }
    }

    static func shortcutImage() -> NSImage {
        let width = 48
        let size = CGSize(width: width, height: width)
        guard let reaction = heart(), let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: width, bitsPerComponent: 8, bytesPerRow: 0,
                space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return outline }
        context.translateBy(x: 24, y: 24)
        context.scaleBy(x: 1, y: -1)
        reaction.draw(in: context, size: CGSize(width: size.width * 0.83, height: size.height * 0.83), mirrored: false)
        return context.makeImage().map { NSImage(cgImage: $0, size: CGSize(width: 24, height: 24)) } ?? outline
    }

    func draw(in context: CGContext, size: CGSize, mirrored: Bool) {
        let side = size.width
        let background = CGRect(x: -0.55 * side, y: -0.58 * side, width: 1.07 * side, height: 1.09 * side)
        if let shadow = Self.shadow.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            editImageCanvasDrawUpright(shadow, in: background, context: context)
        }
        if let outline = Self.outline.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            drawMask(outline, in: background, color: isDark ? NSColor.black.withAlphaComponent(0.5) : .white, context: context)
        }
        let iconSide = side * 0.65
        let scale = iconSide / max(icon.baseSize.width, icon.baseSize.height)
        let size = CGSize(width: icon.baseSize.width * scale, height: icon.baseSize.height * scale)
        let rect = CGRect(x: -0.01 * side - size.width / 2, y: -0.03 * side - size.height / 2, width: size.width, height: size.height)
        context.saveGState()
        if mirrored {
            context.scaleBy(x: -1, y: 1)
        }
        if isTemplate {
            drawMask(icon.image, in: rect, color: isDark ? .white : .black, context: context)
        } else {
            editImageCanvasDrawUpright(icon.image, in: rect, context: context)
        }
        context.restoreGState()
    }

    private func drawMask(_ image: CGImage, in rect: CGRect, color: NSColor, context: CGContext) {
        context.saveGState()
        context.translateBy(x: 0, y: rect.minY + rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.clip(to: rect, mask: image)
        context.setFillColor(color.cgColor)
        context.fill(rect)
        context.restoreGState()
    }
}
