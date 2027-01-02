import Foundation
import LoomWireBytes

enum WidgetValidatorReplyWire {
    private typealias Limits = WidgetValidatorXPCInterface

    static func encode(_ reply: WidgetValidatorReply) -> Data {
        var bytes = Data()
        func put<Word: FixedWidthInteger & UnsignedInteger>(_ word: Word) { LoomWireBytes.append(word, to: &bytes) }
        func text(_ text: String?, _ maximum: Int) -> Bool {
            guard let text else { put(UInt32.max); return true }
            let count = text.utf8.count
            guard count <= maximum, count <= Limits.maxReplyBytes - bytes.count - 4 else { return false }
            put(UInt32(count))
            bytes.append(contentsOf: text.utf8)
            return true
        }
        func numbers(_ values: [Int]?) -> Bool {
            guard let values else { put(UInt32.max); return true }
            guard values.count <= Limits.maxOpsPerBatch, values.count <= (Limits.maxReplyBytes - bytes.count - 4) / 8 else { return false }
            put(UInt32(values.count))
            var raw = [UInt8](repeating: 0, count: values.count * 8)
            for (index, value) in values.enumerated() { for byte in 0..<8 { raw[index * 8 + byte] = UInt8(truncatingIfNeeded: value >> (byte * 8)) } }
            bytes.append(contentsOf: raw)
            return true
        }
        put(0x3152_5657 as UInt32)
        put(UInt64(bitPattern: Int64(reply.nodes)))
        put(reply.cpuMs.bitPattern)
        guard text(reply.text, Limits.maxReplyBytes), text(reply.stopped, Limits.maxDiagnosticBytes),
              numbers(reply.canvasIds), numbers(reply.canvasKeys), reply.diagnostics.count <= Limits.maxDiagnostics else { return Data() }
        put(UInt32(reply.diagnostics.count))
        for diagnostic in reply.diagnostics {
            guard diagnostic.count <= 4 else { return Data() }
            put(UInt32(diagnostic.count))
            guard diagnostic.allSatisfy({ text($0, Limits.maxDiagnosticBytes) }) else { return Data() }
        }
        return bytes
    }
}
