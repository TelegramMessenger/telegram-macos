import Foundation

public struct CommandInput {
    public let name: String
    public let arguments: [String]
    public let rest: String
    public var chat: String?
    public var agent: Any?

    public init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = words.first, first.hasPrefix("/") else {
            return nil
        }
        name = first.dropFirst().split(separator: "@").first.map { $0.lowercased() } ?? ""
        arguments = Array(words.dropFirst())
        rest = trimmed.dropFirst(first.count).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var id: Int? {
        return arguments.first.flatMap { Int($0.trimmingCharacters(in: CharacterSet(charactersIn: "#"))) }
    }
}

public struct ChatCommand {
    public let names: [String]
    public let help: String?
    public let run: (ClientServer, CommandInput) -> String

    public init(names: [String], help: String?, run: @escaping (ClientServer, CommandInput) -> String) {
        self.names = names
        self.help = help
        self.run = run
    }
}
