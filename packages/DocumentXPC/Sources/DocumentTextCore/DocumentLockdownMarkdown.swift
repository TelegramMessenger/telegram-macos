import Foundation
import DocumentRecords
import TelegramRust

public enum DocumentLockdownMarkdown {
    public static func sanitize(_ markdown: String, labels: DocumentMarkdownLockdown) -> String? {
        guard labels.isValid, markdown.utf16.count <= DocumentTextPolicy.maximumTextUnits else { return nil }
        var input: [UInt8] = []
        input.reserveCapacity(markdown.utf8.count + labels.imageWithAlt.utf8.count + labels.image.utf8.count + 12)
        input.append(counted: labels.imageWithAlt.utf8)
        input.append(counted: labels.image.utf8)
        input.append(counted: markdown.utf8)
        return bytes(telegram_document_text_inline(16, input, input.count)).map { String(decoding: $0, as: UTF8.self) }
    }

    static func bytes(_ answer: TelegramRustAnswer, maximum: Int = DocumentTextPolicy.maximumTextUnits * 4 + DocumentTextPolicy.maximumRuns * 4) -> [UInt8]? {
        guard answer.length <= maximum else {
            if let id = answer.object { _ = loom_bridge_free(id) }
            return nil
        }
        return answer.bytes
    }
}
