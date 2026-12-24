import Postbox

package enum ArticleIdentifiers {
    package static func encodeMediaId(_ id: MediaId?) -> String {
        guard let id else { return "" }
        return "\(id.namespace):\(id.id)"
    }

    package static func decodeMediaId(_ raw: String) -> MediaId? {
        guard !raw.isEmpty else { return nil }
        let parts = raw.split(separator: ":", maxSplits: 1)
        guard parts.count == 2, let ns = Int32(parts[0]), let id = Int64(parts[1]) else { return nil }
        return MediaId(namespace: ns, id: id)
    }
}
