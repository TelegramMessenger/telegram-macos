import Foundation
import LoomCore; import PlatformServices; import LoomSignalBridge
import InlineText
import InputTextView
import LoomUI

extension LoomCaptionSectionLayout {
    init(_ section: GalleryMessageCaption.Section, serial: Int, tint: LoomColor, spoilerColor: LoomColor,
         onReveal: @escaping () -> Void) {
        let paint = LoomCaptionSurface.Presentation()
        paint.spoilersVisible = true
        paint.hasSelection = section.presentation.hasSelection
        let surface = LoomCaptionSurface(content: section.content, shape: section.shape, presentation: paint, drawsBlockChrome: !section.canDisclose)
        self.init(section, surface: surface, serial: serial, tint: tint, spoilerColor: spoilerColor, ruler: .native, snap: { $0.toScreenPixel },
                  isEmoji: { ($0 as? InlineStickerItem)?.customEmojiAttribute != nil }, onReveal: onReveal)
    }
}
