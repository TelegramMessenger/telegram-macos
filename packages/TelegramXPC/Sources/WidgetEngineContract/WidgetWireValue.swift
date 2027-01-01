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
    package static func payload(_ values: [WidgetWireValue]) -> Data { write { $0.put(values) } }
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
