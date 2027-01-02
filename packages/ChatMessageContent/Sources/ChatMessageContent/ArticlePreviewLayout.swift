import ChatCore
import Foundation
import InstantPageRendering
import TelegramCore
import TelegramTheme

public final class ArticlePreviewLayout {
    public let width: CGFloat, height: CGFloat, bottom: CGFloat
    public let theme: InstantPageTheme
    public let layout: InstantPageV2Layout?
    let inline: (any InstantPageInlineSurface)?

    public init(_ page: InstantPage, width: CGFloat, presentation: TelegramPresentationTheme, account: AnyObject?, limit: CGFloat? = nil) {
        self.width = width
        theme = ChatInstantPageTheme.buildInstantPageTheme(for: presentation, isIncoming: true, isBubbled: false)
        if !page.rtl, let account, let surface = InstantPageInlineHooks.makeSurface(account),
           let measured = surface.update(page: page, theme: theme, width: width), measured <= (limit ?? .infinity) {
            (inline, layout, height, bottom) = (surface, nil, measured, measured)
        } else {
            let result = layoutInstantPageV2(webpage: TelegramMediaWebpage(page: page), instantPage: page, boundingWidth: width, horizontalInset: 0, theme: theme)
            (inline, layout, height) = (nil, result, result.contentSize.height)
            bottom = result.items.lazy.map(\.frame.maxY).max() ?? result.contentSize.height
        }
    }

    public func collapsed(at limit: CGFloat) -> CGFloat {
        guard let layout, bottom > limit else { return bottom }
        var snapped: CGFloat = 0
        for item in layout.items {
            if case let .text(text) = item {
                for line in text.textItem.lines {
                    let y = text.frame.minY + line.frame.maxY
                    if y <= limit { snapped = max(snapped, y) }
                }
            } else if item.frame.maxY <= limit { snapped = max(snapped, item.frame.maxY) }
        }
        return min(bottom, snapped > 0 ? snapped + 2 : limit)
    }
}
