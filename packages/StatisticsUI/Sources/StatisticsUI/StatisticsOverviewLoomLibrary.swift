import Cocoa
import LoomCore
import TelegramTheme
import TGUIKit

enum StatisticsOverviewLoomLibrary {
    static func record(id: String, items: [ChannelOverviewItem], skeletonCount: Int) -> Value {
        let skeleton = skeletonCount > 0
        let placeholder = ChannelOverviewItem(title: "0", value: .initialize(string: "0"))
        let tiles = (skeleton ? Array(repeating: placeholder, count: skeletonCount) : items).enumerated().map { index, item in
            tile(index: index, item: item)
        }
        let rows: [Value] = stride(from: 0, to: tiles.count, by: 2).map { start in
            .record([
                "id": .int(start),
                "tiles": .list(Array(tiles[start..<min(start + 2, tiles.count)])),
            ])
        }
        let spoken = items.map { item in
            let name = TGUIKitAccessibility.spokenText(NSAttributedString(string: item.title))
            let value = TGUIKitAccessibility.spokenText(item.value)
            return "\(name): \(value)"
        }.joined(separator: ", ")
        return .record([
            "id": .string(id),
            "state": .string(skeleton ? "skeleton" : "overview"),
            "rows": .list(rows),
            "label": .string(skeleton ? L.voiceOver.commonLoading : L.channelStats.overview),
            "spoken": .string(spoken),
        ])
    }

    private static func tile(index: Int, item: ChannelOverviewItem) -> Value {
        var runs: [(String, NSColor?)] = []
        let string = item.value
        string.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: string.length), options: []) { value, range, _ in
            runs.append((string.attributedSubstring(from: range).string, value as? NSColor))
        }
        let value = runs.first?.0.trimmingCharacters(in: .whitespaces) ?? ""
        let detail = runs.dropFirst().map(\.0).joined().trimmingCharacters(in: .whitespaces)
        let colors = theme.colors
        let detailColor = runs.dropFirst().first?.1
        let tint: String
        if detailColor == colors.greenUI {
            tint = "green"
        } else if detailColor == colors.redUI {
            tint = "red"
        } else {
            tint = ""
        }
        return .record([
            "id": .int(index),
            "title": .string(item.title),
            "value": .string(value),
            "detail": .string(detail),
            "tint": .string(tint),
        ])
    }
}
