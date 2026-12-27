import ExportArchive
import Foundation
import TelegramRust

struct ExportText {
    static let batch = 1 << 18

    var bytes: [UInt8] = []

    init() {}

    init(_ write: (inout ExportText) -> Void) {
        write(&self)
    }

    mutating func put(tag: UInt8) {
        bytes.append(tag)
    }

    mutating func put(_ value: Bool) {
        bytes.append(value ? 1 : 0)
    }

    mutating func put(_ value: Int32) {
        ExportWire.appendU32(UInt32(bitPattern: value), to: &bytes)
    }

    mutating func put(_ value: Int64) {
        ExportWire.appendU64(UInt64(bitPattern: value), to: &bytes)
    }

    mutating func put(_ value: Int) {
        put(Int64(value))
    }

    mutating func put(_ value: String) {
        ExportWire.appendString(value, to: &bytes)
    }

    mutating func put<Value>(_ value: Value?, _ write: (inout ExportText, Value) -> Void) {
        put(value != nil)
        if let value { write(&self, value) }
    }

    mutating func put(_ value: String?) {
        put(value) { $0.put($1) }
    }

    mutating func put<Value>(_ values: [Value], _ write: (inout ExportText, Value) -> Void) {
        put(Int32(values.count))
        for value in values { write(&self, value) }
    }

    func answer(_ function: (UInt64, UnsafePointer<UInt8>, Int) -> TelegramRustAnswer, _ id: UInt64 = 0) throws -> [UInt8] {
        guard let answer = function(id, bytes, bytes.count).bytes else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return answer
    }

    func object(_ function: (UInt64, UnsafePointer<UInt8>, Int) -> TelegramRustAnswer) throws -> ExportTextObject {
        guard let id = function(0, bytes, bytes.count).object else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return ExportTextObject(id: id)
    }
}

final class ExportTextObject {
    let id: UInt64

    init(id: UInt64) {
        self.id = id
    }

    deinit {
        _ = loom_bridge_free(id)
    }
}
