import Foundation
import LoomCore; import PlatformServices; import LoomSignalBridge
import InlineStickerLayer
import InputTextView
import LoomUI
import TelegramContext
import TelegramTheme

typealias GalleryCaptionSectionLayout = LoomCaptionSectionLayout

extension LoomCaptionSectionLayout {
    init(_ section: GalleryMessageCaption.Section, serial: Int, tint: LoomColor, spoilerColor: LoomColor,
         emojis: inout [String: InlineStickerItem], onReveal: @escaping () -> Void) {
        let paint = LoomCaptionSurface.Presentation()
        paint.spoilersVisible = true
        paint.hasSelection = section.presentation.hasSelection
        let surface = LoomCaptionSurface(content: section.content, shape: section.shape, presentation: paint, drawsBlockChrome: !section.canDisclose)
        self.init(section, surface: surface, serial: serial, tint: tint, spoilerColor: spoilerColor, ruler: .native, snap: { $0.toScreenPixel },
                  isEmoji: { ($0 as? InlineStickerItem)?.customEmojiAttribute != nil }, onReveal: onReveal)
        for emoji in self.emojis { emojis[emoji.id] = emoji.value as? InlineStickerItem }
    }
}

final class GalleryCaptionImages: LoomImageSource {
    private let fallback: LoomImageSource?
    private weak var context: (any AccountContextProtocol)?
    var emojis: [String: InlineStickerItem] = [:]

    init(context: any AccountContextProtocol, fallback: LoomImageSource?) {
        self.context = context
        self.fallback = fallback
    }

    func handles(_ name: String) -> Bool {
        fallback?.handles(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        return fallback?.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        guard let fallback else { return nil }
        return fallback.appliesTransforms(name) ? fallback.loadImage(name, size: size, scale: scale, options: options, update: update) : fallback.loadImage(name, size: size, scale: scale, update: update)
    }

    func appliesTransforms(_ name: String) -> Bool {
        fallback?.appliesTransforms(name) == true
    }

    func imageSize(_ name: String, scale: CGFloat) -> CGSize? {
        return fallback?.imageSize(name, scale: scale)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: LoomColor) -> LoomInlineMedia? {
        guard let source = emojis[id] else { return fallback?.inlineMedia(id, size: size, tint: tint) }
        guard let context else { return nil }
        return LoomAnimatedEmoji.make(source, size: size, tint: tint, context: context)
    }
}
