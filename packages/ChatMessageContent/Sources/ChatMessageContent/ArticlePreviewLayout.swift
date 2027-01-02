import ChatCore
import Foundation
import InstantPageRendering
import TelegramCore
import TelegramTheme
import TelegramLinks

public final class ArticlePreviewLayout {
    public let width: CGFloat, height: CGFloat
    public var bottom: CGFloat { inline?.height ?? 0 }
    public var collapsed: CGFloat { cut ?? bottom }
    private let cut: CGFloat?
    let inline: (any InstantPageInlineSurface)?

    public init(_ page: InstantPage, width: CGFloat, presentation: TelegramPresentationTheme, account: AnyObject?, limit: CGFloat? = nil) {
        self.width = width
        let theme = ChatInstantPageTheme.buildInstantPageTheme(for: presentation, isIncoming: true, isBubbled: false)
        let surface = InstantPageInlineHooks.makeSurface(account)
        surface?.destination = { ExternalLinkTarget($0)?.displayURL }
        let measured = surface?.update(page: page, theme: theme, width: width, limit: limit)
        inline = measured == nil ? nil : surface
        (height, cut) = (measured?.height ?? 0, measured?.cut)
    }
}
