import Foundation
import PlatformServices
import TelegramRust

public struct RichTextCopy {
    public enum Style: Equatable {
        case quote, pre, link(String), bold, italic, underline, strikethrough, code

        fileprivate var code: UInt8 {
            switch self {
            case .quote: return 0
            case .pre: return 1
            case .link: return 2
            case .bold: return 3
            case .italic: return 4
            case .underline: return 5
            case .strikethrough: return 6
            case .code: return 7
            }
        }
    }

    private let text: String
    private let isStyled: Bool
    public let html: String
    public let rtf: String

    public init(_ text: String, styles: [(range: Range<Int>, style: Style)]) {
        self.text = text
        var input: [UInt8] = []
        input.reserveCapacity(16 + text.utf8.count + styles.count * 20)
        Self.appendString(text, to: &input)
        Self.appendUInt64(UInt64(styles.count), to: &input)
        for mark in styles {
            input.append(mark.style.code)
            Self.appendUInt64(UInt64(bitPattern: Int64(mark.range.lowerBound)), to: &input)
            Self.appendUInt64(UInt64(bitPattern: Int64(mark.range.upperBound)), to: &input)
            if case let .link(url) = mark.style { Self.appendString(url, to: &input) }
        }
        if let output = telegram_rich_text_copy(0, input, input.count).bytes,
           let decoded = Self.decode(output) {
            (isStyled, html, rtf) = decoded
        } else {
            (isStyled, html, rtf) = (false, "", "")
        }
    }

    public func write(to pasteboard: PlatformPasteboard, telegram data: Data?) {
        let telegram = PlatformPasteboardType("TelegramTextPboardType")
        pasteboard.declareTypes((isStyled ? [.html, .rtf] : []) + [.string, telegram])
        if let data { pasteboard.setData(data, forType: telegram) }
        if isStyled {
            pasteboard.setString(html, forType: .html)
            pasteboard.setData(Data(rtf.utf8), forType: .rtf)
        }
        pasteboard.setString(text, forType: .string)
    }

    private static func appendUInt64(_ value: UInt64, to out: inout [UInt8]) {
        for shift in stride(from: 0, to: 64, by: 8) { out.append(UInt8(truncatingIfNeeded: value >> shift)) }
    }

    private static func appendString(_ string: String, to out: inout [UInt8]) {
        let utf8 = string.utf8
        appendUInt64(UInt64(utf8.count), to: &out)
        out.append(contentsOf: utf8)
    }

    private static func decode(_ bytes: [UInt8]) -> (Bool, String, String)? {
        guard !bytes.isEmpty else { return nil }
        var index = 1
        func readString() -> String? {
            guard bytes.count - index >= 8 else { return nil }
            var length: UInt64 = 0
            for i in 0 ..< 8 { length |= UInt64(bytes[index + i]) << (i * 8) }
            index += 8
            guard length <= UInt64(bytes.count - index) else { return nil }
            let end = index + Int(length)
            defer { index = end }
            return String(decoding: bytes[index ..< end], as: UTF8.self)
        }
        guard let html = readString(), let rtf = readString(), index == bytes.count else { return nil }
        return (bytes[0] != 0, html, rtf)
    }
}
