import HostedRows
import Foundation
import ChatCore
import LoomCore

extension ChatLoomDrawnCard {
    public static func suggestPostHeader(_ data: ChatServicePayloads.SuggestpostHeader, size: CGSize, into card: inout Self) -> Bool {
        let attributes = data.attributes
        guard let header = placeText(attributes.header, centeredIn: size.width, y: 5, into: &card) else { return false }
        var rows: [(name: ChatDrawnSelectableText, nameSize: CGSize, value: ChatDrawnSelectableText, valueSize: CGSize)] = []
        for attribute in attributes.attributes {
            guard let nameSize = ChatLoomDrawnRecord.measured(attribute.name), let valueSize = ChatLoomDrawnRecord.measured(attribute.value) else { return false }
            rows.append((attribute.name, nameSize, attribute.value, valueSize))
        }
        let maxLeft = rows.map(\.nameSize.width).max() ?? 0
        let maxRight = rows.map(\.valueSize.width).max() ?? 0
        let containerWidth = maxLeft + 6 + maxRight
        let container = CGPoint(x: (size.width - containerWidth) / 2, y: header.maxY + 5)
        var y: CGFloat = 0
        for row in rows {
            card.add(.text(row.name, CGPoint(x: container.x + maxLeft - row.nameSize.width, y: container.y + y)))
            card.add(.text(row.value, CGPoint(x: container.x + maxLeft + 6, y: container.y + y)))
            y += max(row.nameSize.height, row.valueSize.height) + 6
        }
        return true
    }

    public static func placeText(_ layout: ChatDrawnSelectableText, centeredIn width: CGFloat, y: CGFloat, into card: inout Self) -> CGRect? {
        guard let size = ChatLoomDrawnRecord.measured(layout) else { return nil }
        let frame = CGRect(x: centeredX(size.width, in: width), y: y, width: size.width, height: size.height)
        card.add(.text(layout, frame.origin))
        return frame
    }

    public static let tapEvent = "chatCard"

    public static func handleTap(_ name: String, _ arguments: [Value], owner: ChatLoomDrawnRows?) -> Bool {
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
