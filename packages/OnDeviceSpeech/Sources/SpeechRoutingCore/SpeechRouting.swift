import Foundation
#if os(macOS) && canImport(Strings)
import Strings
#endif

public struct SpeechLanguageVerdict: Sendable {
    public let probabilities: [String: Float]
    public let speechSeconds: Double

    package init(probabilities: [String: Float], speechSeconds: Double) {
        self.probabilities = probabilities
        self.speechSeconds = speechSeconds
    }

    public func language(minimum: Float? = nil, previous: String? = nil) -> String? {
        guard let top = probabilities.sorted(by: { lhs, rhs in
            lhs.value == rhs.value ? lhs.key < rhs.key : lhs.value > rhs.value
        }).first, top.key != "other", top.key != "nospeech" else {
            return nil
        }
        let threshold: Float
        if let minimum = minimum {
            threshold = minimum
        } else {
            switch speechSeconds {
            case ..<1: return nil
            case ..<2: threshold = 0.85
            case ..<5: threshold = 0.75
            case ..<10: threshold = 0.60
            default: threshold = 0.50
            }
        }
        let switching = previous.map { $0 != top.key } ?? false
        return top.value >= (switching ? max(threshold, 0.80) : threshold) ? top.key : nil
    }

    public static func speechOnly(_ pcm: [Float]) -> [Float] {
        let frameSize = 480
        let padding = 7
        guard !pcm.isEmpty else { return [] }
        let energies = stride(from: 0, to: pcm.count, by: frameSize).map { start -> Float in
            let frame = pcm[start..<min(start + frameSize, pcm.count)]
            let energy = frame.reduce(Float.zero) { $0 + $1 * $1 } / Float(frame.count)
            return 10 * log10(energy + 1e-12)
        }
        let threshold = max(-55, energies.sorted()[energies.count / 10] + 12)
        var result: [Float] = []
        var appendedThrough = 0
        for (frame, energy) in energies.enumerated() where energy > threshold {
            let lower = max(appendedThrough, max(0, frame - padding) * frameSize)
            let upper = min(pcm.count, (frame + padding + 1) * frameSize)
            if lower < upper {
                result.append(contentsOf: pcm[lower..<upper])
                appendedThrough = upper
            }
        }
        return result
    }
}

package struct CaptionLanguageSelection {
    private var confirmed: String?
    private var rating = 0
    private var pending: String?
    private var evidence = 0
    private var elapsed = 0

    package init() {}

    package mutating func route(_ verdict: SpeechLanguageVerdict, remembered: String?, current: SpeechRoute,
                        resolve: (String, SpeechRoute) -> SpeechRoute?) -> SpeechRoute? {
        if confirmed == nil, let remembered, resolve(remembered, current) != nil {
            confirmed = remembered
            rating = 6000
        }
        guard let language = verdict.language(previous: confirmed), let route = resolve(language, current) else { return nil }
        let duration = Int((verdict.speechSeconds * 1000).rounded())
        let delta = max(0, duration - elapsed)
        elapsed = duration
        if let confirmed, confirmed != language {
            evidence = (pending == language ? evidence : 0) + delta
            pending = language
            guard 4 * evidence >= rating else { return nil }
            rating = min(30000, evidence)
        } else {
            rating = min(30000, rating + delta)
        }
        pending = nil
        confirmed = language
        return route
    }
}

public struct SpeechRoute: Equatable, Sendable {
    package let key: String
    let candidates: [String]
    public let languages: [String]
    let variants: [String: String]

    package init(key: String, candidates: [String], languages: [String], variants: [String: String]) {
        self.key = key
        self.candidates = candidates
        self.languages = languages
        self.variants = variants
    }

    package func recognitionCodes(in codes: [String]) -> [String] {
        SpeechLanguageCodes.resolve(languages, in: codes, variants: variants)
    }

    public var modelKey: String { key }

    public static func == (lhs: SpeechRoute, rhs: SpeechRoute) -> Bool {
        lhs.isValueEqual(to: rhs)
    }

    public func isValueEqual(to rhs: SpeechRoute) -> Bool {
        let lhs = self
        return lhs.key == rhs.key && lhs.languages == rhs.languages && lhs.variants == rhs.variants
    }
}

#if os(macOS) && canImport(Strings)
extension SpeechRoute: ValueEquatable {}
#endif

package struct SpeechRouting {
    let groups: [String: [String]]
    let installed: Set<String>
    package var variants: [String: String]

    package init(groups: [String: [String]], installed: Set<String>, variants: [String: String] = [:]) {
        self.groups = groups
        self.installed = installed
        self.variants = variants
    }

    package func startingCaptions(_ languages: [String]) -> SpeechRoute? {
        let matches = languages.compactMap(captionRoute(language:))
        if let local = matches.first(where: { installed.contains($0.key) }) { return local }
        if installed.isDisjoint(with: groups.keys), let first = matches.first { return first }
        return starting(candidates: [], fallback: true)
    }

    package func captionRoute(language: String) -> SpeechRoute? {
        guard let label = speechLanguageCode(language) else { return nil }
        var routing = self
        routing.variants = variants.filter { $0.key == label }
        return routing.starting(candidates: [label], fallback: false)
    }

    package func starting(candidates: [String], fallback: Bool) -> SpeechRoute? {
        var seen = Set<String>()
        let candidates = candidates.compactMap(speechLanguageCode).filter { seen.insert($0).inserted }
        guard let first = candidates.first(where: { language in groups.values.contains { $0.contains(language) } }) else {
            guard fallback, let key = ranked(groups.keys, candidates: []).first,
                  let language = groups[key]?.first else { return nil }
            return SpeechRoute(key: key, candidates: candidates, languages: [language], variants: variants)
        }
        guard let key = ranked(groups.keys.filter { groups[$0]?.contains(first) == true }, candidates: candidates).first,
              let supported = groups[key] else { return nil }
        return SpeechRoute(key: key, candidates: candidates, languages: candidates.filter { supported.contains($0) }, variants: variants)
    }

    package func route(for language: String, current: SpeechRoute, sure: Bool) -> SpeechRoute? {
        guard language != "other", language != "nospeech" else { return nil }
        if groups[current.key]?.contains(language) == true {
            return SpeechRoute(key: current.key, candidates: current.candidates, languages: [language], variants: variants)
        }
        let keys = groups.keys.filter { groups[$0]?.contains(language) == true }
        guard let key = ranked(keys, candidates: current.candidates).first,
              installed.contains(key) || sure || current.candidates.contains(language) else { return nil }
        return SpeechRoute(key: key, candidates: current.candidates, languages: [language], variants: variants)
    }

    package func route(among probabilities: [String: Float], current: SpeechRoute, live: Bool) -> SpeechRoute? {
        let languages = probabilities.filter { language, probability in
            language != "other" && language != "nospeech" && probability >= 0.10 &&
            (!live || current.candidates.contains(language) || current.languages.contains(language))
        }.sorted { lhs, rhs in
            lhs.value == rhs.value ? lhs.key < rhs.key : lhs.value > rhs.value
        }
        let scores = groups.compactMapValues { group -> Float? in
            let score = languages.filter { group.contains($0.key) }.reduce(Float.zero) { $0 + $1.value }
            return score > 0 ? score : nil
        }
        guard let key = ranked(scores.keys, candidates: current.candidates).max(by: {
            (scores[$0] ?? 0) < (scores[$1] ?? 0)
        }), let supported = groups[key] else { return nil }
        var selected = languages.map(\.key).filter { supported.contains($0) }
        if let active = current.languages.first, supported.contains(active), !selected.contains(active) {
            selected.append(active)
        }
        return SpeechRoute(key: key, candidates: current.candidates, languages: selected, variants: variants)
    }

    private func ranked<Keys: Sequence>(_ keys: Keys, candidates: [String]) -> [String] where Keys.Element == String {
        return keys.sorted { left, right in
            if installed.contains(left) != installed.contains(right) { return installed.contains(left) }
            let leftMatches = candidates.filter { groups[left]?.contains($0) == true }.count
            let rightMatches = candidates.filter { groups[right]?.contains($0) == true }.count
            return leftMatches == rightMatches ? left < right : leftMatches > rightMatches
        }
    }
}

package func speechLanguageCode(_ identifier: String) -> String? {
    let base = identifier.split(whereSeparator: { $0 == "-" || $0 == "_" }).first?.lowercased() ?? ""
    guard (2...3).contains(base.count), base.utf8.allSatisfy({ (97...122).contains($0) }) else { return nil }
    return base == "nb" || base == "nn" ? "no" : base
}

package enum SpeechLanguageCodes {
    package static func resolve(_ languages: [String], in codes: [String], variants: [String: String]) -> [String] {
        languages.compactMap { language in
            let choices = SpeechLanguageCodes.ordered(language, in: codes)
            if let picked = variants[language], let match = choices.first(where: { $0.caseInsensitiveCompare(picked) == .orderedSame }) {
                return match
            }
            return choices.first
        }
    }

    package static func labels(_ codes: [String]) -> [String]? {
        var labels: [String] = []
        for code in codes {
            let parts = code.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "-" || $0 == "_" })
            guard let label = speechLanguageCode(code), parts.first?.isEmpty == false,
                  parts.dropFirst().allSatisfy({ part in
                      !part.isEmpty && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
                  }) else { return nil }
            if !labels.contains(label) { labels.append(label) }
        }
        return labels.isEmpty ? nil : labels
    }

    package static func ordered(_ language: String, in codes: [String]) -> [String] {
        var seen = Set<String>()
        let own = codes.filter { speechLanguageCode($0) == language && seen.insert($0.lowercased()).inserted }
        guard own.count > 1 else { return own }
        let script: String
        if #available(macOS 13.0, *) {
            script = Locale.Language(identifier: language).maximalIdentifier.split(separator: "-").dropFirst().first(where: { $0.count == 4 })?.lowercased() ?? ""
        } else {
            script = "latn"
        }
        let preferred = own.first { $0.lowercased() == language } ?? own.first {
            $0.lowercased().replacingOccurrences(of: "_", with: "-") == language + "-" + script
        } ?? own[0]
        return [preferred] + own.filter { $0 != preferred }
    }
}
