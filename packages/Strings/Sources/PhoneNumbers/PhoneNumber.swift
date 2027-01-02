import TelegramRust

public struct PhoneNumber {
    public let callingCode: Int
    public let international: String
    public let regionCode: String?

    public init?(_ text: String) {
        var answer = TelegramRustReader(Self.answer(.read, text) ?? [])
        guard let code = answer.u32(), let international = answer.string(), let region = answer.string() else { return nil }
        callingCode = Int(code)
        self.international = international
        regionCode = region.isEmpty ? nil : region
    }

    public static func withDigitsAsTyped(_ text: String) -> String {
        return answer(.show, text).map { String(decoding: $0, as: UTF8.self) } ?? text
    }

    private enum Action: UInt8 {
        case read, show
    }

    private static func answer(_ action: Action, _ text: String) -> [UInt8]? {
        let input = [91, action.rawValue] + text.utf8
        return telegram_helper_rules(0, input, input.count).bytes
    }
}
