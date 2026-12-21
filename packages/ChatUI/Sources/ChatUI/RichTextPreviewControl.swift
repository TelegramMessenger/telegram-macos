import AppKit
import InstantPageRendering
import LoomCore
import LoomUI
import Postbox
import TelegramContext
import TelegramCore
import TelegramTheme

final class RichTextPreviewLayout {
    let width: CGFloat
    let theme: InstantPageTheme
    let page: InstantPage
    let inlineHeight: CGFloat?

    init(width: CGFloat, theme: InstantPageTheme, page: InstantPage, inlineHeight: CGFloat?) {
        self.width = width
        self.theme = theme
        self.page = page
        self.inlineHeight = inlineHeight
    }

    private(set) lazy var layout = layoutInstantPageV2(webpage: Self.webpage(page), instantPage: page, boundingWidth: width, horizontalInset: 0, theme: theme)

    private(set) lazy var height: CGFloat = inlineHeight ?? layout.items.lazy.map { $0.frame.maxY }.max() ?? layout.contentSize.height

    static func webpage(_ page: InstantPage) -> TelegramMediaWebpage {
        TelegramMediaWebpage(
            webpageId: MediaId(namespace: 0, id: 0),
            content: .Loaded(TelegramMediaWebpageLoadedContent(
                url: "", displayUrl: "", hash: 0, type: nil,
                websiteName: nil, title: nil, text: nil,
                embedUrl: nil, embedType: nil, embedSize: nil, duration: nil,
                author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false,
                image: nil, file: nil, story: nil, attributes: [],
                instantPage: page
            ))
        )
    }
}

struct RichTextPreviewLayoutCache<Key: Equatable> {
    private var cached: (key: Key, appearance: ObjectIdentifier, preview: RichTextPreviewLayout)?
    private var measurer: (any InstantPageInlineSurface)?
    weak var account: AnyObject?

    mutating func layout(key: Key, width: CGFloat, page: () -> InstantPage) -> RichTextPreviewLayout {
        let width = max(40, width)
        let appearance = ObjectIdentifier(theme)
        if let cached, cached.key == key, cached.preview.width == width, cached.appearance == appearance {
            return cached.preview
        }
        let page = page()
        let pageTheme = ChatInstantPageTheme.buildInstantPageTheme(for: theme, isIncoming: true, isBubbled: false)
        if measurer == nil {
            measurer = InstantPageInlineHooks.shared.makeSurface(account)
        }
        let preview = RichTextPreviewLayout(width: width, theme: pageTheme, page: page, inlineHeight: measurer?.update(page: page, theme: pageTheme, width: width))
        cached = (key, appearance, preview)
        return preview
    }
}

final class RichTextPreviewControl: LoomNativeControl {
    private enum Surface {
        case article(ArticlePreview)
        case inline(any InstantPageInlineSurface)
    }

    static func slot(_ element: Element) -> (id: Int, inline: Bool)? {
        let name = element.style.image
        for (prefix, inline) in [("richTextCompose.preview:", false), ("richTextCompose.inline:", true)] where name.hasPrefix(prefix) {
            return Int(name.dropFirst(prefix.count)).map { ($0, inline) }
        }
        return nil
    }

    private let surface: Surface
    private let key: Int
    private let previewLayout: (Int, CGFloat) -> RichTextPreviewLayout?
    private var applied: (width: CGFloat, appearance: ObjectIdentifier)?

    var view: NSView {
        switch surface {
        case let .article(rich): return rich.view
        case let .inline(inline): return inline.view
        }
    }

    init?(context: (any AccountContextProtocol)?, key: Int, inline: Bool, previewLayout: @escaping (Int, CGFloat) -> RichTextPreviewLayout?) {
        if inline {
            guard let surface = InstantPageInlineHooks.shared.makeSurface(context) else { return nil }
            self.surface = .inline(surface)
        } else {
            guard let rich = ArticlePreview() else { return nil }
            rich.context = context
            self.surface = .article(rich)
        }
        self.key = key
        self.previewLayout = previewLayout
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}

    func frame(for rect: CGRect) -> CGRect {
        guard rect.width > 0, let current = previewLayout(key, rect.width) else { return rect }
        switch surface {
        case let .inline(inline):
            guard current.inlineHeight != nil, let height = inline.update(page: current.page, theme: current.theme, width: current.width) else { return rect }
            return CGRect(x: rect.minX, y: rect.minY, width: current.width, height: height)
        case let .article(rich):
            guard current.inlineHeight == nil else { return rect }
            let appearance = ObjectIdentifier(theme)
            if applied?.width != rect.width || applied?.appearance != appearance {
                applied = (rect.width, appearance)
                rich.update(layout: current.layout, theme: current.theme)
            }
            return CGRect(x: rect.minX, y: rect.minY, width: current.width, height: current.height)
        }
    }
}
