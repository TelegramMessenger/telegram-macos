import Foundation

enum ModelNames {
    static func sanitize(_ raw: String, fallback: String, maxBytes: Int) -> String {
        let leaf = raw.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
        let cleaned = leaf.components(separatedBy: .controlCharacters).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        let source = cleaned.isEmpty ? fallback : cleaned
        guard maxBytes > 0 else { return "" }
        if source.utf8.count <= maxBytes {
            return source
        }
        var bytes = source.utf8.prefix(maxBytes)
        while !bytes.isEmpty && String(bytes: bytes, encoding: .utf8) == nil {
            bytes = bytes.dropLast()
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    static func unique(_ raw: String, used: inout Set<String>, maxBytes: Int) throws -> String {
        let name = sanitize(raw, fallback: "clip_\(used.count)", maxBytes: maxBytes)
        guard !name.isEmpty else { throw ModelReaderError.tooComplex }
        if used.insert(name).inserted {
            return name
        }
        for number in 2 ... (used.count + 2) {
            let suffix = "_\(number)"
            guard suffix.utf8.count <= maxBytes else { break }
            let prefix = sanitize(name, fallback: "", maxBytes: maxBytes - suffix.utf8.count)
            let candidate = prefix + suffix
            if used.insert(candidate).inserted {
                return candidate
            }
        }
        throw ModelReaderError.tooComplex
    }
}
