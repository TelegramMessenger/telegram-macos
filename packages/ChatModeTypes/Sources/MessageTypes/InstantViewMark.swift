import Postbox
import TelegramCore

public extension TelegramMediaWebpageLoadedContent {
    var showsInstantViewMark: Bool {
        guard let page = instantPage, type != "telegram_album", !["instagram", "twitter"].contains(websiteName?.lowercased() ?? "") else { return false }
        let blocks = page._parse().blocks
        guard blocks.count == 3 else { return true }
        switch blocks[2] {
        case let .collage(_, caption), let .slideshow(_, caption): return !caption.text.plainText.isEmpty
        default: return true
        }
    }
}
