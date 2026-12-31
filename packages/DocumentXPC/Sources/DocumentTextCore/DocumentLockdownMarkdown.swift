import Foundation
import DocumentRecords
import TelegramRust

public enum DocumentLockdownMarkdown {
    public static func sanitize(_ markdown: String, labels: DocumentMarkdownLockdown) -> String? {
        guard labels.isValid, markdown.utf16.count <= DocumentTextPolicy.maximumTextUnits else { return nil }
        var input: [UInt8] = []
        func append(_ value: String) {
            DocumentTextBytes.appendU32(value.utf8.count, to: &input)
            input.append(contentsOf: value.utf8)
        }
        input.reserveCapacity(markdown.utf8.count + labels.imageWithAlt.utf8.count + labels.image.utf8.count + 12)
        append(labels.imageWithAlt)
        append(labels.image)
        append(markdown)
        for _ in 0...2 {
            guard let raw = bytes(telegram_document_text_inline(16, input, input.count)) else { return nil }
            var reader = DocumentTextBytes(bytes: raw)
            switch reader.u8() {
            case 0:
                return String(decoding: raw.dropFirst(), as: UTF8.self)
            case 1:
                while reader.offset < raw.count {
                    guard let address = reader.slice() else { return nil }
                    DocumentTextBytes.appendSlice(address, to: &input)
                    if let name = host(String(decoding: address, as: UTF8.self)) {
                        input.append(1)
                        append(name)
                    } else {
                        input.append(0)
                    }
                }
            default:
                return nil
            }
        }
        return nil
    }

    static func bytes(_ answer: TelegramRustAnswer, maximum: Int = DocumentTextPolicy.maximumTextUnits * 4 + DocumentTextPolicy.maximumRuns * 4 + 1) -> [UInt8]? {
        guard answer.length <= maximum else {
            if let id = answer.object { _ = loom_bridge_free(id) }
            return nil
        }
        return answer.bytes
    }

    public static func host(_ link: String) -> String? {
        guard let url = URL(string: link), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), let host = url.host, !host.isEmpty else {
            return nil
        }
        return host.lowercased().hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}
