import Foundation
import InputView

struct ChatInputDictationInsertion {
    private let text: Updated_ChatTextInputState
    private let selection: Range<Int>
    private let inherits: (ChatTextInputAttribute) -> Bool
    private let consumedTranscript: String

    init(text: Updated_ChatTextInputState, selection: Range<Int>, consumedTranscript: String = "", excludingAttribute: @escaping (ChatTextInputAttribute) -> Bool = { _ in false }) {
        self.text = text
        self.selection = selection.clamped(to: 0 ..< text.length)
        self.inherits = { !excludingAttribute($0) }
        self.consumedTranscript = consumedTranscript
    }

    var start: Int { selection.lowerBound }

    private func fragment(_ transcript: String) -> String {
        let remainder = ChatInputDictationText.remainder(transcript, after: consumedTranscript)
        let units = text.string as NSString
        return ChatInputDictationText.insertion(prefix: units.substring(to: start), transcript: remainder, suffix: units.substring(from: selection.upperBound))
    }

    func compose(_ transcript: String) -> (text: Updated_ChatTextInputState, selection: Range<Int>) {
        let insertion = Updated_ChatTextInputState(string: fragment(transcript))
        var result = text
        if insertion.length == 0 {
            result.selectionRange = selection
        } else {
            result = start > 0 ? text.replacing(selection, with: insertion, inheritingAt: start - 1, where: inherits) : text.replacing(selection, with: insertion)
            let cursor = start + insertion.length
            result.selectionRange = cursor ..< cursor
        }
        return (result, result.selectionRange)
    }

    func insertedRange(_ transcript: String) -> NSRange { NSRange(location: start, length: fragment(transcript).utf16.count) }
}

struct ChatDictationHeightHold {
    private(set) var floor: CGFloat = 0

    init() {}

    mutating func measure(_ height: CGFloat, minimum: CGFloat, maximum: CGFloat, rewriteFloor: CGFloat,
                          transcribing: Bool, document: ChatInputDocumentHost? = nil) -> (natural: CGFloat, height: CGFloat) {
        let plan = ChatInputRootPlanner.shared.resolve("fitComposerText", [
            loomD(height), loomD(minimum), loomD(maximum), loomD(floor), loomD(rewriteFloor), .bool(transcribing)
        ], document: document)
        if let held = plan["hold"]?.asDouble { floor = CGFloat(held) }
        return (plan["natural"]?.asDouble.map { CGFloat($0) } ?? height, plan["height"]?.asDouble.map { CGFloat($0) } ?? height)
    }

    mutating func release() { floor = 0 }
}

enum ChatInputDictationText {
    static func changedCharacters(from old: String, to new: String, limit: Int = 640_000) -> [NSRange] {
        let before = Array(old)
        let after = Array(new)
        var prefix = 0
        while prefix < before.count, prefix < after.count, before[prefix] == after[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < before.count - prefix, suffix < after.count - prefix, before[before.count - 1 - suffix] == after[after.count - 1 - suffix] {
            suffix += 1
        }
        let removed = Array(before[prefix ..< before.count - suffix])
        let added = Array(after[prefix ..< after.count - suffix])
        var changed = [Bool](repeating: true, count: added.count)
        if !removed.isEmpty, !added.isEmpty, removed.count * added.count <= limit {
            let width = added.count + 1
            var table = [UInt16](repeating: 0, count: (removed.count + 1) * width)
            for i in stride(from: removed.count - 1, through: 0, by: -1) {
                for j in stride(from: added.count - 1, through: 0, by: -1) {
                    table[i * width + j] = removed[i] == added[j] ? table[(i + 1) * width + j + 1] &+ 1 : max(table[(i + 1) * width + j], table[i * width + j + 1])
                }
            }
            var i = 0, j = 0
            while i < removed.count, j < added.count {
                if removed[i] == added[j] {
                    changed[j] = false
                    i += 1
                    j += 1
                } else if table[(i + 1) * width + j] >= table[i * width + j + 1] {
                    i += 1
                } else {
                    j += 1
                }
            }
        }
        var ranges: [NSRange] = []
        var offset = String(after[0 ..< prefix]).utf16.count
        for (index, character) in added.enumerated() {
            let length = String(character).utf16.count
            if changed[index] {
                if let last = ranges.last, NSMaxRange(last) == offset {
                    ranges[ranges.count - 1].length += length
                } else {
                    ranges.append(NSRange(location: offset, length: length))
                }
            }
            offset += length
        }
        return ranges
    }

    static func enhanceableText(_ segment: String) -> String? {
        let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = trimmed.split(whereSeparator: { $0.isWhitespace }).count
        guard words >= 2, trimmed.utf16.count <= 4096 else { return nil }
        return trimmed
    }

    static func replacingSegment(_ text: Updated_ChatTextInputState, range: NSRange, with improved: String) -> (text: Updated_ChatTextInputState, range: NSRange)? {
        guard range.location >= 0, range.length > 0, NSMaxRange(range) <= text.length else { return nil }
        let segment = (text.string as NSString).substring(with: range)
        let core = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        let replacement = improved.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !core.isEmpty, !replacement.isEmpty, replacement != core else { return nil }
        let leading = String(segment.prefix(while: { $0.isWhitespace })).utf16.count
        let trailing = String(segment.reversed().prefix(while: { $0.isWhitespace })).utf16.count
        let coreStart = range.location + leading
        let result = text.replacingCharacters(in: coreStart ..< NSMaxRange(range) - trailing, with: replacement)
        return (result, NSRange(location: range.location, length: leading + replacement.utf16.count + trailing))
    }

    static func selection(_ selection: Range<Int>, afterReplacing range: NSRange, length: Int) -> Range<Int> {
        let delta = length - range.length
        if selection.lowerBound >= NSMaxRange(range) { return (selection.lowerBound + delta) ..< (selection.upperBound + delta) }
        if selection.upperBound <= range.location { return selection }
        let caret = range.location + length
        return caret ..< caret
    }

    static func sessionRange(_ inserted: NSRange, from sessionStart: Int?) -> NSRange {
        guard let sessionStart, sessionStart <= inserted.location else { return inserted }
        return NSRange(location: sessionStart, length: NSMaxRange(inserted) - sessionStart)
    }

    private static let opening: Set<Character> = ["(", "[", "{", "«", "“", "‘", "\"", "'", "@", "#", "/"]
    private static let closing: Set<Character> = [".", ",", "!", "?", ";", ":", ")", "]", "}", "»", "”", "’", "…"]
    private static let primaryRegion: [String: String] = [
        "en": "us", "es": "es", "pt": "br", "zh": "cn", "ar": "sa", "uk": "ua", "ja": "jp", "ko": "kr",
        "sv": "se", "da": "dk", "he": "il", "el": "gr", "cs": "cz", "hi": "in", "vi": "vn", "ms": "my",
        "ca": "es", "nb": "no", "yue": "cn", "wuu": "cn", "fa": "ir", "kk": "kz", "et": "ee"
    ]
    private static let languageAliases: [String: String] = ["no": "nb", "tl": "fil", "iw": "he"]

    static func insertion(prefix: String, transcript: String, suffix: String) -> String {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        var result = trimmed
        if let last = prefix.last, !last.isWhitespace, !opening.contains(last), let first = trimmed.first, !closing.contains(first) {
            result = " " + result
        }
        if let first = suffix.first, !first.isWhitespace, !closing.contains(first) { result += " " }
        return result
    }

    static func remainder(_ transcript: String, after consumed: String) -> String {
        if transcript.hasPrefix(consumed) { return String(transcript.dropFirst(consumed.count)) }
        let previous = consumed.split(whereSeparator: { $0.isWhitespace })
        let current = transcript.split(whereSeparator: { $0.isWhitespace })
        guard !previous.isEmpty, current.count >= previous.count else { return "" }
        let last = current[previous.count - 1], prior = previous[previous.count - 1]
        let boundary = last.hasPrefix(prior) ? transcript.index(last.startIndex, offsetBy: prior.count) : last.endIndex
        return String(transcript[boundary...])
    }

    static func join(_ head: String, _ tail: String) -> String {
        guard let last = head.last, let first = tail.first else { return head + tail }
        if last.isWhitespace || first.isWhitespace || closing.contains(first) || opening.contains(last) { return head + tail }
        return head + " " + tail
    }

    static func resolveLocale(preferred: [String], supported: [String]) -> String? {
        let normalized = supported.map { (original: $0, key: normalize($0)) }
        for key in preferred.map(normalize) {
            if let exact = normalized.first(where: { $0.key == key }) { return exact.original }
            let parts = key.split(separator: "-")
            guard let first = parts.first else { continue }
            let language = String(first)
            let matches = normalized.filter { $0.key == language || $0.key.hasPrefix(language + "-") }
            if matches.isEmpty { continue }
            if parts.count > 1, let region = parts.last, let match = matches.first(where: { $0.key.hasSuffix("-" + region) }) {
                return match.original
            }
            let primary = language + "-" + (primaryRegion[language] ?? language)
            return matches.first { $0.key == primary }?.original ?? matches.map(\.original).min()
        }
        return nil
    }

    static func resolveLanguage(_ codes: [String], preferred: [String], supported: [String]) -> String? {
        let variants = codes.map(normalize).flatMap { [$0, languageAliases[$0]].compactMap { $0 } }
        let candidates = variants.flatMap { variant in
            variant.contains("-") ? [variant] : preferred.filter { languageCode(of: $0) == languageCode(of: variant) } + [variant]
        }
        return resolveLocale(preferred: candidates, supported: supported)
    }

    static func flag(for identifier: String) -> String? {
        let parts = normalize(identifier).split(separator: "-").dropFirst()
        guard let region = parts.last(where: { $0.count == 2 && $0.allSatisfy({ $0 >= "a" && $0 <= "z" }) }) else { return nil }
        return String(String.UnicodeScalarView(region.uppercased().unicodeScalars.compactMap { Unicode.Scalar(127397 + $0.value) }))
    }

    static func automaticLocales(preferred: [String], supported: [String], limit: Int) -> [String] {
        var result: [String] = [], languages = Set<String>()
        for identifier in preferred {
            guard result.count < limit else { break }
            guard let resolved = resolveLocale(preferred: [identifier], supported: supported) else { continue }
            if languages.insert(languageCode(of: resolved)).inserted { result.append(resolved) }
        }
        return result
    }

    static func preferences(chatLanguage: String?, system: [String]) -> [String] {
        guard let chatLanguage, !chatLanguage.isEmpty else { return system }
        let language = languageCode(of: chatLanguage)
        let regional = system.first(where: { languageCode(of: $0) == language }) ?? chatLanguage
        return [regional] + system
    }

    static func languageCode(of identifier: String) -> String {
        let key = normalize(identifier)
        let language = key.split(separator: "-").first.map(String.init) ?? key
        return language.uppercased()
    }

    static func score(stability: Double, confidence: Double?, priority: Int) -> Double {
        (confidence.map { stability * 0.5 + $0 * 0.5 } ?? stability) + (priority == 0 ? 0.04 : 0)
    }

    private static func normalize(_ identifier: String) -> String {
        let base = identifier.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? identifier
        return base.replacingOccurrences(of: "_", with: "-").lowercased()
    }
}

struct ChatInputDictationStability {
    private var total: Double = 0
    private var samples: Int = 0

    init() {}

    var value: Double { samples == 0 ? 0.5 : total / Double(samples) }

    mutating func update(previous: String, current: String) {
        let old = ChatInputDictationStability.words(previous)
        let new = ChatInputDictationStability.words(current)
        let compared = min(old.count - 1, new.count)
        guard compared > 0 else { return }
        var kept = 0
        while kept < compared, old[kept] == new[kept] { kept += 1 }
        total += Double(kept) / Double(compared)
        samples += 1
    }

    private static func words(_ text: String) -> [String] {
        return text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }
}
