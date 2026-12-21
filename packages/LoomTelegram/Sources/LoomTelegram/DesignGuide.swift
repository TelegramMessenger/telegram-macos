import Foundation

public enum LoomDesignGuide {
    public static let topic = "design"
    public static let text = LoomTelegramResources.markdown(topic)

    public static let snippets = text.map(snippets(in:)) ?? []

    public static func snippets(in text: String) -> [String] {
        var lines = text.components(separatedBy: "\n")[...]
        var blocks: [String] = []
        while let start = lines.firstIndex(of: "```loom"), let end = lines[start...].firstIndex(of: "```") {
            blocks.append(lines[(start + 1)..<end].joined(separator: "\n"))
            lines = lines[(end + 1)...]
        }
        return blocks
    }
}
