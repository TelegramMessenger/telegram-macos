import Foundation

public enum PlatformLinkMessage {
    public static let byteLimit = 64 * 1024
    public static let linkLimit = 64
    private static let head = "telegram-links-1"

    public static func encode(_ links: [String]) -> [UInt8]? {
        guard links.count <= linkLimit, links.allSatisfy(isLink) else { return nil }
        let bytes = Array(([head] + links).joined(separator: "\n").utf8)
        return bytes.count <= byteLimit ? bytes : nil
    }

    public static func decode(_ bytes: [UInt8]) -> [String]? {
        guard bytes.count <= byteLimit, let text = String(validatingUTF8: bytes.map { CChar(bitPattern: $0) } + [0]), text.utf8.count == bytes.count else { return nil }
        let lines = text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map { String($0) }
        guard lines[0] == head, lines.count - 1 <= linkLimit, lines.dropFirst().allSatisfy(isLink) else { return nil }
        return Array(lines.dropFirst())
    }

    private static func isLink(_ text: String) -> Bool {
        !text.isEmpty && text.unicodeScalars.allSatisfy { $0.properties.generalCategory != .control }
    }
}
