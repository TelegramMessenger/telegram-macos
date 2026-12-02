import Foundation

public enum LoomPrelude {
    public static let telegram: String = expand(load())

    public static let docs: String? = loadDocs()
    public static let repositoryPath = "packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.loom"

    public static var sourceURL: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Resources/prelude.loom")
    }

    static func loadDocs() -> String? {
        if let url = LoomTelegramResources.bundle.url(forResource: "prelude", withExtension: "md"), let text = try? String(contentsOf: url, encoding: .utf8) {
            return text
        }
        return try? String(contentsOf: sourceURL.deletingPathExtension().appendingPathExtension("md"), encoding: .utf8)
    }

    static func load() -> String {
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["LOOM_PRELUDE_PATH"], let text = try? String(contentsOfFile: path, encoding: .utf8) {
            return text
        }
        let fromSource = true
        #else
        let fromSource = !Bundle.main.bundlePath.hasSuffix(".app") && !Bundle.main.bundlePath.hasSuffix(".appex")
        #endif
        if fromSource, let text = try? String(contentsOf: sourceURL, encoding: .utf8) {
            return text
        }
        if let url = LoomTelegramResources.bundle.url(forResource: "prelude", withExtension: "loom"), let text = try? String(contentsOf: url, encoding: .utf8) {
            return text
        }
        return ""
    }

    public static func expand(_ text: String) -> String {
        let trimmed = text.hasSuffix("\n") ? String(text.dropLast()) : text
        return trimmed
            .replacingOccurrences(of: "{{barFadeColors}}", with: barFadeColors)
            .replacingOccurrences(of: "{{barFadeStops}}", with: barFadeStops)
    }


    static let barFadeSolid = 0.4
    static var barFadeAlphas: [Double] {
        (0...32).map { i -> Double in
            let t = Double(i) / 32
            return 0.6 * (1 - t * t * t * (t * (t * 6 - 15) + 10))
        }
    }
    static var barFadeColors: String {
        "[" + ([0.6, 0.6] + barFadeAlphas).map { "color(.background, opacity: \($0))" }.joined(separator: ", ") + "]"
    }
    static var barFadeStops: String {
        let ramp: [Double] = (0...32).map { i -> Double in barFadeSolid + (1 - barFadeSolid) * Double(i) / 32 }
        let stops: [Double] = [0, barFadeSolid] + ramp
        return "[" + stops.map { "\($0)" }.joined(separator: ", ") + "]"
    }
}
