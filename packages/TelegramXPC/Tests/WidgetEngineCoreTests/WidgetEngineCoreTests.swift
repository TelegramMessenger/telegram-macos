import XCTest
import WidgetEngineContract
import WidgetEngineCore

private enum Backend: String {
    case nova
    case native
}

private final class FakeEngine: WidgetEngineRunner {
    let features: Set<String>
    var pending: Set<Int> = [7]
    var log: [String] = []

    init(features: Set<String>) {
        self.features = features
    }

    func apply(_ message: WidgetEngineMessage<Int>) {
        switch message {
        case let .start(html, config): log.append("start \(html) \(config)")
        case let .event(json): log.append("event \(json)")
        case let .answer(id, _, result, _): if pending.remove(id) != nil { log.append("answer \(id) \(result ?? "nil")") }
        default: log.append("other")
        }
    }

    func close() { log.append("close") }
}

final class WidgetEngineCoreTests: XCTestCase {
    private typealias Core = WidgetEngineCore<FakeEngine>
    private typealias Message = WidgetEngineMessage<Int>

    private func open(_ core: Core, features: String = "", backend: String = "nova") -> (engine: FakeEngine?, failure: String?) {
        var engine: FakeEngine?
        let failure = core.open(features: features, backend: backend) { (features, _: Backend) in
            engine = FakeEngine(features: features)
            return engine!
        }
        return (engine, failure)
    }

    func testOpenRefusalsNeverMakeAnEngine() {
        let long = String(repeating: "f", count: 4097)
        let cases: [(sandboxed: Bool, required: String?, features: String, backend: String, failure: String)] = [
            (false, nil, "", "nova", "the widget engine service is not sandboxed"),
            (true, nil, long, "nova", "invalid widget options"),
            (true, nil, "", long, "invalid widget options"),
            (true, "nova", "", "boxed", "unknown widget engine backend"),
            (true, "nova", "", "native", "the widget engine service runs only nova"),
        ]
        for item in cases {
            let result = open(Core(sandboxed: item.sandboxed, requiredBackend: item.required), features: item.features, backend: item.backend)
            XCTAssertNil(result.engine)
            XCTAssertEqual(result.failure, item.failure)
        }
    }

    func testOneWidgetFromOpenToShutdown() throws {
        let core = Core(sandboxed: true, requiredBackend: nil)
        XCTAssertEqual(core.send(.start(html: "early", config: 1)), .notOpen)
        XCTAssertEqual(core.send(.event("early")), .notOpen)
        XCTAssertNil(core.engine(for: .evaluate("early")))
        let engine = try XCTUnwrap(open(core, features: "b,,a").engine)
        XCTAssertEqual(engine.features, ["a", "b"])
        XCTAssertNil(open(core).engine)
        XCTAssertNil(open(core).failure)
        XCTAssertEqual(open(core, backend: "native").failure, "the widget engine backend is already set")

        XCTAssertNil(core.send(.start(html: "<p>", config: 2)))
        XCTAssertEqual(core.send(.start(html: String(repeating: "x", count: (4 << 20) + 1), config: 3)), .invalid)
        XCTAssertNil(core.send(.event("{}")))
        XCTAssertTrue(core.engine(for: .morph("<b>")) === engine)
        XCTAssertNil(core.engine(for: .morph(String(repeating: "x", count: (4 << 20) + 1))))

        core.close()
        core.close()
        XCTAssertEqual(core.send(.event("late")), .notOpen)
        XCTAssertNil(core.engine(for: .morph("late")))
        XCTAssertEqual(open(core).failure, "the widget engine session is closed")
        XCTAssertEqual(engine.log, ["start <p> 2", "event {}", "close"])
    }

    func testAnswerForAnotherSessionOrRequestIsDropped() throws {
        let first = Core(sandboxed: true, requiredBackend: nil), second = Core(sandboxed: true, requiredBackend: nil)
        let owner = try XCTUnwrap(open(first).engine), other = try XCTUnwrap(open(second).engine)
        other.pending = []
        for (core, id) in [(second, 7), (first, 8), (first, 7), (first, 7)] {
            core.send(.answer(request: id, answered: true, result: "ok", failure: nil))
        }
        XCTAssertEqual(owner.log, ["answer 7 ok"])
        XCTAssertEqual(other.log, [])
    }

    func testPriorityIsHeldOnceAndReleasedOnShutdown() {
        let core = Core(sandboxed: true, requiredBackend: nil)
        var released: [Int] = []
        core.holdPriority { released.append(1) }
        core.holdPriority { released.append(2) }
        XCTAssertEqual(released, [1])
        XCTAssertTrue(core.holdsPriority)
        core.close()
        core.holdPriority { released.append(3) }
        core.releasePriority()
        XCTAssertEqual(released, [1, 2, 3])
        XCTAssertFalse(core.holdsPriority)
    }

    func testMessageLimits() {
        func text(_ count: Int) -> String { String(repeating: "x", count: count) }
        let params = Dictionary(uniqueKeysWithValues: (0 ... 4096).map { (String($0), "") })
        let limits: [(allowed: Message, refused: Message)] = [
            (.start(html: text(4 << 20), config: 0), .start(html: text((4 << 20) + 1), config: 0)),
            (.event(text(1 << 20)), .event(text((1 << 20) + 1))),
            (.event(text(1 << 20)), .event(text((1 << 20) - 1) + "é")),
            (.activationEvent(text(1 << 20), gesture: 1), .activationEvent(text((1 << 20) + 1), gesture: 1)),
            (.resize(text(1 << 20)), .resize(text((1 << 20) + 1))),
            (.frame(-1), .frame(.nan)),
            (.viewport(width: 4096, height: 16384, dpr: 4), .viewport(width: 4097, height: 1, dpr: 1)),
            (.viewport(width: 1, height: 1, dpr: 1), .viewport(width: 1, height: 16385, dpr: 1)),
            (.viewport(width: 1, height: 1, dpr: 1), .viewport(width: 0, height: 1, dpr: 1)),
            (.viewport(width: 1, height: 1, dpr: 1), .viewport(width: 1, height: .infinity, dpr: 1)),
            (.viewport(width: 1, height: 1, dpr: 1), .viewport(width: 1, height: 1, dpr: 0.5)),
            (.theme(text(64), params: params.filter { $0.key != "0" }), .theme("", params: params)),
            (.theme("", params: [text(4096): text(1 << 20)]), .theme(text(65), params: [:])),
            (.theme("", params: [:]), .theme("", params: [text(4097): ""])),
            (.theme("", params: [:]), .theme("", params: ["": text((1 << 20) + 1)])),
            (.contentSafeArea([0, 1, 2, 3, 4, 5]), .contentSafeArea([0, 1, 2, 3, 4])),
            (.contentSafeArea([0, 1, 2, 3, 4, 5]), .contentSafeArea([0, 1, 2, 3, 4, .nan])),
            (.data(chat: text(1 << 20), public: nil), .data(chat: text((1 << 20) + 1), public: nil)),
            (.data(chat: nil, public: text(1 << 20)), .data(chat: nil, public: text((1 << 20) + 1))),
            (.stop(text(4096)), .stop(text(4097))),
            (.answer(request: 1, answered: false, result: nil, failure: text(64)), .answer(request: 1, answered: false, result: nil, failure: text(65))),
            (.answer(request: 1, answered: true, result: text(1 << 20), failure: nil), .answer(request: 1, answered: true, result: text((1 << 20) + 1), failure: nil)),
            (.answer(request: 1, answered: true, result: nil, failure: nil), .answer(request: 1, answered: true, result: nil, failure: "TIMEOUT")),
            (.answer(request: 1, answered: false, result: nil, failure: nil), .answer(request: 1, answered: false, result: "late", failure: nil)),
        ]
        for (index, limit) in limits.enumerated() {
            XCTAssertTrue(limit.allowed.isAdmitted, "\(index)")
            XCTAssertFalse(limit.refused.isAdmitted, "\(index)")
        }
        XCTAssertTrue(WidgetEngineCall.evaluate(text(1 << 20)).isAdmitted)
        XCTAssertFalse(WidgetEngineCall.evaluate(text((1 << 20) + 1)).isAdmitted)
    }

    func testNumberListsRejectTruncatedOversizedAndInfiniteInput() {
        typealias Wire = WidgetEngineXPCInterface
        XCTAssertEqual(Wire.encode(doubles: [1, -2.5]), Data([0, 0, 0, 0, 0, 0, 0xf0, 0x3f, 0, 0, 0, 0, 0, 0, 4, 0xc0]))
        XCTAssertEqual(Wire.decode(doubles: (Data([0]) + Wire.encode(doubles: [1, 2.5])).dropFirst(), max: 2), [1, 2.5])
        for bytes in [Data([1, 2, 3]), Data(count: 24), Wire.encode(doubles: [.infinity]), Wire.encode(doubles: [.nan])] {
            XCTAssertNil(Wire.decode(doubles: bytes, max: 2))
        }
        XCTAssertEqual(Wire.decode(features: Wire.encode(features: ["b", "a"])), ["a", "b"])
    }
}

private final class FakeRole: WidgetSessionRole {
    let kind: String
    var closes = 0

    init(_ kind: String) {
        self.kind = kind
    }

    func close() { closes += 1 }
}

final class WidgetSessionBindingTests: XCTestCase {
    func testFirstMessageFixesTheRoleUntilDisconnect() {
        let binding = WidgetSessionBinding<FakeRole>()
        let role = FakeRole("engine")
        XCTAssertTrue(binding.isUnbound)
        guard case .bound(let bound) = binding.bind("engine", make: { role }), bound === role else { return XCTFail() }
        guard case .bound(let again) = binding.bind("engine", make: { XCTFail(); return nil }), again === role else { return XCTFail() }
        guard case .conflict = binding.bind("validator", make: { XCTFail(); return nil }) else { return XCTFail() }
        XCTAssertFalse(binding.isUnbound)
        XCTAssertEqual(role.closes, 0)

        binding.end()
        binding.end()
        XCTAssertEqual(role.closes, 1)
        XCTAssertNil(binding.current)
        XCTAssertFalse(binding.isUnbound)
        guard case .ended = binding.bind("engine", make: { XCTFail(); return nil }) else { return XCTFail() }
    }

    func testDisconnectBeforeTheFirstMessageMakesNothing() {
        let binding = WidgetSessionBinding<FakeRole>()
        guard case .ended = binding.bind("engine", make: { nil }) else { return XCTFail() }
        XCTAssertTrue(binding.isUnbound)
        binding.end()
        guard case .ended = binding.bind("engine", make: { XCTFail(); return nil }) else { return XCTFail() }
    }
}
