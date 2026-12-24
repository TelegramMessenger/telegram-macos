import Postbox
import TelegramCore

public func instantPageMedias(for webpage: TelegramMediaWebpage) -> [InstantPageMedia] {
    guard case let .Loaded(content) = webpage.content, let page = content.instantPage else { return [] }
    let parsed = page._parse()
    let medias = parsed.media.mapValues { $0._asMedia() }
    var result: [InstantPageMedia] = []

    func collect(_ blocks: [InstantPageBlock]) {
        for block in blocks {
            switch block {
            case let .audio(id, _), let .image(id, _, _, _, _), let .video(id, _, _, _, _):
                if let media = medias[id] {
                    result.append(.init(index: result.count, media: media, webpage: webpage, url: nil, caption: nil, credit: nil))
                }
            case let .collage(children, _), let .slideshow(children, _):
                collect(children)
            default:
                break
            }
        }
    }

    collect(parsed.blocks)
    return result
}
