import Foundation
import PlatformServices
import WidgetEngineContract
import XCTest

final class WidgetEngineWireTests: XCTestCase {
    private typealias Wire = (kind: UInt16, body: Data)

    private let events: [WidgetEngineEvent] = [
        .taskStarted, .taskCompleted, .ops("[]", canvas: Data([1])), .ops("", canvas: nil), .binaryOps(words: Data([1, 0, 0, 0]), strings: Data(), canvas: Data()), .listen("[]"),
        .preventDefault("[]"), .anim("[]"), .requestsFrame, .log("warn", text: "é"), .diag("kind", detail: ""), .bridge("openLink", args: Data([0])), .copyText("x"),
        .request(-1, data: "d", wallet: true), .wallet(2, payload: Data([3])), .storage(Data()), .resizeAnchor("top"), .watchesPublicData(false), .loaded, .stats(Data(count: 8)), .died("reason"),
    ]

    private func assertOnlyTheExactBytesAreRead(_ wire: Wire, _ reads: (Wire) -> Bool, line: UInt = #line) {
        XCTAssertTrue(reads(wire), "\(wire)", line: line)
        for length in 0 ..< wire.body.count { XCTAssertFalse(reads((wire.kind, wire.body.prefix(length))), "\(wire) \(length)", line: line) }
        XCTAssertFalse(reads((wire.kind, wire.body + [0])), "\(wire)", line: line)
    }

    func testEveryEventSurvivesAndTruncatedOrLongerBytesDoNot() {
        for event in events {
            XCTAssertEqual(WidgetEngineEvent(kind: event.encoded.kind, body: event.encoded.body), event)
            assertOnlyTheExactBytesAreRead(event.encoded) { WidgetEngineEvent(kind: $0.kind, body: $0.body) != nil }
        }
        XCTAssertEqual(Set(events.map(\.encoded.kind)).count, 20)
    }

    func testUnknownKindsForgedLengthsAndBadTextAreRefused() {
        for kind in [0, 21, WidgetEngineEvent.query, .max] as [UInt16] {
            XCTAssertNil(WidgetEngineEvent(kind: kind, body: Data()))
        }
        let log = WidgetEngineEvent.log("", text: "").encoded.kind
        for body in [Data([0xff, 0xff, 0xff, 0xff]), Data([0, 0, 0, 1, 0xff]), Data([0, 0, 0, 2, 0xc0, 0x80])] {
            XCTAssertNil(WidgetEngineEvent(kind: log, body: body + Data(count: 4)))
        }
    }

    func testAnswersRefuseTruncatedAndLongerBytes() {
        let text = WidgetEngineWire.encode(text: "x"), none = WidgetEngineWire.encode(text: nil), answer = WidgetEngineWire.encode(answer: "{}", binary: Data([1, 2]))
        XCTAssertEqual(WidgetEngineWire.text(text), .some("x"))
        XCTAssertEqual(WidgetEngineWire.text(none), .some(nil))
        XCTAssertEqual(WidgetEngineWire.answer(answer)?.json, "{}")
        XCTAssertEqual(WidgetEngineWire.answer(answer)?.binary, Data([1, 2]))
        XCTAssertEqual(WidgetEngineWire.flag(WidgetEngineWire.encode(flag: true)), true)
        func damaged(_ bytes: Data) -> [Data] { (0 ..< bytes.count).map { Data(bytes.prefix($0)) } + [bytes + [0]] }
        for bad in damaged(text) + damaged(none) + [Data([1, 0, 0, 0, 1, 0xff])] {
            if case .some = WidgetEngineWire.text(bad) { XCTFail("\(Array(bad))") }
        }
        for bad in damaged(answer) { XCTAssertNil(WidgetEngineWire.answer(bad)) }
        for bad in [Data(), Data([2]), Data([1, 0])] { XCTAssertNil(WidgetEngineWire.flag(bad)) }
        let input = WidgetEngineWire.encodeOpen(features: "a,b", backend: "nova")
        guard case let .open(.engine(features, backend), _)? = WidgetEngineWire.input(input) else { return XCTFail() }
        XCTAssertEqual([features, backend], ["a,b", "nova"])
        for bad in damaged(input) + damaged(WidgetEngineWire.encode(.morph("<b>"))) + damaged(WidgetEngineWire.encode(.collectGarbage)) {
            XCTAssertNil(WidgetEngineWire.input(bad))
        }
        let open = WidgetValidatorCall.encodeOpen(theme: "dark", shared: true, icons: false)
        XCTAssertEqual(WidgetValidatorCall.decodeOpen(open)?.theme, "dark")
        XCTAssertNil(WidgetValidatorCall.decodeOpen(open.dropLast()))
        XCTAssertNil(WidgetValidatorCall.decodeOpen(WidgetValidatorCall.encodeOpen(theme: String(repeating: "x", count: 4097), shared: true, icons: false)))
    }
}
