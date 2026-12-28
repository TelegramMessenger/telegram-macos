import Foundation
import TelegramRust

public struct SpeechLanguageVerdict: Sendable {
    public let probabilities: [String: Float]
    public let speechSeconds: Double

    package init(probabilities: [String: Float], speechSeconds: Double) { (self.probabilities, self.speechSeconds) = (probabilities, speechSeconds) }

    public func language(minimum: Float? = nil, previous: String? = nil) -> String? {
        var req: [UInt8] = []
        SpeechWire.putDouble(speechSeconds, to: &req)
        req.append(minimum != nil ? 1 : 0); SpeechWire.putFloat(minimum ?? 0, to: &req)
        req.append(previous != nil ? 1 : 0); if let previous { SpeechWire.putStr(previous, to: &req) }
        SpeechWire.putProbs(probabilities, to: &req)
        guard let raw = telegram_speech_routing_verdict(0, req, req.count).bytes, !raw.isEmpty, raw[0] == 1 else { return nil }
        var at = 1
        return SpeechWire.getStr(raw, at: &at)
    }

    public static func speechOnly(_ pcm: [Float]) -> [Float] {
        guard !pcm.isEmpty else { return [] }
        var output = [Float](repeating: 0, count: pcm.count + 2)
        guard telegram_speech_vad_only(0, pcm, pcm.count * 4, &output, output.count * 4) == TELEGRAM_RUST_DONE else { return [] }
        let base = output.count - 2
        let written = Int(UInt64(output[base].bitPattern) | UInt64(output[base + 1].bitPattern) << 32)
        output.removeLast(output.count - min(written, pcm.count))
        return output
    }
}

package struct CaptionLanguageSelection {
    private var confirmed: String?, pending: String?
    private var rating = 0, evidence = 0, elapsed = 0
    package init() {}

    package mutating func route(_ verdict: SpeechLanguageVerdict, remembered: String?, current: SpeechRoute,
                                resolve: (String, SpeechRoute) -> SpeechRoute?) -> SpeechRoute? {
        if confirmed == nil, let remembered, resolve(remembered, current) != nil { (confirmed, rating) = (remembered, 6000) }
        guard let language = verdict.language(previous: confirmed), let route = resolve(language, current) else { return nil }
        let duration = Int((verdict.speechSeconds * 1000).rounded()), delta = max(0, duration - elapsed)
        elapsed = duration
        if let confirmed, confirmed != language {
            evidence = (pending == language ? evidence : 0) + delta
            pending = language
            guard 4 * evidence >= rating else { return nil }
            rating = min(30000, evidence)
        } else { rating = min(30000, rating + delta) }
        (pending, confirmed) = (nil, language)
        return route
    }
}

public struct SpeechRoute: Equatable, Sendable {
    package let key: String
    let candidates: [String]
    public let languages: [String]
    let variants: [String: String]

    package init(key: String, candidates: [String], languages: [String], variants: [String: String]) {
        (self.key, self.candidates, self.languages, self.variants) = (key, candidates, languages, variants)
    }
    package func recognitionCodes(in codes: [String]) -> [String] { SpeechLanguageCodes.resolve(languages, in: codes, variants: variants) }
    public var modelKey: String { key }
    public static func == (lhs: SpeechRoute, rhs: SpeechRoute) -> Bool { lhs.key == rhs.key && lhs.languages == rhs.languages && lhs.variants == rhs.variants }
}

package struct SpeechRouting {
    private final class Handle: @unchecked Sendable {
        let id: UInt64
        init(_ id: UInt64) { self.id = id }
        deinit { if id != 0 { _ = loom_bridge_free(id) } }
    }

    let groups: [String: [String]], installed: Set<String>
    package var variants: [String: String] { didSet { handle = Self.open(groups: groups, installed: installed, variants: variants) } }
    private var handle: Handle?

    package init(groups: [String: [String]], installed: Set<String>, variants: [String: String] = [:]) {
        (self.groups, self.installed, self.variants) = (groups, installed, variants)
        self.handle = Self.open(groups: groups, installed: installed, variants: variants)
    }

    private static func open(groups: [String: [String]], installed: Set<String>, variants: [String: String]) -> Handle? {
        var req: [UInt8] = []
        SpeechWire.putU32(UInt32(groups.count), to: &req)
        for (key, langs) in groups { SpeechWire.putStr(key, to: &req); SpeechWire.putStrs(langs, to: &req) }
        SpeechWire.putStrs(Array(installed), to: &req)
        SpeechWire.putPairs(variants, to: &req)
        return telegram_speech_routing_open(0, req, req.count).object.map(Handle.init)
    }

    package func startingCaptions(_ languages: [String]) -> SpeechRoute? { callRoute(0) { SpeechWire.putStrs(languages, to: &$0) } }
    package func captionRoute(language: String) -> SpeechRoute? { callRoute(1) { SpeechWire.putStr(language, to: &$0) } }
    package func starting(candidates: [String], fallback: Bool) -> SpeechRoute? { callRoute(2) { $0.append(fallback ? 1 : 0); SpeechWire.putStrs(candidates, to: &$0) } }
    package func route(for language: String, current: SpeechRoute, sure: Bool) -> SpeechRoute? {
        callRoute(3, fallbackCandidates: current.candidates) { $0.append(sure ? 1 : 0); SpeechWire.putStr(language, to: &$0); SpeechWire.putRoute(current, to: &$0) }
    }
    package func route(among probabilities: [String: Float], current: SpeechRoute, live: Bool) -> SpeechRoute? {
        callRoute(4, fallbackCandidates: current.candidates) { $0.append(live ? 1 : 0); SpeechWire.putRoute(current, to: &$0); SpeechWire.putProbs(probabilities, to: &$0) }
    }

    private func callRoute(_ op: UInt8, fallbackCandidates: [String] = [], extra: (inout [UInt8]) -> Void) -> SpeechRoute? {
        guard let id = handle?.id else { return nil }
        var req: [UInt8] = [op]; req.reserveCapacity(128); extra(&req)
        var size = 256
        while size <= 1 << 20 {
            var out = [UInt8](repeating: 0, count: size)
            if telegram_speech_routing_route(id, req, req.count, &out, size) == TELEGRAM_RUST_DONE {
                guard out[0] == 1 else { return nil }
                var at = 1
                guard let key = SpeechWire.getStr(out, at: &at), let candidates = op <= 2 ? SpeechWire.getStrs(out, at: &at) : fallbackCandidates,
                      let languages = SpeechWire.getStrs(out, at: &at), let vars = op <= 1 ? SpeechWire.getPairs(out, at: &at) : variants else { return nil }
                return SpeechRoute(key: key, candidates: candidates, languages: languages, variants: vars)
            }
            size *= 4
        }
        return nil
    }
}

package func speechLanguageCode(_ identifier: String) -> String? {
    guard !identifier.isEmpty else { return nil }
    let utf8 = Array(identifier.utf8)
    guard let raw = telegram_speech_routing_codes(0, utf8, utf8.count).bytes, !raw.isEmpty, raw[0] == 1 else { return nil }
    var at = 1; return SpeechWire.getStr(raw, at: &at)
}

package enum SpeechLanguageCodes {
    package static func resolve(_ languages: [String], in codes: [String], variants: [String: String]) -> [String] {
        var req: [UInt8] = []
        SpeechWire.putU32(UInt32(languages.count), to: &req)
        for lang in languages { SpeechWire.putStr(lang, to: &req); SpeechWire.putStr(script(for: lang), to: &req) }
        SpeechWire.putStrs(codes, to: &req); SpeechWire.putPairs(variants, to: &req)
        guard let raw = telegram_speech_routing_codes(3, req, req.count).bytes else { return [] }
        var at = 0; return SpeechWire.getStrs(raw, at: &at) ?? []
    }

    package static func labels(_ codes: [String]) -> [String]? {
        var req: [UInt8] = []; SpeechWire.putStrs(codes, to: &req)
        guard let raw = telegram_speech_routing_codes(1, req, req.count).bytes, !raw.isEmpty, raw[0] == 1 else { return nil }
        var at = 1; return SpeechWire.getStrs(raw, at: &at)
    }

    package static func ordered(_ language: String, in codes: [String]) -> [String] {
        var req: [UInt8] = []
        SpeechWire.putStr(language, to: &req); SpeechWire.putStr(script(for: language), to: &req); SpeechWire.putStrs(codes, to: &req)
        guard let raw = telegram_speech_routing_codes(2, req, req.count).bytes else { return [] }
        var at = 0; return SpeechWire.getStrs(raw, at: &at) ?? []
    }

    private static func script(for language: String) -> String {
        if #available(macOS 13.0, *) { return Locale.Language(identifier: language).maximalIdentifier.split(separator: "-").dropFirst().first(where: { $0.count == 4 })?.lowercased() ?? "" }
        return "latn"
    }
}

enum SpeechWire {
    static func putU32(_ v: UInt32, to b: inout [UInt8]) { b.append(contentsOf: [UInt8(truncatingIfNeeded: v), UInt8(truncatingIfNeeded: v >> 8), UInt8(truncatingIfNeeded: v >> 16), UInt8(truncatingIfNeeded: v >> 24)]) }
    static func putFloat(_ v: Float, to b: inout [UInt8]) { putU32(v.bitPattern, to: &b) }
    static func putDouble(_ v: Double, to b: inout [UInt8]) { let bits = v.bitPattern; putU32(UInt32(truncatingIfNeeded: bits), to: &b); putU32(UInt32(truncatingIfNeeded: bits >> 32), to: &b) }
    static func putStr(_ s: String, to b: inout [UInt8]) { putU32(UInt32(s.utf8.count), to: &b); b.append(contentsOf: s.utf8) }
    static func putStrs(_ list: [String], to b: inout [UInt8]) { putU32(UInt32(list.count), to: &b); for s in list { putStr(s, to: &b) } }
    static func putPairs(_ dict: [String: String], to b: inout [UInt8]) { putU32(UInt32(dict.count), to: &b); for (k, v) in dict { putStr(k, to: &b); putStr(v, to: &b) } }
    static func putProbs(_ dict: [String: Float], to b: inout [UInt8]) { putU32(UInt32(dict.count), to: &b); for (k, v) in dict { putStr(k, to: &b); putFloat(v, to: &b) } }
    static func putRoute(_ r: SpeechRoute, to b: inout [UInt8]) { putStr(r.key, to: &b); putStrs(r.candidates, to: &b); putStrs(r.languages, to: &b) }
    static func getU32(_ b: [UInt8], at i: inout Int) -> Int? {
        guard i + 4 <= b.count else { return nil }
        defer { i += 4 }
        return Int(UInt32(b[i]) | (UInt32(b[i + 1]) << 8) | (UInt32(b[i + 2]) << 16) | (UInt32(b[i + 3]) << 24))
    }
    static func getStr(_ b: [UInt8], at i: inout Int) -> String? {
        guard let len = getU32(b, at: &i), i + len <= b.count else { return nil }
        defer { i += len }; return String(decoding: b[i ..< i + len], as: UTF8.self)
    }
    static func getStrs(_ b: [UInt8], at i: inout Int) -> [String]? {
        guard let count = getU32(b, at: &i) else { return nil }
        var out: [String] = []; out.reserveCapacity(count)
        for _ in 0 ..< count { guard let s = getStr(b, at: &i) else { return nil }; out.append(s) }
        return out
    }
    static func getPairs(_ b: [UInt8], at i: inout Int) -> [String: String]? {
        guard let count = getU32(b, at: &i) else { return nil }
        var out: [String: String] = [:]; out.reserveCapacity(count)
        for _ in 0 ..< count { guard let k = getStr(b, at: &i), let v = getStr(b, at: &i) else { return nil }; out[k] = v }
        return out
    }
}
