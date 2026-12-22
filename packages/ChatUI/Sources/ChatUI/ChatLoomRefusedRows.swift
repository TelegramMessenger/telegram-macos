import Foundation
import HostedRows

final class ChatLoomRefusedRows {
    private struct Refusal {
        let key: (version: Int, width: CGFloat, palette: Int)
        weak var replacement: ChatHistoryContentFallbackItem?
    }

    private var refusals: [AnyHashable: Refusal] = [:]

    static func version(_ item: HostedRowItem) -> Int {
        if let audio = item as? ChatCompactAttachmentItem, audio.kind == .voice { return ObjectIdentifier(audio).hashValue }
        guard let row = item as? ChatHistoryMessageRow else { return 0 }
        return row.messages.reduce(0) { $0 &* 31 &+ Int($1.stableVersion) &+ Int(truncatingIfNeeded: $1.id.id) }
    }

    @discardableResult
    func record(_ item: HostedRowItem, width: CGFloat, palette: Int) -> Bool {
        let key = (Self.version(item), width, palette)
        if let current = refusals[item.stableId], current.key == key { return false }
        refusals[item.stableId] = Refusal(key: key)
        return true
    }

    func resolve(_ list: [HostedRowItem], width: CGFloat, palette: Int,
                 fallback: (HostedRowItem, CGFloat) -> ChatHistoryContentFallbackItem?) -> [HostedRowItem] {
        guard !refusals.isEmpty else { return list }
        var stale = Set(refusals.keys)
        let resolved: [HostedRowItem] = list.map { listed in
            let item = (listed as? ChatHistoryContentFallbackItem)?.refusedItem ?? listed
            let id = item.stableId
            guard let refusal = refusals[id] else { return item }
            stale.remove(id)
            guard refusal.key == (Self.version(item), width, palette) else { return item }
            if let cached = refusal.replacement, cached.refusedItem === item { return cached }
            guard let replacement = fallback(item, width) else { return item }
            replacement.refusedItem = item
            refusals[id]?.replacement = replacement
            return replacement
        }
        for id in stale { refusals.removeValue(forKey: id) }
        return resolved
    }
}
