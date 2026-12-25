import Foundation
import PlatformServices

package protocol WidgetWireValue {
    func write(to writer: inout IsolatedWriter)
}

extension UInt8: WidgetWireValue { package func write(to writer: inout IsolatedWriter) { writer.put(self) } }
extension Int: WidgetWireValue { package func write(to writer: inout IsolatedWriter) { writer.put(Int64(self)) } }
extension Int64: WidgetWireValue { package func write(to writer: inout IsolatedWriter) { writer.put(self) } }
extension Double: WidgetWireValue { package func write(to writer: inout IsolatedWriter) { writer.put(self) } }
extension Bool: WidgetWireValue { package func write(to writer: inout IsolatedWriter) { writer.put(self) } }
extension String: WidgetWireValue { package func write(to writer: inout IsolatedWriter) { writer.put(self) } }
extension Data: WidgetWireValue { package func write(to writer: inout IsolatedWriter) { writer.put(self) } }

extension Optional: WidgetWireValue where Wrapped: WidgetWireValue {
    package func write(to writer: inout IsolatedWriter) { writer.put(self) { $1.write(to: &$0) } }
}

extension Array: WidgetWireValue where Element: WidgetWireValue {
    package func write(to writer: inout IsolatedWriter) { writer.put(self) { $1.write(to: &$0) } }
}

extension Dictionary: WidgetWireValue where Key == String, Value == String {
    package func write(to writer: inout IsolatedWriter) { writer.put(sorted { $0.key < $1.key }) { $0.put([$1.key, $1.value]) } }
}

extension IsolatedWriter {
    package mutating func put(_ values: [WidgetWireValue]) { values.forEach { $0.write(to: &self) } }

    package static func payload(_ values: [WidgetWireValue]) -> Data {
        var writer = IsolatedWriter()
        writer.put(values)
        return writer.data
    }
}

extension IsolatedReader {
    mutating func tag<Tag: RawRepresentable>(_: Tag.Type = Tag.self) throws -> Tag where Tag.RawValue == UInt8 {
        guard let tag = Tag(rawValue: try integer()) else { throw IsolatedFailureCode.malformedInput }
        return tag
    }

    mutating func name<Name: RawRepresentable>(_: Name.Type = Name.self) throws -> Name where Name.RawValue == String {
        guard let name = Name(rawValue: try string(maximum: WidgetEngineLimits.name)) else { throw IsolatedFailureCode.malformedInput }
        return name
    }

    mutating func number(in range: ClosedRange<Int> = 1 ... .max) throws -> Int {
        Int(try integer(in: Int64(range.lowerBound) ... Int64(range.upperBound)))
    }

    mutating func text(maximum: Int) throws -> String? { try optional { try $0.string(maximum: maximum) } }

    mutating func strings() throws -> [String: String] {
        let entries = try array(maximum: WidgetEngineXPCInterface.maxParams) { (try $0.string(maximum: WidgetEngineLimits.field), try $0.string(maximum: WidgetEngineLimits.message)) }
        return try Dictionary(entries) { _, _ in throw IsolatedFailureCode.malformedInput }
    }
}

extension String {
    package func cut(toBytes maximum: Int) -> String {
        let bytes = utf8
        var end = bytes.index(bytes.startIndex, offsetBy: maximum, limitedBy: bytes.endIndex) ?? bytes.endIndex
        while end < bytes.endIndex, bytes[end] & 0xc0 == 0x80 {
            bytes.formIndex(before: &end)
        }
        return String(decoding: bytes[..<end], as: UTF8.self)
    }
}
