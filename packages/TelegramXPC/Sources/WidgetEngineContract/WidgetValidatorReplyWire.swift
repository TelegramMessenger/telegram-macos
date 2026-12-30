import Foundation
import LoomWireBytes

enum WidgetValidatorReplyWire {
    private typealias Limits = WidgetValidatorXPCInterface
    private static let magic: UInt32 = 0x3152_5657
    private static let absent: UInt32 = .max

    static func encode(_ reply: WidgetValidatorReply) -> Data {
        var bytes = Data()
        LoomWireBytes.append(magic, to: &bytes)
        LoomWireBytes.append(UInt64(bitPattern: Int64(reply.nodes)), to: &bytes)
        LoomWireBytes.append(reply.cpuMs.bitPattern, to: &bytes)
        guard append(reply.text, to: &bytes, maximum: Limits.maxReplyBytes),
              append(reply.stopped, to: &bytes, maximum: Limits.maxDiagnosticBytes),
              append(reply.canvasIds, to: &bytes), append(reply.canvasKeys, to: &bytes),
              reply.diagnostics.count <= Limits.maxDiagnostics else { return Data() }
        LoomWireBytes.append(UInt32(reply.diagnostics.count), to: &bytes)
        for diagnostic in reply.diagnostics {
            guard diagnostic.count <= 4 else { return Data() }
            LoomWireBytes.append(UInt32(diagnostic.count), to: &bytes)
            for field in diagnostic {
                guard append(field, to: &bytes, maximum: Limits.maxDiagnosticBytes) else { return Data() }
            }
        }
        return bytes
    }

    private static func append(_ text: String?, to bytes: inout Data, maximum: Int) -> Bool {
        guard let text else { LoomWireBytes.append(absent, to: &bytes); return true }
        let count = text.utf8.count
        guard count <= maximum, count <= Limits.maxReplyBytes - bytes.count - 4 else { return false }
        LoomWireBytes.append(UInt32(count), to: &bytes)
        bytes.append(contentsOf: text.utf8)
        return true
    }

    private static func append(_ values: [Int]?, to bytes: inout Data) -> Bool {
        guard let values else { LoomWireBytes.append(absent, to: &bytes); return true }
        guard values.count <= Limits.maxOpsPerBatch, values.count <= (Limits.maxReplyBytes - bytes.count - 4) / 8 else { return false }
        LoomWireBytes.append(UInt32(values.count), to: &bytes)
        var raw = [UInt8](repeating: 0, count: values.count * 8)
        for (index, value) in values.enumerated() { for byte in 0..<8 { raw[index * 8 + byte] = UInt8(truncatingIfNeeded: value >> (byte * 8)) } }
        bytes.append(contentsOf: raw)
        return true
    }

    static func decode(_ bytes: Data, maximum: Int) -> WidgetValidatorReply? {
        guard bytes.count <= min(maximum, Limits.maxReplyBytes) else { return nil }
        var cursor = Reader(bytes)
        return try? cursor.reply()
    }

    private struct Reader {
        enum Failure: Error { case invalid }

        let bytes: Data
        var offset: Int

        init(_ bytes: Data) {
            self.bytes = bytes
            offset = bytes.startIndex
        }

        var remaining: Int { bytes.endIndex - offset }

        mutating func read<T: FixedWidthInteger & UnsignedInteger>(_ type: T.Type) throws -> T {
            let size = MemoryLayout<T>.size
            guard size <= remaining else { throw Failure.invalid }
            let value = LoomWireBytes.word(bytes, at: offset, as: type)
            offset += size
            return value
        }

        mutating func text(maximum: Int) throws -> String? {
            let size = try read(UInt32.self)
            if size == absent { return nil }
            let length = Int(size)
            guard length <= maximum, length <= remaining,
                  let text = String(data: bytes[offset..<(offset + length)], encoding: .utf8) else { throw Failure.invalid }
            offset += length
            return text
        }

        mutating func array() throws -> [Int]? {
            let field = try read(UInt32.self)
            if field == absent { return nil }
            let count = Int(field)
            guard count <= Limits.maxOpsPerBatch, count <= remaining / 8 else { throw Failure.invalid }
            defer { offset += count * 8 }
            return (0..<count).map { index in (0..<8).reduce(0) { $0 | Int(bytes[offset + index * 8 + $1]) << ($1 * 8) } }
        }

        mutating func reply() throws -> WidgetValidatorReply {
            guard try read(UInt32.self) == magic else { throw Failure.invalid }
            let nodes = Int(Int64(bitPattern: try read(UInt64.self)))
            let elapsed = Double(bitPattern: try read(UInt64.self))
            let text = try text(maximum: Limits.maxReplyBytes)
            let stopped = try self.text(maximum: Limits.maxDiagnosticBytes)
            let ids = try array()
            let keys = try array()
            let count = Int(try read(UInt32.self))
            guard count <= Limits.maxDiagnostics else { throw Failure.invalid }
            var diagnostics: [[String]] = []
            diagnostics.reserveCapacity(count)
            for _ in 0..<count {
                let fields = Int(try read(UInt32.self))
                guard fields <= 4 else { throw Failure.invalid }
                var item: [String] = []
                for _ in 0..<fields {
                    guard let value = try self.text(maximum: Limits.maxDiagnosticBytes) else { throw Failure.invalid }
                    item.append(value)
                }
                diagnostics.append(item)
            }
            guard remaining == 0 else { throw Failure.invalid }
            return WidgetValidatorReply(text: text, canvasIds: ids, canvasKeys: keys, nodes: nodes,
                                        stopped: stopped, cpuMs: elapsed, diagnostics: diagnostics)
        }
    }
}
