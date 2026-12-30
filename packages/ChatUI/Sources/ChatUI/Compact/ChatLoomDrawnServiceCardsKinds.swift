import HostedRows
import Foundation
import ChatCore
import LoomCore

extension ChatLoomDrawnCard {
    static let tapEvent = "chatCard"

    static func handleTap(_ name: String, _ arguments: [Value], owner: ChatLoomDrawnRows?) -> Bool {
        guard name == tapEvent else { return false }
        guard let owner, let source = arguments.first?.asString, source.hasPrefix(sourcePrefix) else { return true }
        let parts = source.dropFirst(sourcePrefix.count).split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let key = Int(parts[0]), owner.registration(for: key) != nil, let item = owner.rowItem?(key) else { return true }
        _ = perform(parts[1], item: item)
        return true
    }

    private static func perform(_ region: String, item: HostedRowItem) -> Bool {
        if let item = item as? ChatCompactStoryMentionItem { return region == ChatCompactStoryMentionItem.openRegion && item.open() }
        if let item = item as? ChatCompactGiftCardItem { return item.perform(region) }
        if let item = item as? ChatCompactActionCardItem { return item.perform(region) }
        if let item = item as? ChatCompactPhotoUpdateItem { return region == ChatCompactPhotoUpdateItem.openRegion && item.open() }
        if let item = item as? ChatCompactAssistantWidgetItem { return performAssistantWidget(region, item: item) }
        if let item = item as? ChatCompactActivityItem { return performActivity(region, item: item) }
        return false
    }
}
