import Foundation
import Postbox
import TelegramCore

public func instantPageMedias(for webpage: TelegramMediaWebpage) -> [InstantPageMedia] {
    switch webpage.content {
    case let .Loaded(content):
        var index: Int = 0
        var detailsIndex: Int = 0
        if let instantPage = content.instantPage {
            return instantPageMedias(for: instantPage._parse().blocks, webpage: webpage, medias: instantPage._parse().media.mapValues { $0._asMedia() }, mediaIndexCounter: &index, detailsIndexCounter: &detailsIndex)
        } else {
            return []
        }
    default:
        return []
    }
}

private func instantPageMedias(for blocks: [InstantPageBlock], webpage: TelegramMediaWebpage, medias: [MediaId : Media], mediaIndexCounter: inout Int, detailsIndexCounter: inout Int) -> [InstantPageMedia] {
    var current: [InstantPageMedia] = []
    for block in blocks {
        switch block {
        case let .audio(id, _):
            if let media = medias[id] {
                current.append(InstantPageMedia(index: mediaIndexCounter, media: media, webpage: webpage, url: nil, caption: nil, credit: nil))
                mediaIndexCounter += 1
            }
        case let .collage(blocks, _), let .slideshow(blocks, _):
            current.append(contentsOf: instantPageMedias(for: blocks, webpage: webpage, medias: medias, mediaIndexCounter: &mediaIndexCounter, detailsIndexCounter: &detailsIndexCounter))
        case .details(_, blocks, _):
            current.append(contentsOf: instantPageMedias(for: blocks, webpage: webpage, medias: medias, mediaIndexCounter: &mediaIndexCounter, detailsIndexCounter: &detailsIndexCounter))
            detailsIndexCounter += 1
        case let .image(id, _, _, _, _):
            if let media = medias[id] {
                current.append(InstantPageMedia(index: mediaIndexCounter, media: media, webpage: webpage, url: nil, caption: nil, credit: nil))
                mediaIndexCounter += 1
            }
        case let .video(id, _, _, _, _):
            if let media = medias[id] {
                current.append(InstantPageMedia(index: mediaIndexCounter, media: media, webpage: webpage, url: nil, caption: nil, credit: nil))
                mediaIndexCounter += 1
            }
        default:
            break
        }
    }
    return current
}
