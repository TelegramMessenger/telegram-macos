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

    public static func boundedDiagnostic(_ message: String) -> String {
        let bytes = message.utf8
        var end = bytes.index(bytes.startIndex, offsetBy: maximumDiagnosticBytes, limitedBy: bytes.endIndex) ?? bytes.endIndex
        while end < bytes.endIndex, bytes[end] & 0xc0 == 0x80 {
            bytes.formIndex(before: &end)
        }
        return String(decoding: bytes[..<end], as: UTF8.self)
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
