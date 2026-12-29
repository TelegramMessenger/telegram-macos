import Foundation

public enum PollDraftOptionRules {
    public static func optionIdentifier(forPreparedText text: String, index: Int) -> Data? {
        text.isEmpty ? nil : Data(String(index).utf8)
    }
}
