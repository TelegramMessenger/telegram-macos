import BoundedMemory
import Foundation
import IOSurface

@objc public protocol CodeHighlightServiceXPC {
    func ping(reply: @escaping (Bool) -> Void)
    func attachBoard(_ board: IOSurface)
    func highlight(_ code: String, language: String, slot: Int32, reply: @escaping (Int32) -> Void)
    #if DEBUG
    @objc optional func bootstrapStatus(reply: @escaping (Data) -> Void)
    #endif
}

public enum CodeHighlightTokenKind: UInt32, CaseIterable {
    case comment = 1, blockComment, prolog, doctype, cdata, punctuation, property, tag, boolean, number, constant, symbol, deleted, selector, attributeName, string, char, builtin, inserted, `operator`, entity, url, atrule, attributeValue, keyword, functionDefinition, className, function, regex, important, variable

    public var themeKey: String {
        switch self {
        case .comment: return "comment"
        case .blockComment: return "block-comment"
        case .prolog: return "prolog"
        case .doctype: return "doctype"
        case .cdata: return "cdata"
        case .punctuation: return "punctuation"
        case .property: return "property"
        case .tag: return "tag"
        case .boolean: return "boolean"
        case .number: return "number"
        case .constant: return "constant"
        case .symbol: return "symbol"
        case .deleted: return "deleted"
        case .selector: return "selector"
        case .attributeName: return "attr-name"
        case .string: return "string"
        case .char: return "char"
        case .builtin: return "builtin"
        case .inserted: return "inserted"
        case .operator: return "operator"
        case .entity: return "entity"
        case .url: return "url"
        case .atrule: return "atrule"
        case .attributeValue: return "attr-value"
        case .keyword: return "keyword"
        case .functionDefinition: return "function-definition"
        case .className: return "class-name"
        case .function: return "function"
        case .regex: return "regex"
        case .important: return "important"
        case .variable: return "variable"
        }
    }
}

public struct CodeHighlightSpan: Equatable {
    public let range: NSRange
    public let kind: CodeHighlightTokenKind

    public init(range: NSRange, kind: CodeHighlightTokenKind) {
        self.range = range
        self.kind = kind
    }
}

public enum CodeHighlightLimits {
    public static let bundleName = "CodeHighlightService.xpc"
    public static let maximumCodeBytes = 64 * 1024
    public static let maximumSpans = 16 * 1024
    public static let maximumReplyBytes = maximumSpans * 12
    public static let maximumQueued = 128
    public static let maximumPendingBytes = 8 * 1024 * 1024
    public static let watchdog: TimeInterval = 0.75
    public static let boardSlotIdle: UInt32 = 0
    public static let boardSlotBusy: UInt32 = 1
    public static let boardSlotCulprit: UInt32 = 2
    private static let boardHeaderBytes = 16

    public static func interface() -> NSXPCInterface {
        return NSXPCInterface(with: CodeHighlightServiceXPC.self)
    }

    public static func normalizedLanguage(_ language: String) -> String? {
        guard !language.isEmpty, language.utf8.prefix(65).count <= 64 else { return nil }
        let normalized = language.lowercased()
        return CodeHighlightLanguages.supported.contains(normalized) ? normalized : nil
    }

    public static func validInput(code: String, language: String) -> Bool {
        return code.utf8.prefix(maximumCodeBytes + 1).count <= maximumCodeBytes && normalizedLanguage(language) != nil
    }

    public static func decode(_ data: Data, code: String) -> [CodeHighlightSpan]? {
        guard data.count <= maximumSpans * 12, data.count % 12 == 0,
              code.utf8.prefix(maximumCodeBytes + 1).count <= maximumCodeBytes else { return nil }
        let count = data.count / 12
        var words = [UInt32](repeating: 0, count: count * 3)
        if !words.isEmpty {
            (data as NSData).getBytes(&words, length: data.count)
        }
        for i in words.indices { words[i] = UInt32(littleEndian: words[i]) }
        guard validate(words: words, count: count, code: code) else { return nil }
        var spans: [CodeHighlightSpan] = []
        spans.reserveCapacity(count)
        for i in stride(from: 0, to: words.count, by: 3) {
            guard let kind = CodeHighlightTokenKind(rawValue: words[i + 2]) else { return nil }
            spans.append(CodeHighlightSpan(range: NSRange(location: Int(words[i]), length: Int(words[i + 1])), kind: kind))
        }
        return spans
    }

    public static func validate(words: [UInt32], count: Int, code: String) -> Bool {
        guard count >= 0, count <= maximumSpans, count * 3 <= words.count,
              code.utf8.prefix(maximumCodeBytes + 1).count <= maximumCodeBytes else { return false }
        let unitCount = code.utf16.count
        let units = unitCount == code.utf8.count ? [] : Array(code.utf16)
        func boundary(_ index: Int) -> Bool {
            return units.isEmpty || index == 0 || index == unitCount || !(0xdc00 ... 0xdfff).contains(units[index]) || !(0xd800 ... 0xdbff).contains(units[index - 1])
        }
        var previousEnd = 0
        for index in 0 ..< count {
            let base = index * 3
            let location = Int(words[base])
            let length = Int(words[base + 1])
            guard CodeHighlightTokenKind(rawValue: words[base + 2]) != nil,
                  length > 0, location >= previousEnd, location <= unitCount,
                  length <= unitCount - location, boundary(location), boundary(location + length) else { return false }
            previousEnd = location + length
        }
        return true
    }

    public static func makeBoard() -> IOSurface? {
        guard let board = IOSurface(properties: [.width: 256, .height: 193, .bytesPerElement: 4, .bytesPerRow: 1024]), marker(board, slot: 0) != nil else { return nil }
        guard board.lock(options: [], seed: nil) == kIOReturnSuccess else { return nil }
        marker(board, slot: 0)?.value = 0
        board.unlock(options: [], seed: nil)
        return board
    }

    public struct Marker {
        fileprivate let word: BoardWord

        public var value: UInt32 {
            get { word.value }
            nonmutating set { word.value = newValue }
        }

        public func withCrashMarker<T>(_ body: () -> T) -> T {
            return word.withCrashMarker(body)
        }
    }

    public static func marker(_ board: IOSurface, slot: Int32) -> Marker? {
        guard slot == 0, board.planeCount == 0, board.allocationSize >= maximumReplyBytes + boardHeaderBytes,
              board.allocationSize <= maximumReplyBytes + 65536, let word = BoardWord(board, offset: 0) else { return nil }
        return Marker(word: word)
    }

    public static func writeReply(_ data: Data?, board: IOSurface) -> Int32 {
        guard marker(board, slot: 0) != nil, let data = data,
              data.count <= maximumReplyBytes, data.count % 12 == 0 else { return -1 }
        if !data.isEmpty {
            guard board.lock(options: [], seed: nil) == kIOReturnSuccess else { return -1 }
            defer { board.unlock(options: [], seed: nil) }
            guard SurfaceBytes.write(data, to: board, at: boardHeaderBytes) else { return -1 }
        }
        return Int32(data.count / 12)
    }

    public static func readReply(_ count: Int32, board: IOSurface) -> Data? {
        guard marker(board, slot: 0) != nil, let length = replyLength(count) else { return nil }
        guard board.lock(options: .readOnly, seed: nil) == kIOReturnSuccess else { return nil }
        defer { board.unlock(options: .readOnly, seed: nil) }
        return SurfaceBytes.copy(board, offset: boardHeaderBytes, count: length)
    }

    static func replyLength(_ count: Int32) -> Int? {
        guard count >= 0, count <= maximumSpans else { return nil }
        return Int(count) * 12
    }
}
