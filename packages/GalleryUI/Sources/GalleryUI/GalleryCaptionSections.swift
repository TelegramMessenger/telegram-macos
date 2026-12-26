import Foundation
import LoomCore; import PlatformServices; import LoomSignalBridge
import InlineStickerLayer
import InputTextView
import LoomUI
import TelegramContext
import TelegramTheme
import TelegramUtils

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

final class GalleryCaptionImages: LoomLayeredImageSource {
    let fallback: LoomImageSource?
    private weak var context: (any AccountContextProtocol)?
    var emojis: [String: InlineStickerItem] = [:]

    init(context: any AccountContextProtocol, fallback: LoomImageSource?) {
        self.context = context
        self.fallback = fallback
    }

    func inlineMedia(_ id: String, size: CGSize, tint: LoomColor) -> LoomInlineMedia? {
        guard let source = emojis[id] else { return fallback?.inlineMedia(id, size: size, tint: tint) }
        guard let context else { return nil }
        return LoomAnimatedEmoji.make(source, size: size, tint: tint, context: context)
    }
}
