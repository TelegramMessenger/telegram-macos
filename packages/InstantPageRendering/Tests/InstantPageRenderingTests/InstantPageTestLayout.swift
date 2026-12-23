import Foundation
import Postbox
import TelegramCore
import InAppSettings
@testable import InstantPageRendering

func instantPageTestLayout(_ blocks: [InstantPageBlock], image: TelegramMediaImage? = nil, rtl: Bool = false, width: CGFloat = 320.0, inset: CGFloat = 0.0, theme: InstantPageTheme = instantPageThemeForType(.light, settings: .defaultSettings), toggled: Set<Int> = [], draftGroups: [TypingDraftBlockGroup] = [], revealRects: Bool = false) -> InstantPageV2Layout {
    let page = InstantPage(blocks: blocks, media: [:], isComplete: true, rtl: rtl, url: "", views: nil)
    let content = TelegramMediaWebpageLoadedContent(url: "", displayUrl: "", hash: 0, type: nil, websiteName: nil, title: nil, text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: image, file: nil, story: nil, attributes: [], instantPage: page)
    let webpage = TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Loaded(content))
    return layoutInstantPageV2(webpage: webpage, instantPage: page, boundingWidth: width, horizontalInset: inset, theme: theme, toggledDetails: toggled, computeRevealCharacterRects: revealRects, draftBlockGroups: draftGroups)
}
