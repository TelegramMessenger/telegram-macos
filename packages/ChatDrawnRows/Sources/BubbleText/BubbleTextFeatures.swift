import Foundation

public protocol ChatLoomNamedOptions: OptionSet where Element == Self {
    static var names: [(String, Self)] { get }
    static var all: Self { get }
}

extension ChatLoomNamedOptions {
    public init(list: String) {
        var value: Self = []
        for token in list.split(separator: ",") {
            let name = token.trimmingCharacters(in: .whitespaces)
            if let match = Self.names.first(where: { $0.0 == name }) { value.formUnion(match.1) }
        }
        self = value
    }

    public var list: String {
        Self.names.filter { $0.1 != .all && contains($0.1) }.map(\.0).joined(separator: ",")
    }
}

public struct ChatLoomHostTextFeatures: ChatLoomNamedOptions, Hashable {
    public let rawValue: Int

    public static let spoilers = ChatLoomHostTextFeatures(rawValue: 1 << 0)
    public static let quotes = ChatLoomHostTextFeatures(rawValue: 1 << 1)
    public static let code = ChatLoomHostTextFeatures(rawValue: 1 << 2)
    public static let folding = ChatLoomHostTextFeatures(rawValue: 1 << 3)
    public static let emoji = ChatLoomHostTextFeatures(rawValue: 1 << 4)
    public static let layout = ChatLoomHostTextFeatures(rawValue: 1 << 7)
    public static let all: ChatLoomHostTextFeatures = [.spoilers, .quotes, .code, .folding, .emoji, .layout]

    public static let names: [(String, ChatLoomHostTextFeatures)] = [
        ("spoilers", .spoilers), ("quotes", .quotes), ("code", .code), ("folding", .folding), ("emoji", .emoji),
        ("layout", .layout), ("all", .all)
    ]

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let configured: ChatLoomHostTextFeatures = ProcessInfo.processInfo.environment["TG_LOOM_CHAT_HOST_TEXT"]
        .map(ChatLoomHostTextFeatures.init(list:)) ?? .all
}
