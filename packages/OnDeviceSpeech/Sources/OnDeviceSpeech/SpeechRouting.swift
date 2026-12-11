import Foundation
import IdentifiedEquatable

public struct SpeechLanguageVerdict: Sendable {
    public let probabilities: [String: Float]
    public let speechSeconds: Double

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

public struct SpeechRoute: ValueEquatable, Sendable {
    internal let key: String
    internal let candidates: [String]
    public let languages: [String]
    public var modelKey: String { key }

    public func isValueEqual(to rhs: SpeechRoute) -> Bool {
        let lhs = self
        return lhs.key == rhs.key && lhs.languages == rhs.languages
    }
}

internal struct SpeechRouting {
    let groups: [String: [String]]
    let installed: Set<String>

    func starting(candidates: [String], fallback: Bool) -> SpeechRoute? {
        var seen = Set<String>()
        let candidates = candidates.compactMap(speechLanguageCode).filter { seen.insert($0).inserted }
        guard let first = candidates.first(where: { language in groups.values.contains { $0.contains(language) } }) else {
            guard fallback, let key = ranked(groups.keys, candidates: []).first,
                  let language = groups[key]?.first else { return nil }
            return SpeechRoute(key: key, candidates: candidates, languages: [language])
        }
        guard let key = ranked(groups.keys.filter { groups[$0]?.contains(first) == true }, candidates: candidates).first,
              let supported = groups[key] else { return nil }
        return SpeechRoute(key: key, candidates: candidates, languages: candidates.filter { supported.contains($0) })
    }

    func route(for language: String, current: SpeechRoute, sure: Bool) -> SpeechRoute? {
        guard language != "other", language != "nospeech" else { return nil }
        if groups[current.key]?.contains(language) == true {
            return SpeechRoute(key: current.key, candidates: current.candidates, languages: [language])
        }
        let keys = groups.keys.filter { groups[$0]?.contains(language) == true }
        guard let key = ranked(keys, candidates: current.candidates).first,
              installed.contains(key) || sure || current.candidates.contains(language) else { return nil }
        return SpeechRoute(key: key, candidates: current.candidates, languages: [language])
    }

    func route(among probabilities: [String: Float], current: SpeechRoute, live: Bool) -> SpeechRoute? {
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
        return SpeechRoute(key: key, candidates: current.candidates, languages: selected)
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

internal func speechLanguageCode(_ identifier: String) -> String? {
    let base = identifier.split(whereSeparator: { $0 == "-" || $0 == "_" }).first?.lowercased() ?? ""
    guard (2...3).contains(base.count), base.utf8.allSatisfy({ (97...122).contains($0) }) else { return nil }
    return base
}
