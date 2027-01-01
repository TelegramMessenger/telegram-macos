import XCTest
import WidgetEngineContract
import WidgetEngineCore

private final class FakeValidator: WidgetValidatorRunner {
    var nodeCount = 3
    var stopped: String?
    var log: [String] = []
    var answer: WidgetValidatorReply?

    func begin() { log.append("begin") }
    func apply(_ request: WidgetValidatorRequest) { log.append(request.call.rawValue) }
    func close() { log.append("close") }

    func answer(_ request: WidgetValidatorRequest) -> WidgetValidatorReply? {
        log.append(request.call.rawValue)
        return answer
    }
}

final class WidgetValidatorCoreTests: XCTestCase {
    private typealias Wire = WidgetValidatorXPCInterface
    private let core = WidgetValidatorCore<FakeValidator>()
    private let validator = FakeValidator()

    private func call(_ bytes: Data) throws -> WidgetValidatorReply {
        return try XCTUnwrap(Wire.decode(WidgetValidatorReply.self, from: core.call(bytes), max: Wire.maxReplyBytes))
    }

    private func call(_ request: WidgetValidatorRequest) throws -> WidgetValidatorReply {
        return try call(Wire.encode(request))
    }

    func testOneBatchFromOpenToShutdown() throws {
        let batch = WidgetValidatorRequest(call: .ops, text: "[]", flag: true)
        XCTAssertEqual(try call(batch).stopped, "the widget validator is not open")
        core.send(Wire.encode(WidgetValidatorRequest(call: .markLoaded)))
        XCTAssertNil(core.open { validator })
        XCTAssertEqual(core.open { XCTFail(); return validator }, "the widget validator is already open")

        validator.answer = WidgetValidatorReply(canvasIds: [7], canvasKeys: [0], nodes: 99, stopped: "forged", cpuMs: 99)
        core.record("kind", "detail")
        core.charge(1)
        core.charge(1.5)
        let expected = WidgetValidatorReply(canvasIds: [7], canvasKeys: [0], nodes: 3, cpuMs: 2.5, diagnostics: [["kind", "detail"]])
        XCTAssertEqual(try call(batch), expected)
        core.send(Wire.encode(WidgetValidatorRequest(call: .markLoaded)))
        validator.stopped = "limit"
        XCTAssertEqual(try call(WidgetValidatorRequest(call: .warm)), WidgetValidatorReply(nodes: 3, stopped: "limit"))

        core.close()
        core.close()
        core.send(Wire.encode(WidgetValidatorRequest(call: .markLoaded)))
        XCTAssertEqual(try call(batch).stopped, "the widget validator is not open")
        XCTAssertEqual(core.open { XCTFail(); return validator }, "the widget validator is already open")
        XCTAssertEqual(validator.log, ["begin", "ops", "markLoaded", "warm", "close"])
    }

    func testMalformedRequestsNeverReachTheValidator() throws {
        XCTAssertNil(core.open { validator })
        let full = WidgetValidatorRequest(call: .ops, text: "[]", texts: ["a", ""], flag: true, words: Data([1, 2, 3, 4]), strings: Data(), canvas: Data([5]))
        let request = Wire.encode(full)
        let golden: [UInt8] = [
            0, 0, 0, 3, 0x6f, 0x70, 0x73, 1, 0, 0, 0, 2, 0x5b, 0x5d, 1, 0, 0, 0, 2, 0, 0, 0, 1, 0x61, 0, 0, 0, 0, 1, 1,
            1, 0, 0, 0, 4, 1, 2, 3, 4, 1, 0, 0, 0, 0, 1, 0, 0, 0, 1, 5,
        ]
        XCTAssertEqual([UInt8](request), golden)
        XCTAssertEqual(Wire.decode(WidgetValidatorRequest.self, from: (Data([9]) + request).dropFirst(), max: request.count), full)
        let unknown = Data([0, 0, 0, 3]) + Data("opt".utf8) + request.dropFirst(7)
        let excess = WidgetValidatorRequest(call: .warm, texts: Array(repeating: "", count: Wire.maxListEntries + 1))
        let malformed = [request + Data([0]), unknown, Wire.encode(excess), Data(count: Wire.maxRequestBytes + 1)]
        for bytes in (0 ..< request.count).map({ request.prefix($0) }) + malformed {
            core.send(bytes)
            XCTAssertEqual(try call(bytes), WidgetValidatorReply(stopped: "unreadable widget validator request"))
        }
        let most = Wire.encode(WidgetValidatorRequest(call: .warm, texts: Array(repeating: "", count: Wire.maxListEntries)))
        XCTAssertNotNil(Wire.decode(WidgetValidatorRequest.self, from: most, max: most.count))
        XCTAssertNil(Wire.decode(WidgetValidatorRequest.self, from: request, max: request.count - 1))
        XCTAssertEqual(validator.log, ["begin"])
    }

    func testViolationsAndDiagnosticLimits() throws {
        XCTAssertNil(core.open { validator })
        core.send(Wire.encode(WidgetValidatorRequest(call: .query, text: "{}")))
        XCTAssertEqual(validator.log, ["begin"])
        XCTAssertEqual(try call(WidgetValidatorRequest(call: .binary)).diagnostics, [["protocol-violation", "query needs an answer"], ["protocol-violation", "malformed binary ops for the validator"]])
        for _ in 0 ... Wire.maxDiagnostics { core.record(String(repeating: "k", count: 65), String(repeating: "d", count: Wire.maxDiagnosticBytes + 1)) }
        let row = [String(repeating: "k", count: 64), String(repeating: "d", count: Wire.maxDiagnosticBytes)]
        XCTAssertEqual(try call(WidgetValidatorRequest(call: .warm)).diagnostics, Array(repeating: row, count: Wire.maxDiagnostics))
        XCTAssertEqual(try call(WidgetValidatorRequest(call: .warm)).diagnostics, [])
    }

    func testLongMultibyteDiagnosticsKeepTheReplyReadable() throws {
        XCTAssertNil(core.open { validator })
        core.record("console", String(repeating: "Ж", count: Wire.maxDiagnosticBytes))
        core.record("console", "a" + String(repeating: "🙂", count: Wire.maxDiagnosticBytes))
        core.record(String(repeating: "Ж", count: 64), "")
        let cut = [String(repeating: "Ж", count: Wire.maxDiagnosticBytes / 2), "a" + String(repeating: "🙂", count: Wire.maxDiagnosticBytes / 4 - 1)]
        XCTAssertEqual(try call(WidgetValidatorRequest(call: .warm)).diagnostics, cut.map { ["console", $0] } + [[String(repeating: "Ж", count: 32), ""]])
    }

    func testReplyRejectsTruncatedTrailingAndChangedBytes() {
        let reply = WidgetValidatorReply(text: "é🙂", canvasIds: [-1], canvasKeys: [2], nodes: 24, stopped: "limit", cpuMs: 1.25, diagnostics: [["test", "details"]])
        let bytes = Wire.encode(reply)
        XCTAssertEqual(Wire.decode(WidgetValidatorReply.self, from: (Data([1, 2, 3]) + bytes).dropFirst(3), max: bytes.count), reply)
        XCTAssertNil(Wire.decode(WidgetValidatorReply.self, from: bytes, max: bytes.count - 1))
        XCTAssertNil(Wire.decode(WidgetValidatorReply.self, from: bytes + Data([0]), max: bytes.count + 1))
        for end in 0 ..< bytes.count { XCTAssertNil(Wire.decode(WidgetValidatorReply.self, from: bytes.prefix(end), max: bytes.count)) }
        for index in bytes.indices {
            var changed = bytes
            changed[index] ^= 0xff
            if let decoded = Wire.decode(WidgetValidatorReply.self, from: changed, max: bytes.count) {
                XCTAssertEqual(Wire.encode(decoded), changed)
            }
        }
        XCTAssertFalse(Wire.encode(WidgetValidatorReply(canvasIds: Array(repeating: 0, count: Wire.maxOpsPerBatch))).isEmpty)
        XCTAssertTrue(Wire.encode(WidgetValidatorReply(canvasIds: Array(repeating: 0, count: Wire.maxOpsPerBatch + 1))).isEmpty)
        XCTAssertTrue(Wire.encode(WidgetValidatorReply(text: String(repeating: "x", count: Wire.maxReplyBytes))).isEmpty)
    }

    func testClientBoundsReplies() {
        func fits(_ count: Int, _ requestBytes: Int) -> Bool { Wire.replyFits(WidgetValidatorReply(text: String(repeating: "x", count: count)), requestBytes: requestBytes) }
        XCTAssertTrue(Wire.replyFits(nil, requestBytes: 0))
        XCTAssertTrue(fits(4096 + Wire.replySlack, 1024))
        XCTAssertFalse(fits(4097 + Wire.replySlack, 1024))
        XCTAssertEqual([-5, .max, 12].map(Wire.clampedNodes), [0, Wire.maxNodes, 12])
        XCTAssertEqual([.nan, -1, .infinity, 0, 1e9, 2].map { Wire.clampedCpuMs($0, elapsedMs: 5) }, [nil, nil, nil, nil, 5, 2])
        XCTAssertEqual(Wire.clampedCpuMs(1e9, elapsedMs: 1e9), 60_000)
    }
}
