import Foundation
import LoomUI; import PlatformServices

public protocol ChatTextValue {
    var string: String { get }
    var linkRuns: [(range: NSRange, value: Any)] { get }
    var spoilerRanges: [NSRange] { get }
    var spoken: String { get }
    var dateRuns: [(range: NSRange, data: TextViewFormattedDateData)] { get }
    var markKeys: Set<String> { get }
    func link(at index: Int) -> (value: Any, range: NSRange)?
    func textUrl(at index: Int) -> String?
    func formattedDate(at index: Int) -> (data: TextViewFormattedDateData, range: NSRange)?
    func quoteRange(at index: Int) -> NSRange?
    func substitutionRange(at index: Int) -> NSRange?
    func copy(_ range: NSRange, trims: Bool, linkURL: (Any) -> String?) -> ChatTextCopy?
    func color(at index: Int) -> PlatformColor?
    var substitutions: [(range: NSRange, original: String)] { get }
}

extension ChatTextValue {
    public var length: Int { (string as NSString).length }

    public func substring(_ range: NSRange) -> String? {
        let source = string as NSString
        guard range.location >= 0, range.length >= 0, NSMaxRange(range) <= source.length else { return nil }
        return source.substring(with: range)
    }
}

public struct ChatPlainTextValue: ChatTextValue {
    public let string: String

    private let foreground: (Int) -> PlatformColor?
    public init(_ string: String, foreground: @escaping (Int) -> PlatformColor? = { _ in nil }) {
        self.string = string
        self.foreground = foreground
    }

    public var linkRuns: [(range: NSRange, value: Any)] { [] }
    public var spoilerRanges: [NSRange] { [] }
    public var dateRuns: [(range: NSRange, data: TextViewFormattedDateData)] { [] }
    public var markKeys: Set<String> { [] }
    public var spoken: String { SpokenText.spokenText(string, embedded: []) }
    public func color(at index: Int) -> PlatformColor? { foreground(index) }
    public var substitutions: [(range: NSRange, original: String)] { [] }
    public func link(at index: Int) -> (value: Any, range: NSRange)? { nil }
    public func textUrl(at index: Int) -> String? { nil }
    public func formattedDate(at index: Int) -> (data: TextViewFormattedDateData, range: NSRange)? { nil }
    public func quoteRange(at index: Int) -> NSRange? { nil }
    public func substitutionRange(at index: Int) -> NSRange? { nil }

    public func copy(_ range: NSRange, trims: Bool, linkURL: (Any) -> String?) -> ChatTextCopy? {
        substring(range).map { ChatTextCopy(text: trims ? ChatTextCopy.trimmed($0) : $0, attributes: []) }
    }
}

private extension NSMutableString {
    func replaceUnits(in range: NSRange, with text: String) {
        #if canImport(ObjectiveC)
        replaceCharacters(in: range, with: text)
        #else
        setString((self as String).replacingUnits(in: range.location ..< NSMaxRange(range), with: text))
        #endif
    }
}

public struct ChatTextCopy {
    public let text: String
    public let attributes: [ChatTextInputAttribute]

    public init(text: String, attributes: [ChatTextInputAttribute]) {
        self.text = text
        self.attributes = attributes
    }

    public var state: ChatTextInputState {
        ChatTextInputState(inputText: text, selectionRange: 0 ..< text.utf16.count, attributes: attributes)
    }

    public static func trimmed(_ text: String) -> String {
        let string = NSMutableString(string: text)
        separate(string)
        let prefix = leadingTrimmed(string, range: NSRange(location: 0, length: string.length))
        string.replaceUnits(in: NSRange(location: 0, length: prefix), with: "")
        while string.length > 0 {
            let swift = string as String
            guard swift.rangeOfCharacter(from: .whitespacesAndNewlines, options: [], range: swift.index(before: swift.endIndex) ..< swift.endIndex) != nil else { break }
            string.replaceUnits(in: NSRange(location: string.length - 1, length: 1), with: "")
        }
        return string as String
    }

    public static func separated(_ text: String) -> String {
        let string = NSMutableString(string: text)
        separate(string)
        return string as String
    }

    public static func separate(_ string: NSMutableString) {
        for (separator, options) in [("\u{2028}", NSString.CompareOptions()), ("\u{fffc}", .literal)] {
            var range = string.range(of: separator, options: options)
            while range.location != NSNotFound {
                string.replaceUnits(in: range, with: "\n")
                let next = NSMaxRange(range)
                guard next < string.length else { break }
                range = string.range(of: separator, options: options, range: NSRange(location: next, length: string.length - next))
            }
        }
    }

    public static func leadingTrimmed(_ text: NSString, range: NSRange) -> Int {
        var lead = 0
        while lead < range.length, trimmedUnits.characterIsMember(text.character(at: range.location + lead)) { lead += 1 }
        return lead
    }

    private static let trimmedUnits = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{2028}\u{fffc}")) as NSCharacterSet

    public func write() -> Bool {
        copyRichTextToClipboard(state)
    }
}
