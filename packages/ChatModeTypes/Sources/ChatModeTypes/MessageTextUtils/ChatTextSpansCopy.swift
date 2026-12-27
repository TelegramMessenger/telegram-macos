import Foundation
import ChatInputText
import LoomCore
import LoomUI; import PlatformServices; import FoundationUtils
import TelegramCore
import TelegramRust

extension ChatTextSpans: ChatTextValue {
    public static let linkKey = "NSLink"

    public var linkRuns: [(range: NSRange, value: Any)] {
        let length = (string as NSString).length
        return links.filter { $0.range.length > 0 && NSMaxRange($0.range) <= length }.sorted { $0.range.location < $1.range.location }.map { ($0.range, $0.value) }
    }

    public var dateRuns: [(range: NSRange, data: TextViewFormattedDateData)] {
        let length = (string as NSString).length
        return marks.compactMap { range, mark in
            guard NSMaxRange(range) <= length, case let .formattedDate(data) = mark else { return nil }
            return (range, data)
        }
    }

    public var markKeys: Set<String> {
        let length = (string as NSString).length
        var keys: Set<String> = []
        if links.contains(where: { NSMaxRange($0.range) <= length }) { keys.insert(ChatTextSpans.linkKey) }
        for (range, mark) in marks where NSMaxRange(range) <= length {
            switch mark {
            case .textUrl: keys.insert(TextInputAttributes.textUrl.rawValue)
            case .textMention: keys.insert(TextInputAttributes.textMention.rawValue)
            case .monospace, .pre: keys.insert(TextInputAttributes.monospace.rawValue)
            case .bold: keys.insert(TextInputAttributes.bold.rawValue)
            case .italic: keys.insert(TextInputAttributes.italic.rawValue)
            case .strikethrough: keys.formUnion([.strikethroughStyle, TextInputAttributes.strikethrough].map(\.rawValue))
            case .underline: keys.insert(TextInputAttributes.underline.rawValue)
            case .spoiler: keys.insert(TextInputAttributes.spoiler.rawValue)
            case .formattedDate: keys.insert(TextInputAttributes.formattedDate.rawValue)
            case .quote: break
            }
        }
        if blockStyle != nil {
            for block in blocks where NSMaxRange(block.range) <= length {
                keys.insert(TextInputAttributes.quote.rawValue)
                if case .pre = block.mark { keys.insert(TextInputAttributes.code.rawValue) }
            }
        }
        for emoji in emojis where NSMaxRange(emoji.range) <= length {
            keys.formUnion([TextInputAttributes.customEmoji.rawValue, TextInputAttributes.embedded.rawValue])
            if emoji.spoken != nil { keys.insert(SpokenText.spokenTextAttribute.rawValue) }
        }
        return keys
    }

    public var substitutions: [(range: NSRange, original: String)] {
        let length = (string as NSString).length
        return emojis.filter { $0.range.length > 0 && NSMaxRange($0.range) <= length && !$0.text.isEmpty }
            .sorted { $0.range.location < $1.range.location }.map { ($0.range, $0.text) }
    }

    public func color(at index: Int) -> PlatformColor? {
        index >= 0 && index < (string as NSString).length ? ink(at: index) : nil
    }

    public var spoken: String {
        let length = (string as NSString).length
        return SpokenText.spokenText(string, embedded: emojis.filter { NSMaxRange($0.range) <= length }.map { ($0.range, $0.spoken) })
    }
    private func runRange(at index: Int) -> NSRange {
        let length = (string as NSString).length
        var lower = 0
        var upper = length
        func bound(_ value: Int) {
            if value <= index { lower = max(lower, value) } else { upper = min(upper, value) }
        }
        func bound(_ range: NSRange) {
            bound(range.location)
            bound(NSMaxRange(range))
        }
        marks.forEach { bound($0.range) }
        links.forEach { bound($0.range) }
        emojis.forEach { bound($0.range) }
        spans.rich.runs.forEach { bound($0.range) }
        if blockStyle != nil { blocks.forEach { bound($0.range) } }
        return NSRange(location: lower, length: max(0, upper - lower))
    }

    public func link(at index: Int) -> (value: Any, range: NSRange)? {
        links.last { NSLocationInRange(index, $0.range) }.map { ($0.value, runRange(at: index)) }
    }

    public func textUrl(at index: Int) -> String? {
        for (range, mark) in marks.reversed() where NSLocationInRange(index, range) {
            if case let .textUrl(url) = mark { return url }
        }
        return nil
    }

    public func formattedDate(at index: Int) -> (data: TextViewFormattedDateData, range: NSRange)? {
        for (range, mark) in marks.reversed() where NSLocationInRange(index, range) {
            if case let .formattedDate(data) = mark { return (data, runRange(at: index)) }
        }
        return nil
    }

    public func quoteRange(at index: Int) -> NSRange? {
        guard blockStyle != nil else { return nil }
        return blocks.last { NSLocationInRange(index, $0.range) && NSMaxRange($0.range) <= (string as NSString).length }?.range
    }

    public func substitutionRange(at index: Int) -> NSRange? {
        func rest(_ range: NSRange) -> NSRange { NSRange(location: index, length: NSMaxRange(range) - index) }
        if let emoji = emojis.first(where: { NSLocationInRange(index, $0.range) }) { return rest(emoji.range) }
        for (range, mark) in marks where NSLocationInRange(index, range) {
            if case .formattedDate = mark { return rest(range) }
        }
        return nil
    }

    public func copy(_ range: NSRange, trims: Bool, linkURL: (Any) -> String?) -> ChatTextCopy? {
        copy(string, range: range, trims: trims, linkURL: linkURL)
    }
}

extension ChatTextSpans {
    public func copy(_ shown: String, range: NSRange, trims: Bool = true, linkURL: (Any) -> String?) -> ChatTextCopy? {
        let source = string as NSString
        guard source.isEqual(to: shown), range.location >= 0, NSMaxRange(range) <= source.length else { return nil }
        let fragment = trims ? ChatTextCopy.trimmed(source.substring(with: range)) : source.substring(with: range)
        let length = (fragment as NSString).length
        let window = NSRange(location: range.location + (trims ? ChatTextCopy.leadingTrimmed(source, range: range) : 0), length: length)
        guard NSMaxRange(window) <= NSMaxRange(range) else { return nil }
        let kept = source.substring(with: window)
        guard (trims ? ChatTextCopy.separated(kept) : kept) == fragment else { return nil }
        return copySelection(window, fragment: fragment, linkURL: linkURL)
    }

    private func copySelection(_ window: NSRange, fragment: String, linkURL: (Any) -> String?) -> ChatTextCopy? {
        let source = string as NSString
        var input: [UInt8] = []
        func put32(_ v: Int) {
            let u = UInt32(v)
            input.append(UInt8(truncatingIfNeeded: u)); input.append(UInt8(truncatingIfNeeded: u >> 8))
            input.append(UInt8(truncatingIfNeeded: u >> 16)); input.append(UInt8(truncatingIfNeeded: u >> 24))
        }
        func putUTF16(_ s: String) {
            let units = Array(s.utf16); put32(units.count)
            for u in units { input.append(UInt8(truncatingIfNeeded: u)); input.append(UInt8(truncatingIfNeeded: u >> 8)) }
        }
        var urls: [String] = [], urlIds: [String: Int] = [:], mentions: [Int64] = [], mentionIds: [Int64: Int] = [:], langs: [String] = [], langIds: [String: Int] = [:]
        func urlId(_ u: String) -> Int { if let i = urlIds[u] { return i }; let i = urls.count; urls.append(u); urlIds[u] = i; return i }
        func mentionId(_ m: Int64) -> Int { if let i = mentionIds[m] { return i }; let i = mentions.count; mentions.append(m); mentionIds[m] = i; return i }
        func langId(_ l: String) -> Int { if let i = langIds[l] { return i }; let i = langs.count; langs.append(l); langIds[l] = i; return i }
        var encoded: [(UInt8, Int, Int, Int)] = []
        encoded.reserveCapacity(marks.count + blocks.count + links.count + spans.rich.runs.count + emojis.count)
        func add(_ kind: UInt8, _ range: NSRange, _ payload: Int = 0) {
            guard range.location >= 0, range.length >= 0 else { return }
            encoded.append((kind, range.location, NSMaxRange(range), payload))
        }
        for (range, mark) in marks {
            switch mark {
            case .bold: add(0, range); case .italic: add(1, range); case .strikethrough: add(2, range)
            case .underline: add(3, range); case .spoiler: add(4, range); case .monospace, .pre: add(5, range)
            case let .textUrl(url): add(6, range, urlId(url))
            case let .textMention(peerId): add(7, range, mentionId(peerId.id._internalGetInt64Value()))
            case .quote, .formattedDate: add(11, range)
            }
        }
        if blockStyle != nil {
            for block in blocks {
                switch block.mark {
                case let .pre(language): add(8, block.range, langId(language ?? ""))
                case let .quote(collapsable): add(9, block.range, collapsable ? 1 : 0)
                default: break
                }
            }
        }
        for link in links {
            if NSMaxRange(link.range) <= source.length, let url = linkURL(link.value) { add(10, link.range, urlId(url)) } else { add(11, link.range) }
        }
        for run in spans.rich.runs { add(11, run.range) }
        let emojiInfo: [(text: String, fileId: Int64, file: TelegramMediaFile?, replaces: Bool)] = emojis.enumerated().map { index, emoji in
            let info: (String, Int64, TelegramMediaFile?, Bool)
            if case let .attribute(attribute) = emoji.sticker.source {
                info = (attribute.emoji, attribute.fileId, attribute.file, true)
            } else {
                info = (emoji.text, emoji.fileId, nil, false)
            }
            add(info.3 ? 13 : 12, emoji.range, index)
            return info
        }
        input.reserveCapacity(32 + (source.length + fragment.utf16.count) * 2 + encoded.count * 13)
        putUTF16(string); put32(window.location); putUTF16(fragment)
        put32(urls.count); for u in urls { put32(u.utf8.count); input.append(contentsOf: u.utf8) }
        put32(emojiInfo.count); for info in emojiInfo { putUTF16(info.replaces ? info.text : "") }
        put32(encoded.count)
        for (k, lo, hi, p) in encoded { input.append(k); put32(lo); put32(hi); put32(p) }
        guard let bytes = telegram_selection_copy(0, input, input.count).bytes else { return nil }
        var c = 0
        func next32() -> Int? {
            guard bytes.count - c >= 4 else { return nil }
            let v = UInt32(bytes[c]) | (UInt32(bytes[c + 1]) << 8) | (UInt32(bytes[c + 2]) << 16) | (UInt32(bytes[c + 3]) << 24)
            c += 4; return Int(v)
        }
        guard let len = next32(), bytes.count - c >= len else { return nil }
        let text = String(decoding: bytes[c ..< c + len], as: UTF8.self); c += len
        guard let count = next32() else { return nil }
        var attributes: [ChatTextInputAttribute] = []; attributes.reserveCapacity(count)
        for _ in 0 ..< count {
            guard c < bytes.count else { return nil }
            let kind = bytes[c]; c += 1
            guard let lo = next32(), let hi = next32(), let p = next32(), lo <= hi else { return nil }
            let r = lo ..< hi
            switch kind {
            case 0: attributes.append(.bold(r)); case 1: attributes.append(.italic(r)); case 2: attributes.append(.strikethrough(r))
            case 3: attributes.append(.underline(r)); case 4: attributes.append(.spoiler(r)); case 5: attributes.append(.code(r))
            case 6: guard p < urls.count else { return nil }; attributes.append(.url(r, urls[p]))
            case 7: guard p < mentions.count else { return nil }; attributes.append(.uid(r, mentions[p]))
            case 8: guard p < langs.count else { return nil }; attributes.append(.pre(r, langs[p]))
            case 9: attributes.append(.quote(r, p != 0))
            case 12: guard p < emojiInfo.count else { return nil }; let e = emojiInfo[p]; attributes.append(.animated(r, e.text, e.fileId, e.file, nil))
            default: return nil
            }
        }
        return c == bytes.count ? ChatTextCopy(text: text, attributes: attributes) : nil
    }
}
