import Foundation

public enum LoomDesignGuide {
    public static let topic = "design"
    public static let text: String? = load()

    public static var sourceURL: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Resources/design.md")
    }

    static func load() -> String? {
        if let url = LoomTelegramResources.bundle.url(forResource: "design", withExtension: "md"), let text = try? String(contentsOf: url, encoding: .utf8) {
            return text
        }
        return try? String(contentsOf: sourceURL, encoding: .utf8)
    }

    public static var snippets: [String] {
        guard let text else { return [] }
        return snippets(in: text)
    }

    public static func snippets(in text: String) -> [String] {
        var out: [String] = []
        var current: [String]?
        for line in text.components(separatedBy: "\n") {
            if current == nil, line == "```loom" {
                current = []
            } else if current != nil, line == "```" {
                out.append(current?.joined(separator: "\n") ?? "")
                current = nil
            } else if current != nil {
                current?.append(line)
            }
        }
        return out
    }
}
