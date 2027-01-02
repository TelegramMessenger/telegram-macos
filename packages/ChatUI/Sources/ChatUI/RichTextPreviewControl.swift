import Foundation
import LoomUI
import TelegramContext
import TelegramCore
import TelegramTheme

struct RichTextPreviewLayoutCache<Key: Equatable> {
    private var cached: (key: Key, appearance: ObjectIdentifier, preview: ArticlePreviewLayout)?
    weak var account: AnyObject?

    mutating func layout(key: Key, width: CGFloat, page: () -> InstantPage) -> ArticlePreviewLayout {
        let width = max(40, width), appearance = ObjectIdentifier(theme)
        if let cached, cached.key == key, cached.preview.width == width, cached.appearance == appearance { return cached.preview }
        let preview = ArticlePreviewLayout(page(), width: width, presentation: theme, account: account)
        cached = (key, appearance, preview)
        return preview
    }
}

final class RichTextPreviewControl: LoomHostedControl {
    static func slot(_ element: LoomMediaSlot) -> (id: Int, inline: Bool)? {
        let name = element.image
        for (prefix, inline) in [("richTextCompose.preview:", false), ("richTextCompose.inline:", true)] where name.hasPrefix(prefix) {
            return Int(name.dropFirst(prefix.count)).map { ($0, inline) }
        }
        return nil
    }

    private let surface: ArticlePreview
    private let preview: (CGFloat) -> ArticlePreviewLayout?
    private weak var applied: ArticlePreviewLayout?

    init?(context: (any AccountContextProtocol)?, key: Int, inline: Bool, previewLayout: @escaping (Int, CGFloat) -> ArticlePreviewLayout?) {
        guard let surface = ArticlePreview() else { return nil }
        surface.context = context
        self.surface = surface
        preview = { width in
            guard let page = previewLayout(key, width), inline == (page.layout == nil) else { return nil }
            return page
        }
        super.init(surface.view)
    }

    override func frame(for rect: CGRect) -> CGRect {
        guard rect.width > 0, let current = preview(rect.width) else { return rect }
        if current !== applied { surface.update(current); applied = current }
        return CGRect(origin: rect.origin, size: CGSize(width: current.width, height: current.bottom))
    }
}
