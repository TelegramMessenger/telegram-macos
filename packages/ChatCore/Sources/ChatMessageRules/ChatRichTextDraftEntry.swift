import Foundation
import Postbox
import TelegramCore

package final class ChatRichTextDraftEntry: Codable {
    package let page: InstantPage

    package init(page: InstantPage) {
        self.page = page
    }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        let pageData = try container.decode(AdaptedPostboxDecoder.RawObjectData.self, forKey: "page")
        self.page = InstantPage(decoder: PostboxDecoder(buffer: MemoryBuffer(data: pageData.data)))
    }

    package func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        try container.encode(PostboxEncoder().encodeObjectToRawData(self.page), forKey: "page")
    }

    package static func assistantDocument(_ page: InstantPage) -> Data? {
        return try? AdaptedPostboxEncoder().encode(ChatRichTextDraftEntry(page: page))
    }

    package static func assistantPage(from document: Data) -> InstantPage? {
        return (try? AdaptedPostboxDecoder().decode(ChatRichTextDraftEntry.self, from: document))?.page
    }
}
