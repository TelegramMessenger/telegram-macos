import Foundation
import LoomCore

public enum LoomCompilerXPCInterface {
    public static let maximumSourceBytes = 512 * 1024
    public static let maximumPreludeBytes = 3 * 1024 * 1024
    public static let maximumDocumentBytes = 4 * 1024 * 1024
    public static let maximumModuleBytes = 1024 * 1024
    public static let maximumSkinBytes = 2 << 20
    public static let maximumSkinChainBytes = 9 << 20
    public static let maximumSkinReplyBytes = 4 * maximumPreludeBytes + (4 << 20)
    public static let maximumEditBytes = 1 << 20
    public static let requestWatchdog: TimeInterval = 6
    public static let clientTimeout: TimeInterval = 7

    public static let maximumWarnings = 32
    public static let maximumDiagnosticBytes = 512
    static let maximumWarningBytes = 8 + maximumWarnings * (12 + maximumDiagnosticBytes)
    private static let warningsMagic: UInt32 = 0x3157_434c

    public static func boundedDiagnostic(_ message: String) -> String {
        let bytes = message.utf8
        var end = bytes.index(bytes.startIndex, offsetBy: maximumDiagnosticBytes, limitedBy: bytes.endIndex) ?? bytes.endIndex
        while end < bytes.endIndex, bytes[end] & 0xc0 == 0x80 {
            bytes.formIndex(before: &end)
        }
        return String(decoding: bytes[..<end], as: UTF8.self)
    }

    public static func encodeWarnings(_ warnings: [(message: String, line: Int, column: Int)]) -> Data? {
        let warnings = warnings.prefix(maximumWarnings)
        guard !warnings.isEmpty else { return nil }
        var out = Data()
        append(warningsMagic, to: &out)
        append(UInt32(warnings.count), to: &out)
        for (message, line, column) in warnings {
            let bytes = boundedDiagnostic(message).utf8
            append(UInt32(clamping: line), to: &out)
            append(UInt32(clamping: column), to: &out)
            append(UInt32(bytes.count), to: &out)
            out.append(contentsOf: bytes)
        }
        return out
    }

    public static func decodeWarnings(_ data: Data?, source: String) -> [(message: String, line: Int, column: Int)]? {
        guard let data else { return [] }
        guard data.count >= 8, data.count <= maximumWarningBytes else { return nil }
        let start = data.startIndex
        guard word(data, at: start) == warningsMagic else { return nil }
        let count = Int(word(data, at: start + 4))
        guard count > 0, count <= maximumWarnings, count <= (data.count - 8) / 12 else { return nil }

        var cursor = start + 8
        var warnings: [(message: String, line: Int, column: Int)] = []
        warnings.reserveCapacity(count)
        for _ in 0..<count {
            guard data.endIndex - cursor >= 12 else { return nil }
            let line = Int(word(data, at: cursor)), column = Int(word(data, at: cursor + 4)), length = Int(word(data, at: cursor + 8))
            cursor += 12
            guard length <= maximumDiagnosticBytes, length <= data.endIndex - cursor,
                  let message = String(data: data[cursor..<(cursor + length)], encoding: .utf8),
                  (line == 0 && column == 0) || (line > 0 && column > 0) else { return nil }
            cursor += length
            warnings.append((message, line, column))
        }
        guard cursor == data.endIndex else { return nil }

        let lines = Set(warnings.lazy.map(\.line).filter { $0 > 0 })
        guard let lastLine = lines.max() else { return warnings }
        var columns: [Int: Int] = [:]
        var line = 1
        var column = 1
        for character in source {
            if character == "\n" || character == "\r\n" {
                if lines.contains(line) { columns[line] = column }
                if line == lastLine { break }
                line += 1
                column = 1
            } else {
                column += 1
            }
        }
        if lines.contains(line) { columns[line] = column }
        return warnings.filter { $0.line == 0 || $0.column <= (columns[$0.line] ?? 0) }
    }

    public static func encodeSourceMap(_ map: [Int32: Range<Int>]) -> Data {
        var out = Data(capacity: map.count * 12)
        for (node, range) in map.sorted(by: { $0.key < $1.key }) {
            append(UInt32(bitPattern: node), to: &out)
            append(UInt32(clamping: range.lowerBound), to: &out)
            append(UInt32(clamping: range.upperBound), to: &out)
        }
        return out
    }

    public static func decodeSourceMap(_ data: Data, nodeCount: Int, sourceUTF16Count: Int) -> [Int32: Range<Int>]? {
        guard let data = LoomDebugSymbols.split(data, nodes: nodeCount)?.map, data.count % 12 == 0, data.count / 12 <= nodeCount, sourceUTF16Count >= 0 else { return nil }
        var out: [Int32: Range<Int>] = [:]
        out.reserveCapacity(data.count / 12)
        for i in stride(from: data.startIndex, to: data.endIndex, by: 12) {
            let node = Int32(bitPattern: word(data, at: i))
            let lower = Int(word(data, at: i + 4)), upper = Int(word(data, at: i + 8))
            guard node >= 0, Int(node) < nodeCount, lower <= upper, upper <= sourceUTF16Count,
                  out.updateValue(lower..<upper, forKey: node) == nil else { return nil }
        }
        return out
    }

    private static func append(_ value: UInt32, to data: inout Data) {
        for shift in stride(from: 0, to: 32, by: 8) { data.append(UInt8(truncatingIfNeeded: value >> shift)) }
    }

    private static func word(_ data: Data, at index: Int) -> UInt32 {
        UInt32(data[index]) | UInt32(data[index + 1]) << 8
            | UInt32(data[index + 2]) << 16 | UInt32(data[index + 3]) << 24
    }
}
