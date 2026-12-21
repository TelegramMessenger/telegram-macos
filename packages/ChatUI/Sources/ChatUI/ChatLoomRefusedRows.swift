import Foundation
import HostedRows
import ObjectiveC

final class ChatLoomRefusedRows {
    private struct Key: Equatable {
        let version: Int
        let width: CGFloat
        let palette: Int
    }

    private static var originalKey: UInt8 = 0

    private var keys: [AnyHashable: Key] = [:]
    private let replacements = NSMapTable<HostedRowItem, HostedRowItem>(keyOptions: .weakMemory, valueOptions: .weakMemory)

    static func version(_ item: HostedRowItem) -> Int {
        if let audio = item as? ChatCompactAttachmentItem, audio.kind == .voice { return ObjectIdentifier(audio).hashValue }
        guard let row = item as? ChatHistoryMessageRow else { return 0 }
        return row.messages.reduce(0) { $0 &* 31 &+ Int($1.stableVersion) &+ Int(truncatingIfNeeded: $1.id.id) }
    }

    @discardableResult
    func record(_ item: HostedRowItem, width: CGFloat, palette: Int) -> Bool {
        let key = Key(version: Self.version(item), width: width, palette: palette)
        return keys.updateValue(key, forKey: item.stableId) != key
    }

    func resolve(_ list: [HostedRowItem], width: CGFloat, palette: Int, isCompact: (HostedRowItem) -> Bool,
                 fallback: (HostedRowItem) -> HostedRowItem?) -> [HostedRowItem] {
        guard !keys.isEmpty else { return list }
        let resolved: [HostedRowItem] = list.map { listed in
            let item = objc_getAssociatedObject(listed, &Self.originalKey) as? HostedRowItem ?? listed
            guard keys[item.stableId] == Key(version: Self.version(item), width: width, palette: palette), isCompact(item) else { return item }
            if let cached = replacements.object(forKey: item) { return cached }
            guard let replacement = fallback(item) else { return item }
            replacements.setObject(replacement, forKey: item)
            objc_setAssociatedObject(replacement, &Self.originalKey, item, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            return replacement
        }
        let live = Set(list.map { (objc_getAssociatedObject($0, &Self.originalKey) as? HostedRowItem ?? $0).stableId })
        if keys.count > live.count || keys.keys.contains(where: { !live.contains($0) }) {
            keys = keys.filter { live.contains($0.key) }
        }
        return resolved
    }
}
