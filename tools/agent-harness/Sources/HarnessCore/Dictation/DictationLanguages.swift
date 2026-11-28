import Carbon
import Foundation
import NaturalLanguage

public enum DictationLanguageText {
    static let opening: Set<Character> = ["(", "[", "{", "«", "“", "‘", "\"", "'", "@", "#", "/"]
    static let closing: Set<Character> = [".", ",", "!", "?", ";", ":", ")", "]", "}", "»", "”", "’", "…"]
    static let primaryRegion: [String: String] = [
        "en": "us", "es": "es", "pt": "br", "zh": "cn", "ar": "sa", "uk": "ua", "ja": "jp", "ko": "kr",
        "sv": "se", "da": "dk", "he": "il", "el": "gr", "cs": "cz", "hi": "in", "vi": "vn", "ms": "my",
        "ca": "es", "nb": "no", "yue": "cn", "wuu": "cn", "fa": "ir", "kk": "kz", "et": "ee"
    ]

    public static func join(_ head: String, _ tail: String) -> String {
        guard let last = head.last, let first = tail.first else {
            return head + tail
        }
        if last.isWhitespace || first.isWhitespace || closing.contains(first) || opening.contains(last) {
            return head + tail
        }
        return head + " " + tail
    }

    static func comparable(_ word: Substring) -> String {
        String(word).lowercased().trimmingCharacters(in: .punctuationCharacters.union(.symbols))
    }

    static func anchoredRemainder(_ transcript: String, after consumed: String) -> String? {
        let previous = consumed.split(whereSeparator: { $0.isWhitespace })
        let current = transcript.split(whereSeparator: { $0.isWhitespace })
        let keys = current.map(comparable)
        for length in stride(from: min(3, previous.count), through: 1, by: -1) {
            let anchor = previous.suffix(length).map(comparable)
            guard anchor.allSatisfy({ !$0.isEmpty }), length >= 2 || anchor[0].count >= 4 else {
                continue
            }
            var index = keys.count - length
            while index >= 0 {
                if Array(keys[index ..< index + length]) == anchor {
                    let end = index + length
                    guard end < current.count else {
                        return ""
                    }
                    return " " + current[end...].joined(separator: " ")
                }
                index -= 1
            }
        }
        return nil
    }

    public static func remainder(_ transcript: String, after consumed: String) -> String {
        if transcript.hasPrefix(consumed) {
            return String(transcript.dropFirst(consumed.count))
        }
        if let anchored = anchoredRemainder(transcript, after: consumed) {
            return anchored
        }
        let previous = consumed.split(whereSeparator: { $0.isWhitespace })
        let current = transcript.split(whereSeparator: { $0.isWhitespace })
        guard !previous.isEmpty, current.count >= previous.count else {
            return previous.isEmpty ? transcript : ""
        }
        let last = current[previous.count - 1]
        let boundary: String.Index
        if last.hasPrefix(previous[previous.count - 1]) {
            boundary = transcript.index(last.startIndex, offsetBy: previous[previous.count - 1].count)
        } else {
            boundary = last.endIndex
        }
        return String(transcript[boundary...])
    }

    public static func languageCode(of identifier: String) -> String {
        let key = normalize(identifier)
        return key.split(separator: "-").first.map(String.init) ?? key
    }

    public static func score(stability: Double, confidence: Double?, plausibility: Double?, priority: Int) -> Double {
        let bonus = priority == 0 ? 0.02 : 0
        return stability * 0.4 + (confidence ?? 0.5) * 0.3 + (plausibility ?? 0.5) * 0.3 + bonus
    }

    public static let plausibilityMinimum = 10

    public static func plausibility(_ text: String, language: String, among languages: [String]) -> Double? {
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        let constraints = Array(Set(languages)).map { NLLanguage(rawValue: $0) }
        guard letters >= plausibilityMinimum, constraints.count > 1 else {
            return nil
        }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = constraints
        recognizer.processString(text)
        let hypotheses = recognizer.languageHypotheses(withMaximum: constraints.count)
        return hypotheses[NLLanguage(rawValue: language)] ?? 0
    }

    public static func score(stability: Double, confidence: Double?, priority: Int) -> Double {
        let bonus = priority == 0 ? 0.04 : 0
        if let confidence {
            return stability * 0.5 + confidence * 0.5 + bonus
        }
        return stability + bonus
    }

    public static func resolveLocale(_ identifier: String, supported: [String]) -> String? {
        let normalized = supported.map { (original: $0, key: normalize($0)) }
        let key = normalize(identifier)
        if let match = normalized.first(where: { $0.key == key }) {
            return match.original
        }
        let parts = key.split(separator: "-").map(String.init)
        guard let language = parts.first, !language.isEmpty else {
            return nil
        }
        let candidates = normalized.filter { $0.key == language || $0.key.hasPrefix(language + "-") }
        if candidates.isEmpty {
            return nil
        }
        if parts.count > 1, let region = parts.last, let match = candidates.first(where: { $0.key.hasSuffix("-" + region) }) {
            return match.original
        }
        let primary = primaryRegion[language] ?? language
        if let match = candidates.first(where: { $0.key == language + "-" + primary }) {
            return match.original
        }
        return candidates.map(\.original).sorted().first
    }

    public static func words(_ text: String) -> [String] {
        text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }

    static func normalize(_ identifier: String) -> String {
        let base = identifier.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? identifier
        return base.replacingOccurrences(of: "_", with: "-").lowercased()
    }
}

public struct DictationStability: Equatable, Sendable {
    private var total: Double = 0
    private var samples = 0

    public init() {
    }

    public var value: Double {
        samples == 0 ? 0.5 : total / Double(samples)
    }

    public mutating func update(previous: String, current: String) {
        let old = DictationLanguageText.words(previous)
        let new = DictationLanguageText.words(current)
        let compared = min(old.count - 1, new.count)
        guard compared > 0 else {
            return
        }
        var kept = 0
        while kept < compared, old[kept] == new[kept] {
            kept += 1
        }
        total += Double(kept) / Double(compared)
        samples += 1
    }
}

public enum DictationLanguageCandidates {
    public static let parallel = 2
    public static let surveyed = 3

    public static func build(explicit: String?, last: String?, preferred: [String], keyboards: [String], supported: [String], equivalents: [String: String] = [:], limit: Int = surveyed) -> [String] {
        let wanted: [String]
        if let explicit, !explicit.isEmpty {
            wanted = [explicit]
        } else {
            wanted = (last.map { [$0] } ?? []) + preferred + keyboards
        }
        var result: [String] = []
        var languages = Set<String>()
        for identifier in wanted where result.count < limit {
            guard let resolved = equivalents[identifier].flatMap({ id in supported.first { DictationLanguageText.normalize($0) == DictationLanguageText.normalize(id) } }) ?? DictationLanguageText.resolveLocale(identifier, supported: supported) else {
                continue
            }
            if languages.insert(DictationLanguageText.languageCode(of: resolved)).inserted {
                result.append(resolved)
            }
        }
        return result
    }

    public static func ordered(_ locales: [String], last: String?) -> [String] {
        guard let last, let index = locales.firstIndex(where: { DictationLanguageText.languageCode(of: $0) == DictationLanguageText.languageCode(of: last) }), index > 0 else {
            return locales
        }
        var result = locales
        result.insert(result.remove(at: index), at: 0)
        return result
    }

    public static func title(_ locales: [String], in display: Locale = .current) -> String {
        var seen = Set<String>()
        let names = locales.compactMap { identifier -> String? in
            let code = DictationLanguageText.languageCode(of: identifier)
            guard seen.insert(code).inserted else {
                return nil
            }
            return display.localizedString(forLanguageCode: code)?.capitalized(with: display) ?? identifier
        }
        return names.joined(separator: ", ")
    }

    public static func keyboardLanguages() -> [String] {
        guard let list = TISCreateInputSourceList(nil, false)?.takeRetainedValue() as? [TISInputSource] else {
            return []
        }
        var result: [String] = []
        for source in list {
            guard let category = property(source, kTISPropertyInputSourceCategory) as? String, category == (kTISCategoryKeyboardInputSource as String) else {
                continue
            }
            if let languages = property(source, kTISPropertyInputSourceLanguages) as? [String], let first = languages.first, !result.contains(first) {
                result.append(first)
            }
        }
        return result
    }

    static func property(_ source: TISInputSource, _ key: CFString) -> AnyObject? {
        guard let pointer = TISGetInputSourceProperty(source, key) else {
            return nil
        }
        return Unmanaged<AnyObject>.fromOpaque(pointer).takeUnretainedValue()
    }
}

public struct DictationLanguageRace: Equatable, Sendable {
    public static let decisionDelay = 1_500 * DictationClock.millisecond
    public static let forcedDecisionDelay = 6_000 * DictationClock.millisecond
    public static let margin = 0.12

    public struct Candidate: Equatable, Sendable {
        public var locale: String
        public var priority: Int
        public var committed = ""
        public var volatile = ""
        public var stability = DictationStability()
        public var confidence: Double?
        public var plausibility: Double?
        public var dropped = false

        public var text: String {
            DictationLanguageText.join(committed, volatile)
        }

        public var score: Double {
            DictationLanguageText.score(stability: stability.value, confidence: confidence, plausibility: plausibility, priority: priority)
        }

        public var language: String {
            DictationLanguageText.languageCode(of: locale)
        }
    }

    public struct Step: Equatable, Sendable {
        public var publish = false
        public var decided: Int?
        public var losers: [Int] = []
    }

    public private(set) var candidates: [Candidate]
    public private(set) var leader = 0
    public private(set) var winner: Int?
    public private(set) var speechStart: UInt64?

    public init(locales: [String]) {
        candidates = locales.enumerated().map { Candidate(locale: $0.element, priority: $0.offset) }
        if candidates.count == 1 {
            winner = 0
        }
    }

    public var live: [Int] {
        candidates.indices.filter { !candidates[$0].dropped }
    }

    public var current: Candidate? {
        candidates.indices.contains(winner ?? leader) ? candidates[winner ?? leader] : nil
    }

    public mutating func update(_ index: Int, committed: String, volatile: String, confidence: Double?, at now: UInt64) -> Step {
        guard candidates.indices.contains(index), !candidates[index].dropped else {
            return Step()
        }
        if let winner {
            guard winner == index else {
                return Step()
            }
            candidates[index].committed = committed
            candidates[index].volatile = volatile
            return Step(publish: true)
        }
        let previous = candidates[index].text
        candidates[index].committed = committed
        candidates[index].volatile = volatile
        candidates[index].stability.update(previous: previous, current: candidates[index].text)
        if let confidence {
            candidates[index].confidence = candidates[index].confidence.map { $0 * 0.6 + confidence * 0.4 } ?? confidence
        }
        candidates[index].plausibility = DictationLanguageText.plausibility(candidates[index].text, language: candidates[index].language, among: candidates.map(\.language))
        if speechStart == nil, !candidates[index].text.isEmpty {
            speechStart = now
        }
        let before = leader
        if let best = best() {
            leader = best
        }
        var step = Step(publish: leader != before || index == leader)
        if let decided = evaluate(now: now) {
            step = decide(decided)
        }
        return step
    }

    public mutating func evaluate(now: UInt64) -> Int? {
        guard winner == nil, let speechStart, live.count > 1 else {
            return nil
        }
        let elapsed = DictationClock.saturating(now, since: speechStart)
        guard elapsed >= Self.decisionDelay else {
            return nil
        }
        let runnerUp = live.filter { $0 != leader }.map { candidates[$0].score }.max() ?? 0
        if candidates[leader].score - runnerUp >= Self.margin || elapsed >= Self.forcedDecisionDelay {
            return leader
        }
        return nil
    }

    public mutating func decide(_ index: Int) -> Step {
        guard winner == nil, candidates.indices.contains(index) else {
            return Step()
        }
        winner = index
        leader = index
        let losers = live.filter { $0 != index }
        for loser in losers {
            candidates[loser].dropped = true
        }
        return Step(publish: true, decided: index, losers: losers)
    }

    public mutating func drop(_ index: Int) -> Step {
        guard candidates.indices.contains(index), !candidates[index].dropped, winner != index else {
            return Step()
        }
        candidates[index].dropped = true
        guard winner == nil else {
            return Step()
        }
        let remaining = live
        if remaining.count == 1 {
            return decide(remaining[0])
        }
        if leader == index, let first = remaining.first {
            leader = best() ?? first
            return Step(publish: true)
        }
        return Step()
    }

    public mutating func settle(finals: [Int: String]) -> Int? {
        if let winner {
            return winner
        }
        for (index, text) in finals where candidates.indices.contains(index) && !candidates[index].dropped {
            if candidates[index].text.isEmpty, !text.isEmpty {
                candidates[index].committed = text
                candidates[index].volatile = ""
                candidates[index].plausibility = DictationLanguageText.plausibility(text, language: candidates[index].language, among: candidates.map(\.language))
            }
        }
        let heard = live.filter { !(finals[$0] ?? "").isEmpty }
        let pool = heard.isEmpty ? live : heard
        guard let chosen = pool.max(by: { candidates[$0].score < candidates[$1].score || (candidates[$0].score == candidates[$1].score && $0 > $1) }) else {
            return nil
        }
        _ = decide(chosen)
        return chosen
    }

    func best() -> Int? {
        live.filter { !candidates[$0].text.isEmpty }.max { candidates[$0].score < candidates[$1].score || (candidates[$0].score == candidates[$1].score && $0 > $1) }
    }
}

public struct DictationTranscriptAccumulator: Equatable, Sendable {
    public private(set) var finalized = ""
    public private(set) var volatile = ""
    public private(set) var confidence: Double?

    public init() {
    }

    public mutating func add(_ text: String, final: Bool, confidence: Double?) {
        if final {
            finalized = DictationLanguageText.join(finalized, text)
            volatile = ""
        } else {
            volatile = text
        }
        if let confidence {
            self.confidence = confidence
        }
    }

    public var update: DictationTranscriptUpdate {
        DictationTranscriptUpdate(committed: DictationText.clean(finalized), volatile: DictationText.clean(volatile), confidence: confidence)
    }
}

public struct DictationRangeTranscript: Equatable, Sendable {
    public struct Segment: Equatable, Sendable {
        public var start: Double
        public var end: Double
        public var text: String
        public var final: Bool
    }

    public private(set) var segments: [Segment] = []
    public private(set) var confidence: Double?

    public init() {
    }

    public mutating func add(_ text: String, start: Double, end: Double, final: Bool, confidence: Double?) {
        let text = DictationText.clean(text)
        if let confidence {
            self.confidence = confidence
        }
        var kept: [Segment] = []
        var replaced: [Segment] = []
        for segment in segments {
            let slack = final && !text.isEmpty && !segment.final ? Self.edgeSlack : 0
            let overlaps = segment.start == start || (segment.start < end + slack && segment.end > start - slack)
            if overlaps, !segment.final || final {
                replaced.append(segment)
            } else {
                kept.append(segment)
            }
        }
        var value = text
        if final {
            let shown = replaced.filter { !$0.final }.map(\.text).filter { !$0.isEmpty }.joined(separator: " ")
            if value.isEmpty || DictationLiveWords.split(value).count * 2 < DictationLiveWords.split(shown).count {
                value = shown.isEmpty ? value : shown
            }
        }
        if !value.isEmpty {
            kept.append(Segment(start: start, end: max(end, start), text: value, final: final))
        }
        segments = kept.sorted { $0.start < $1.start }
    }

    public static let edgeSlack = 0.3

    static func joined(_ segments: [Segment]) -> String {
        var result = ""
        var previous: Segment?
        for segment in segments {
            if let previous, !segment.final {
                let tail = DictationLiveWords.split(previous.text).suffix(DictationLiveWords.split(segment.text).count).map { DictationLanguageText.comparable(Substring($0)) }
                if tail == DictationLiveWords.split(segment.text).map({ DictationLanguageText.comparable(Substring($0)) }) {
                    continue
                }
            }
            result = DictationLanguageText.join(result, segment.text)
            previous = segment
        }
        return DictationText.clean(result)
    }

    public var committed: String {
        var parts: [String] = []
        for segment in segments {
            guard segment.final else { break }
            parts.append(segment.text)
        }
        return DictationText.clean(parts.reduce("") { DictationLanguageText.join($0, $1) })
    }

    public var volatile: String {
        let finals = segments.prefix { $0.final }.count
        let rest = Array(segments.dropFirst(finals))
        let anchor = finals > 0 ? [segments[finals - 1]] : []
        let text = Self.joined(anchor + rest)
        guard let last = anchor.first else {
            return text
        }
        return DictationText.clean(String(text.dropFirst(min(text.count, DictationText.clean(last.text).count))))
    }

    public var text: String {
        Self.joined(segments)
    }

    public var update: DictationTranscriptUpdate {
        DictationTranscriptUpdate(committed: committed, volatile: volatile, confidence: confidence)
    }
}
