import TelegramCore

package enum ArticleIdentifiers {
    package static func encodeMediaId(_ id: EngineMedia.Id?) -> String {
        guard let id else { return "" }
        return "\(id.namespace):\(id.id)"
    }

    package static func decodeMediaId(_ raw: String) -> EngineMedia.Id? {
        guard !raw.isEmpty else { return nil }
        let parts = raw.split(separator: ":", maxSplits: 1)
        guard parts.count == 2, let ns = Int32(parts[0]), let id = Int64(parts[1]) else { return nil }
        return EngineMedia.Id(namespace: ns, id: id)
    }
}
