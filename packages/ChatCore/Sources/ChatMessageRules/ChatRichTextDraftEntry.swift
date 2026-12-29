import Foundation
import TelegramCore

package final class ChatRichTextDraftEntry: Codable {
    package let page: InstantPage

    package init(page: InstantPage) {
        self.page = page
    }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        let pageData = try container.decode(EngineAdaptedPostboxDecoder.RawObjectData.self, forKey: "page")
        self.page = InstantPage(decoder: EnginePostboxDecoder(buffer: EngineMemoryBuffer(data: pageData.data)))
    }

    package func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        try container.encode(EnginePostboxEncoder().encodeObjectToRawData(self.page), forKey: "page")
    }

    package static func assistantDocument(_ page: InstantPage) -> Data? {
        return try? EngineAdaptedPostboxEncoder().encode(ChatRichTextDraftEntry(page: page))
    }

    package static func assistantPage(from document: Data) -> InstantPage? {
        return (try? EngineAdaptedPostboxDecoder().decode(ChatRichTextDraftEntry.self, from: document))?.page
    }
}

public extension InstantPage {
    func attachedMedia(_ block: InstantPageBlock) -> [EngineRawMedia] {
        switch block {
        case let .image(id, _, _, _, _), let .video(id, _, _, _, _), let .audio(id, _), let .document(id, _):
            return media[id].map { [$0._asMedia()] } ?? []
        case let .map(latitude, longitude, _, _, _):
            return [TelegramMediaMap(latitude: latitude, longitude: longitude, heading: nil, accuracyRadius: nil, venue: nil, liveBroadcastingTimeout: nil, liveProximityNotificationRadius: nil)]
        case let .collage(items, _), let .slideshow(items, _):
            return items.flatMap { item -> [EngineRawMedia] in
                switch item {
                case .image, .video: return attachedMedia(item)
                default: return []
                }
            }
        case let .details(_, blocks, _):
            return blocks.flatMap(attachedMedia)
        default:
            return []
        }
    }
}
