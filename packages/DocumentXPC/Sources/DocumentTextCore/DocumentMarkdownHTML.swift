import Foundation
import TelegramRust

protocol DocumentHTMLCodeUnit {
    var htmlASCII: UInt8? { get }
    func appendUTF8(to buffer: inout [UInt8])
}

extension UInt8: DocumentHTMLCodeUnit {
    @inline(__always) var htmlASCII: UInt8? { self < 0x80 ? self : nil }
    @inline(__always) func appendUTF8(to buffer: inout [UInt8]) { buffer.append(self) }
}

extension Unicode.Scalar: DocumentHTMLCodeUnit {
    @inline(__always) var htmlASCII: UInt8? { value < 0x80 ? UInt8(value) : nil }
    @inline(__always) func appendUTF8(to buffer: inout [UInt8]) { UTF8.encode(self) { buffer.append($0) } }
}

public enum DocumentMarkdownHTML {
    public struct Block: Equatable {
        public let text: String
        public let code: Bool
    }

    public static func blocks(_ html: String) -> [Block] {
        decodeBlocks(Array(html.utf8))
    }

    static func blocks<Units: RandomAccessCollection>(_ units: Units) -> [Block] where Units.Element: DocumentHTMLCodeUnit, Units.Index == Int {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(units.count)
        for unit in units { unit.appendUTF8(to: &bytes) }
        return decodeBlocks(bytes)
    }

    private static func decodeBlocks(_ bytes: [UInt8]) -> [Block] {
        guard let raw = telegram_document_text_html_blocks(0, bytes, bytes.count).bytes else { return [] }
        var reader = DocumentTextBytes(bytes: raw)
        guard let count = reader.u32() else { return [] }
        var result: [Block] = []
        result.reserveCapacity(count)
        for _ in 0 ..< count {
            guard let isCode = reader.u8(), let textBytes = reader.slice() else { return [] }
            result.append(Block(text: String(decoding: textBytes, as: UTF8.self), code: isCode != 0))
        }
        return result
    }

    static func tagEnds<Units: RandomAccessCollection>(_ units: Units) -> [Int32] where Units.Element: DocumentHTMLCodeUnit, Units.Index == Int {
        var ends = [Int32](repeating: -1, count: units.count + 1)
        var end: Int32 = -1
        var close: Int32 = -1
        var double = -1
        var single = -1
        var index = units.count
        while index > 0 {
            index -= 1
            switch units[index].htmlASCII {
            case 0x3e:
                close = Int32(index + 1)
                end = close
            case 0x22:
                end = double >= 0 ? ends[double + 1] : close
                double = index
            case 0x27:
                end = single >= 0 ? ends[single + 1] : close
                single = index
            default:
                break
            }
            ends[index] = end
        }
        return ends
    }
}
