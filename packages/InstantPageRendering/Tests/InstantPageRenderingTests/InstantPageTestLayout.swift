import Foundation
import Postbox
import TelegramCore
import InAppSettings
@testable import InstantPageRendering

func instantPageTestLayout(_ blocks: [InstantPageBlock], image: TelegramMediaImage? = nil, rtl: Bool = false, width: CGFloat = 320.0, inset: CGFloat = 0.0, theme: InstantPageTheme = instantPageThemeForType(.light, settings: .defaultSettings), toggled: Set<Int> = [], draftGroups: [TypingDraftBlockGroup] = [], revealRects: Bool = false) -> InstantPageV2Layout {
    let page = InstantPage(blocks: blocks, media: [:], isComplete: true, rtl: rtl, url: "", views: nil)
    return layoutInstantPageV2(webpage: TelegramMediaWebpage(page: page, image: image), instantPage: page, boundingWidth: width, horizontalInset: inset, theme: theme, toggledDetails: toggled, computeRevealCharacterRects: revealRects, draftBlockGroups: draftGroups)
}
