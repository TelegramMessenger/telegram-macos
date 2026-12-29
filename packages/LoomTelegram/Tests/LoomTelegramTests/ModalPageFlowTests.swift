import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class ModalPageFlowTests: XCTestCase {
    private let root = """
    meta presentation = "modal"
    meta button = "Modal.Done"

    import ui

    state provider = "openai"
    state connected = ""

    on open() { ui.push("test.key", ["provider": provider, "attempt": 1], "keyDone") }
    on keyDone(name) { if name != "" { connected = name; ui.done(true) } }

    Screen { Card { LinkRow(title: connected, id: "connected") } }
    """

    private let page = """
    title "Agent.ProviderController.APIKey"

    import ui

    state provider = ""
    state attempt = 0
    state key = ""

    on primary() { ui.done(provider + ":" + key) }

    Screen { Card { InputRow(text: $key, id: "key", placeholder: "Key") } }
    """

    private func runtime(_ source: String, state: [String: Value] = [:], _ log: @escaping (String, [Value]) -> Void) throws -> LoomRustSession {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("ui.push") { args, _ in log("push", args) }
        libraries.implementAction("ui.done") { args, _ in log("done", args) }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRustSession(document: document, initialState: state, libraries: libraries, trust: .app)
        _ = runtime.flush()
        return runtime
    }

    func testPushCarriesScreenStateAndReplyEvent() throws {
        var calls: [(String, [Value])] = []
        let runtime = try runtime(root) { calls.append(($0, $1)) }
        XCTAssertTrue(runtime.handle("open"))
        _ = runtime.flush()
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls[0].0, "push")
        XCTAssertEqual(calls[0].1.first, .string("test.key"))
        guard calls[0].1.count == 3, case let .record(state) = calls[0].1[1] else { return XCTFail("push args \(calls[0].1)") }
        XCTAssertEqual(state["provider"], .string("openai"))
        XCTAssertEqual(state["attempt"], .int(1))
        XCTAssertEqual(calls[0].1[2], .string("keyDone"))
    }

    func testPageResultRunsTheRootHandler() throws {
        var calls: [(String, [Value])] = []
        let root = try runtime(root) { calls.append(($0, $1)) }
        let page = try runtime(page, state: ["provider": .string("openai"), "attempt": .int(1)]) { calls.append(($0, $1)) }
        page.set("key", .string("sk-1"))
        XCTAssertTrue(page.handle("primary"))
        _ = page.flush()
        XCTAssertEqual(calls.last?.0, "done")
        let reply = try XCTUnwrap(calls.last?.1.first)
        XCTAssertEqual(reply, .string("openai:sk-1"))
        calls.removeAll()
        XCTAssertTrue(root.handle("keyDone", [reply]))
        _ = root.flush()
        XCTAssertEqual(root.value(of: "connected"), .string("openai:sk-1"))
        XCTAssertEqual(calls.map { $0.0 }, ["done"])
        XCTAssertEqual(calls.first?.1.first, .bool(true))
    }

    func testEmptyReplyKeepsTheRootOpen() throws {
        var calls: [String] = []
        let root = try runtime(root) { name, _ in calls.append(name) }
        XCTAssertTrue(root.handle("keyDone", [.string("")]))
        _ = root.flush()
        XCTAssertEqual(calls, [])
        XCTAssertEqual(root.value(of: "connected"), .string(""))
    }

    func testPushNeedsAppTrust() {
        let libraries = LoomTelegramLibraries.registry()
        XCTAssertThrowsError(try LoomCompiler.compile(root, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user)) { XCTAssertTrue("\($0)".contains("ui.push"), "\($0)") }
    }

    func testPushIsDeclared() throws {
        let function = try XCTUnwrap(LoomTelegramLibraries.ui.functions.first { $0.name == "ui.push" })
        XCTAssertEqual(function.parameters, ["screen", "state", "event"])
    }

    func testModalPageGradientStopsStayFiniteAndMonotonicAcrossHeights() throws {
        func stops(height: Int) throws -> [Double] {
            let source = """
            ModalPage(height: \(height), title: "Title", accept: "OK") {
                Text("Body")
            }
            """
            let libraries = LoomTelegramLibraries.registry()
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            let runtime = LoomRustSession(document: document, libraries: libraries, trust: .app)
            _ = runtime.flush()
            var result: [Double] = []
            func visit(_ element: Element) {
                if case let .record(gradient) = element.style.gradient,
                   case let .list(stops)? = gradient["stops"] {
                    result.append(contentsOf: stops.map { $0.asDouble ?? .nan })
                }
                for child in element.children { visit(child) }
            }
            visit(runtime.root)
            return result
        }

        for height in [0, 40, 100, 400] {
            let values = try stops(height: height)
            XCTAssertEqual(values.count, 4)
            var previous = -Double.infinity
            for stop in values {
                XCTAssertTrue(stop.isFinite, "Non-finite gradient stop \(stop) for height \(height)")
                XCTAssertGreaterThanOrEqual(stop, 0, "Negative gradient stop \(stop) for height \(height)")
                XCTAssertLessThanOrEqual(stop, 1, "Out-of-range gradient stop \(stop) for height \(height)")
                XCTAssertGreaterThanOrEqual(stop, previous, "Non-monotonic gradient stops \(values) for height \(height)")
                previous = stop
            }
        }
        let normal = try stops(height: 400)
        XCTAssertEqual(normal[0], 0, accuracy: 1e-9)
        XCTAssertEqual(normal[1], 56.0 / 400.0, accuracy: 1e-9)
        XCTAssertEqual(normal[2], 1.0 - 60.0 / 400.0, accuracy: 1e-9)
        XCTAssertEqual(normal[3], 1, accuracy: 1e-9)
    }
}
