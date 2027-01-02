import Foundation
import WidgetEngineContract
import XCTest

final class WidgetEngineWireTests: XCTestCase {
    func testEventReplyAndOpenBridgesRoundTrip() {
        let events: [WidgetEngineEvent] = [
            .ops("[]", canvas: Data([1])),
            .request(-1, data: "d", wallet: true),
            .log("warn", text: "é"),
        ]
        for event in events {
            XCTAssertEqual(WidgetEngineEvent(kind: event.encoded.kind, body: event.encoded.body), event)
        }
        XCTAssertNil(WidgetEngineEvent(kind: 0, body: Data()))
        XCTAssertEqual(WidgetEngineWire.text(WidgetEngineWire.encode(text: "x")), .some("x"))
        XCTAssertEqual(WidgetEngineWire.text(WidgetEngineWire.encode(text: nil)), .some(nil))
        let answer = WidgetEngineWire.encode(answer: "{}", binary: Data([1, 2]))
        XCTAssertEqual(WidgetEngineWire.answer(answer)?.json, "{}")
        XCTAssertEqual(WidgetEngineWire.answer(answer)?.binary, Data([1, 2]))
        XCTAssertEqual(WidgetEngineWire.flag(WidgetEngineWire.encode(flag: true)), true)
        XCTAssertNil(WidgetEngineWire.flag(Data([2])))
        let open = WidgetValidatorCall.encodeOpen(theme: "dark", shared: true, icons: false)
        XCTAssertEqual(WidgetValidatorCall.decodeOpen(open)?.theme, "dark")
        XCTAssertNil(WidgetValidatorCall.decodeOpen(open.dropLast()))
    }
}
