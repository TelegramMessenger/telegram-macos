import Foundation
import CommonCrypto

public struct LoomStoreNamespace: Hashable, CustomStringConvertible {
    public enum Kind: String, CaseIterable {
        case app
        case override
        case widget
        case document
    }

    public static let idLength = Int(CC_SHA256_DIGEST_LENGTH)

    public let kind: Kind
    public let label: String
    public let id: Data

    private init(kind: Kind, parts: [String]) {
        self.kind = kind
        self.label = LoomStoreNamespace.cleanLabel(parts.first ?? "")
        var input = Data("loom-store-v1".utf8)
        for part in [kind.rawValue] + parts {
            let bytes = Data(part.utf8)
            var length = UInt32(bytes.count).bigEndian
            input.append(Data(bytes: &length, count: 4))
            input.append(bytes)
        }
        var digest = [UInt8](repeating: 0, count: LoomStoreNamespace.idLength)
        let bytes = [UInt8](input)
        _ = CC_SHA256(bytes, CC_LONG(bytes.count), &digest)
        self.id = Data(digest)
    }

    init(kind: Kind, label: String, id: Data) {
        self.kind = kind
        self.label = LoomStoreNamespace.cleanLabel(label)
        self.id = id
    }

    public static func app(screen id: String) -> LoomStoreNamespace {
        LoomStoreNamespace(kind: .app, parts: [id])
    }

    public static func override(screen id: String, signer: String) -> LoomStoreNamespace {
        LoomStoreNamespace(kind: .override, parts: [id, signer])
    }

    public enum Publisher: Equatable {
        case signer(String)
        case content(hash: String, scope: String)

        var parts: [String] {
            switch self {
            case let .signer(fingerprint): return ["sig", fingerprint]
            case let .content(hash, scope): return ["hash", hash, scope]
            }
        }
    }

    public static func widget(id: String, publisher: Publisher) -> LoomStoreNamespace {
        LoomStoreNamespace(kind: .widget, parts: [id] + publisher.parts)
    }

    public static func document(id: String, publisher: Publisher) -> LoomStoreNamespace {
        LoomStoreNamespace(kind: .document, parts: [id] + publisher.parts)
    }

    public var isUntrusted: Bool { kind == .widget || kind == .document }

    static let maxLabel = 128

    static func cleanLabel(_ label: String) -> String {
        guard !label.utf8.isEmpty else { return "" }
        if LoomStoreKey.isValid(label, maxBytes: maxLabel) { return label }
        return filteredLabel(label)
    }

    private static func filteredLabel(_ label: String) -> String {
        var out = String.UnicodeScalarView()
        out.reserveCapacity(min(maxLabel, label.utf8.count))
        var bytes = 0
        for scalar in label.unicodeScalars {
            guard LoomStoreKey.isValidScalar(scalar) else { continue }
            let n = scalar.value < 128 ? 1 : String(scalar).utf8.count
            guard bytes + n <= maxLabel else { break }
            bytes += n
            out.append(scalar)
        }
        return String(out)
    }

    public static func == (a: LoomStoreNamespace, b: LoomStoreNamespace) -> Bool { a.id == b.id }
    public func hash(into h: inout Hasher) { h.combine(id) }

    public var description: String { "\(kind.rawValue):\(label)" }
}
