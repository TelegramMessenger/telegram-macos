import Foundation
import DocumentRecords
import TextDetection
import TelegramRust

public enum DocumentInlineMarkdownParser {
    private typealias Entity = DocumentInlineMarkdown.Entity

    public static func parse(data: Data, arriving: Bool, display: Bool = true, lockdown: DocumentMarkdownLockdown? = nil) -> DocumentInlineMarkdown? {
        guard !data.isEmpty, data.count <= DocumentTextPolicy.maximumInputBytes else { return nil }
        let encoding: String.Encoding
        let bytes: Data
        if data.starts(with: [0xff, 0xfe]) {
            encoding = .utf16LittleEndian
            bytes = data.dropFirst(2)
        } else if data.starts(with: [0xfe, 0xff]) {
            encoding = .utf16BigEndian
            bytes = data.dropFirst(2)
        } else {
            encoding = .utf8
            bytes = data
        }
        guard let decoded = String(data: bytes, encoding: encoding) else { return nil }
        let source: String
        if let lockdown {
            guard let sanitized = DocumentLockdownMarkdown.sanitize(decoded, labels: lockdown) else { return nil }
            source = sanitized
        } else {
            source = decoded
        }
        guard source.utf8.count <= DocumentTextPolicy.maximumTextUnits || source.utf16.count <= DocumentTextPolicy.maximumTextUnits else { return nil }
        let flags: UInt64 = (arriving ? 1 : 0) | (display ? 2 : 0) | (lockdown == nil ? 4 : 0)
        guard let raw = telegram_document_text_inline(flags, source, source.utf8.count).bytes else { return nil }
        var reader = DocumentTextBytes(bytes: raw)
        guard let options = reader.u8(), options < 4, let body = reader.slice(), let count = reader.u32(), count <= body.count else { return nil }
        let text = options & 2 == 0 ? String(decoding: body, as: UTF8.self) : source
        var entities: [Entity] = []
        entities.reserveCapacity(min(count, DocumentTextPolicy.maximumRuns))
        for _ in 0 ..< count {
            guard let start = reader.u32(), let end = reader.u32(), start < end, let tag = reader.u8() else { return nil }
            let kind: Entity.Kind
            switch tag {
            case 0: kind = .Bold
            case 1: kind = .Italic
            case 2: kind = .Code
            case 3: kind = .Strikethrough
            case 4: kind = .Spoiler
            case 5: kind = .BlockQuote(isCollapsed: false)
            case 6: kind = .Pre(language: nil)
            case 7:
                guard let language = reader.slice() else { return nil }
                kind = .Pre(language: String(decoding: language, as: UTF8.self))
            case 8:
                guard let target = reader.slice() else { return nil }
                guard let url = translatedLink(String(decoding: target, as: UTF8.self)) else { continue }
                kind = .TextUrl(url: url)
            default: return nil
            }
            entities.append(Entity(range: start ..< end, type: kind))
        }
        guard reader.offset == raw.count else { return nil }
        let takenCount = entities.count
        lazy var length = text.utf16.count
        lazy var written = Array(text.utf16)
        lazy var lastCloser = written.lastIndex(of: 41) ?? -1
        for match in TextDetector.links(in: text) {
            let range = match.range
            guard !overlaps(entities, count: takenCount, range), let url = match.url, let safe = translatedLink(url) else { continue }
            if arriving, safe.lowercased().hasPrefix("tg:"), range.upperBound == length { continue }
            if arriving, url.lowercased().hasPrefix("tg:"), range.lowerBound >= 2,
               written[range.lowerBound - 2] == 93, written[range.lowerBound - 1] == 40,
               lastCloser < range.upperBound { continue }
            entities.append(Entity(range: range, type: .TextUrl(url: safe)))
            guard entities.count <= DocumentTextPolicy.maximumRuns else { return nil }
        }
        if lockdown != nil {
            entities.removeAll { if case .TextUrl = $0.type { return true }; return false }
        }
        let result = DocumentInlineMarkdown(text: text, entities: entities.sorted { $0.range.lowerBound < $1.range.lowerBound }, wantsPage: lockdown == nil && options & 1 != 0)
        return result.isValid ? result : nil
    }

    private static func translatedLink(_ written: String) -> String? {
        let lower = written.lowercased()
        guard lower.hasPrefix("tg://chat") || lower.hasPrefix("tg://user") else {
            return DocumentTextPolicy.safeLink(written)
        }
        let chat = lower.hasPrefix("tg://chat?id=")
        guard chat || lower.hasPrefix("tg://user?id=") else { return nil }
        let fields = lower.dropFirst(13).split(separator: "&", omittingEmptySubsequences: false)
        func number(_ value: Substring) -> Int64? {
            guard !value.isEmpty, value.count <= 18, value.utf8.allSatisfy({ (48...57).contains($0) }), let id = Int64(value), id > 0 else { return nil }
            return id
        }
        guard let packed = fields.first.flatMap(number), packed >> 35 < 1 << 24, fields.count <= (chat ? 2 : 1) else { return nil }
        let namespace = (packed >> 32) & 7
        let id = ((packed >> 35) << 32) | (packed & 0xffffffff)
        guard id > 0, namespace <= 2, chat || namespace == 0 else { return nil }
        var message: Int64?
        if fields.count == 2 {
            guard fields[1].hasPrefix("message="), let value = number(fields[1].dropFirst(8)), value <= Int32.max else { return nil }
            message = value
        }
        switch namespace {
        case 0:
            return chat ? "tg://openmessage?user_id=\(id)" + (message.map { "&message_id=\($0)" } ?? "") : "tg://user?id=\(id)"
        case 1:
            return "tg://openmessage?chat_id=\(id)" + (message.map { "&message_id=\($0)" } ?? "")
        default:
            return "tg://privatepost?channel=\(id)" + (message.map { "&post=\($0)" } ?? "")
        }
    }

    private static func overlaps(_ entities: [Entity], count: Int, _ range: Range<Int>) -> Bool {
        var low = 0
        var high = count
        while low < high {
            let middle = (low + high) / 2
            if entities[middle].range.upperBound > range.lowerBound {
                high = middle
            } else {
                low = middle + 1
            }
        }
        return low < count && entities[low].range.overlaps(range)
    }

    static let tableSeparator = try! NSRegularExpression(pattern: "^\\s*+(?:\\|\\s*+)?+:?-{3,}+:?\\s*+(?:\\|\\s*+:?-{3,}+:?\\s*+)+\\|?\\s*+$")

    public static func wantsPage(_ input: String) -> Bool { check(input, mode: 0) }

    public static func hasInlineFormula(_ line: Substring) -> Bool { check(String(line), mode: 1) }

    static func check(_ text: String, mode: UInt64) -> Bool {
        var result: UInt8 = 0
        return telegram_document_text_inline_check(mode, text, text.utf8.count, &result, 1) == TELEGRAM_RUST_DONE && result == 1
    }
}
