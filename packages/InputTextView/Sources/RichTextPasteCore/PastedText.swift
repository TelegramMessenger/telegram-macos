import Foundation
import TelegramRust

public struct PastedTextAttachment: Equatable {
    public let data: Data
    public let filename: String
    public init(data: Data, filename: String) { (self.data, self.filename) = (data, filename) }
}

public struct PastedTextRun: Equatable {
    public let text: String
    public let isBold, isItalic, isMonospaced: Bool
    public let link: String?
    public let underline, strikethrough: Int?
    public let attachment: PastedTextAttachment?

    public init(text: String, isBold: Bool = false, isItalic: Bool = false, isMonospaced: Bool = false, link: String? = nil, underline: Int? = nil, strikethrough: Int? = nil, attachment: PastedTextAttachment? = nil) {
        (self.text, self.isBold, self.isItalic, self.isMonospaced, self.link, self.underline, self.strikethrough, self.attachment) = (text, isBold, isItalic, isMonospaced, link, underline, strikethrough, attachment)
    }
}

public struct PastedText: Equatable {
    public enum Style: Equatable {
        case bold(Range<Int>), italic(Range<Int>), code(Range<Int>), strikethrough(Range<Int>), underline(Range<Int>), url(Range<Int>, String)
    }

    public let text: String
    public let styles: [Style]
    public let attachments: [PastedTextAttachment]

    public init(runs: [PastedTextRun]) {
        var input: [UInt8] = []
        input.reserveCapacity(8 + runs.count * 24)
        Self.put(UInt64(runs.count), &input)
        for (index, run) in runs.enumerated() {
            input.append((run.isBold ? 1 : 0) | (run.isItalic ? 2 : 0) | (run.isMonospaced ? 4 : 0) | ((run.underline ?? 0) != 0 ? 8 : 0) | ((run.strikethrough ?? 0) != 0 ? 16 : 0) | (run.link != nil ? 32 : 0) | (run.attachment != nil ? 64 : 0))
            Self.put(run.text, &input)
            if let link = run.link { Self.put(link, &input) }
            if run.attachment != nil { Self.put(UInt64(index), &input) }
        }
        (text, styles, attachments) = telegram_text_paste(0, input, input.count).bytes.flatMap { Self.decode($0, runs: runs) } ?? ("", [], [])
    }

    public static func isSelfReferential(label: String, url: String) -> Bool {
        var input: [UInt8] = [], out: [UInt8] = [0]
        put(label, &input); put(url, &input)
        return telegram_text_paste_self_ref(0, input, input.count, &out, 1) == TELEGRAM_RUST_DONE && out[0] != 0
    }

    private static func put(_ value: UInt64, _ out: inout [UInt8]) { for shift in stride(from: 0, to: 64, by: 8) { out.append(UInt8(truncatingIfNeeded: value >> shift)) } }
    private static func put(_ value: String, _ out: inout [UInt8]) { put(UInt64(value.utf8.count), &out); out.append(contentsOf: value.utf8) }

    private static func decode(_ bytes: [UInt8], runs: [PastedTextRun]) -> (String, [Style], [PastedTextAttachment])? {
        var cursor = 0
        func nextInt() -> Int? {
            guard bytes.count - cursor >= 8 else { return nil }
            let value = (0 ..< 8).reduce(UInt64(0)) { $0 | UInt64(bytes[cursor + $1]) << ($1 * 8) }
            cursor += 8; return Int(exactly: value)
        }
        func nextString() -> String? {
            guard let count = nextInt(), count >= 0, count <= bytes.count - cursor else { return nil }
            defer { cursor += count }; return String(decoding: bytes[cursor ..< cursor + count], as: UTF8.self)
        }
        guard let text = nextString(), let styleCount = nextInt() else { return nil }
        var styles: [Style] = [], attachments: [PastedTextAttachment] = []
        styles.reserveCapacity(styleCount)
        for _ in 0 ..< styleCount {
            guard cursor < bytes.count else { return nil }
            let kind = bytes[cursor]; cursor += 1
            guard let lower = nextInt(), let upper = nextInt(), lower <= upper else { return nil }
            let range = lower ..< upper
            switch kind {
            case 0: styles.append(.bold(range))
            case 1: styles.append(.italic(range))
            case 2: styles.append(.code(range))
            case 3: styles.append(.strikethrough(range))
            case 4: styles.append(.underline(range))
            case 5: guard let url = nextString() else { return nil }; styles.append(.url(range, url))
            default: return nil
            }
        }
        guard let count = nextInt() else { return nil }
        attachments.reserveCapacity(count)
        for _ in 0 ..< count {
            guard let idx = nextInt(), idx < runs.count, let item = runs[idx].attachment else { return nil }
            attachments.append(item)
        }
        return cursor == bytes.count ? (text, styles, attachments) : nil
    }
}
