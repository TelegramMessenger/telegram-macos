import Foundation
import Testing
import WidgetEngineContract

struct WidgetValidatorDiagnosticsTests {
    private typealias Wire = WidgetValidatorXPCInterface

    private func decode(_ bytes: Data) -> WidgetValidatorReply? {
        Wire.decode(WidgetValidatorReply.self, from: bytes, max: Wire.maxReplyBytes)
    }

    private func packet(_ diagnostics: [[Data]]) -> Data {
        var bytes = Data("WVR1".utf8)
        bytes.append(Data(repeating: 0, count: 16))
        bytes.append(Data(repeating: 0xff, count: 16))
        func writeCount(_ count: Int) {
            for shift in stride(from: 0, to: 32, by: 8) {
                bytes.append(UInt8(truncatingIfNeeded: count >> shift))
            }
        }
        writeCount(diagnostics.count)
        for fields in diagnostics {
            writeCount(fields.count)
            for field in fields {
                writeCount(field.count)
                bytes.append(field)
            }
        }
        return bytes
    }

    @Test func multibyteFieldUsesUTF8ByteLimit() {
        let field = String(repeating: "🙂", count: Wire.maxDiagnosticBytes / 4)
        #expect(field.utf8.count == Wire.maxDiagnosticBytes)
        let reply = WidgetValidatorReply(diagnostics: [[field]])
        #expect(decode(Wire.encode(reply)) == reply)
        let excess = field + "x"
        #expect(Wire.encode(WidgetValidatorReply(diagnostics: [[excess]])).isEmpty)
        #expect(decode(packet([[Data(excess.utf8)]])) == nil)
    }

    @Test func maximumDiagnosticsWithFourFields() {
        let fields = ["engine", "warning", "line", "detail"]
        let rows = Array(repeating: fields, count: Wire.maxDiagnostics)
        let reply = WidgetValidatorReply(diagnostics: rows)
        #expect(decode(Wire.encode(reply)) == reply)
        let records = Array(repeating: fields.map { Data($0.utf8) }, count: Wire.maxDiagnostics)
        #expect(decode(packet(records)) == reply)
        #expect(decode(packet(records + [[]])) == nil)
        #expect(Wire.encode(WidgetValidatorReply(diagnostics: rows + [[]])).isEmpty)
    }

    @Test func malformedSecondDiagnosticRejectsEntireReply() {
        let first = [Data("valid".utf8)]
        let five = ["a", "b", "c", "d", "e"]
        #expect(Wire.encode(WidgetValidatorReply(diagnostics: [five])).isEmpty)
        #expect(decode(packet([first, five.map { Data($0.utf8) }])) == nil)
        #expect(decode(packet([first, [Data([0xc3, 0x28])]])) == nil)
    }
}
