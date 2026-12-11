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
    public static let boardSlots = 1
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

    public static func encode(_ spans: [CodeHighlightSpan]) -> Data {
        guard spans.count <= maximumSpans else { return Data() }
        var data = Data(capacity: spans.count * 12)
        for span in spans {
            guard span.range.location >= 0, span.range.length > 0,
                  span.range.location <= maximumCodeBytes, span.range.length <= maximumCodeBytes else { return Data() }
            for number in [UInt32(span.range.location), UInt32(span.range.length), span.kind.rawValue] {
                var value = number.littleEndian
                withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
            }
        }
        return data
    }

    public static func decode(_ data: Data, code: String) -> [CodeHighlightSpan]? {
        guard data.count <= maximumSpans * 12, data.count % 12 == 0,
              code.utf8.prefix(maximumCodeBytes + 1).count <= maximumCodeBytes else { return nil }
        let unitCount = code.utf16.count
        let units = unitCount == code.utf8.count ? [] : Array(code.utf16)
        func boundary(_ index: Int) -> Bool {
            return units.isEmpty || index == 0 || index == unitCount || !(0xdc00 ... 0xdfff).contains(units[index]) || !(0xd800 ... 0xdbff).contains(units[index - 1])
        }
        var spans: [CodeHighlightSpan] = []
        spans.reserveCapacity(data.count / 12)
        var previousEnd = 0
        return data.withUnsafeBytes { bytes -> [CodeHighlightSpan]? in
            func value(_ offset: Int) -> UInt32 {
                var result: UInt32 = 0
                withUnsafeMutableBytes(of: &result) { destination in
                    destination.copyBytes(from: UnsafeRawBufferPointer(rebasing: bytes[offset ..< offset + 4]))
                }
                return UInt32(littleEndian: result)
            }
            for offset in stride(from: 0, to: data.count, by: 12) {
                let location = Int(value(offset)), length = Int(value(offset + 4))
                guard let kind = CodeHighlightTokenKind(rawValue: value(offset + 8)),
                      length > 0, location >= previousEnd, location <= unitCount,
                      length <= unitCount - location, boundary(location), boundary(location + length) else { return nil }
                spans.append(CodeHighlightSpan(range: NSRange(location: location, length: length), kind: kind))
                previousEnd = location + length
            }
            return spans
        }
    }

    public static func makeBoard() -> IOSurface? {
        guard let board = IOSurface(properties: [.width: 256, .height: 193, .bytesPerElement: 4, .bytesPerRow: 1024]), boardAddress(board, slot: 0) != nil else { return nil }
        board.baseAddress.storeBytes(of: UInt32(0), as: UInt32.self)
        return board
    }

    public static func boardAddress(_ board: IOSurface, slot: Int32) -> UnsafeMutablePointer<UInt32>? {
        guard slot == 0, board.allocationSize >= maximumReplyBytes + boardHeaderBytes, board.allocationSize <= maximumReplyBytes + 65536 else { return nil }
        return board.baseAddress.assumingMemoryBound(to: UInt32.self)
    }

    public static func writeReply(_ data: Data?, board: IOSurface) -> Int32 {
        guard boardAddress(board, slot: 0) != nil, let data = data,
              data.count <= maximumReplyBytes, data.count % 12 == 0 else { return -1 }
        if !data.isEmpty {
            data.withUnsafeBytes { bytes in
                board.baseAddress.advanced(by: boardHeaderBytes).copyMemory(from: bytes.baseAddress!, byteCount: bytes.count)
            }
        }
        return Int32(data.count / 12)
    }

    public static func readReply(_ count: Int32, board: IOSurface) -> Data? {
        guard boardAddress(board, slot: 0) != nil else { return nil }
        return copyReply(count, from: UnsafeRawBufferPointer(start: board.baseAddress.advanced(by: boardHeaderBytes), count: maximumReplyBytes))
    }

    static func copyReply(_ count: Int32, from bytes: UnsafeRawBufferPointer) -> Data? {
        guard count >= 0, count <= maximumSpans else { return nil }
        let length = Int(count) * 12
        guard length <= bytes.count else { return nil }
        return Data(bytes.prefix(length))
    }
}
