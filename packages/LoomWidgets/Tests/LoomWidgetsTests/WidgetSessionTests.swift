import LoomCompiler
import LoomCompilerXPC
import LoomCore
import LoomUI
@testable import LoomWidgets
import XCTest

final class WidgetSessionTests: XCTestCase {
    private final class Host {
        let session: LoomWidgetSession
        let view: LoomView
        var runtime: LoomRustSession { view.runtime }

        init(_ session: LoomWidgetSession) {
            self.session = session
            view = session.makeView(width: 320)
        }

        func tap(_ id: String, directInput: Bool = true) throws {
            var found: Element?
            runtime.root.forEachDescendant { if $0.style.id == id { found = $0 } }
            let element = try XCTUnwrap(found, id)
            runtime.perform(action: try XCTUnwrap(element.style.onTap, id), on: element, directInput: directInput)
        }
    }

    private var asked: [String] = []
    private var requests: [String] = []
    private var pending: ((Result<String?, LoomWidgetRequestFailure>) -> Void)?
    private var time: TimeInterval = 100

    private func host(_ source: String, state: [String: Value] = [:], canRequest: Bool = true) throws -> Host {
        let document = try LoomCompilerClient.inProcess().compileWidget(source).document
        return Host(LoomWidgetSession(document: document, state: state, theme: .light, locale: "en", canRequest: canRequest,
                                      ask: { [unowned self] in asked.append($0) },
                                      request: { [unowned self] data, done in requests.append(data); pending = done },
                                      now: { [unowned self] in time }))
    }

    func testAskNeedsAClickAndWaitsThreeSeconds() throws {
        let host = try host(LoomWidgetsTests.weather)
        try host.tap("ask", directInput: false)
        XCTAssertEqual(asked, [], "a script can't ask")
        try host.tap("ask")
        time += LoomWidgetSession.askInterval - 0.1
        try host.tap("ask")
        XCTAssertEqual(asked, ["What about tomorrow?"])
        time += 0.1
        try host.tap("ask")
        XCTAssertEqual(asked.count, 2)
        host.session.handle("ask", [.string("scripted")])
        host.session.handle("other", [.string("x")])
        XCTAssertEqual(asked.count, 2)
    }

    func testCommandsAndLongQuestionsAreNotAsked() throws {
        let long = String(repeating: "a", count: LoomWidgetSession.maximumAskBytes + 1)
        for text in ["/start", " /start", "  ", long] {
            try host("VStack { Button(\"Ask\") { emit(\"ask\", \"\(text)\") }.id(\"ask\") }").tap("ask")
        }
        XCTAssertEqual(asked, [])
    }

    func testOneRequestRunsAtATimeAndItsAnswerIsCut() throws {
        let host = try host(LoomWidgetsTests.weather, state: ["city": .string("Berlin"), "unknown": .int(1)])
        XCTAssertEqual(host.runtime.value(of: "city"), .string("Berlin"))
        XCTAssertNil(host.runtime.value(of: "unknown"))
        try host.tap("refresh")
        try host.tap("refresh")
        XCTAssertEqual(requests, ["refresh"])
        XCTAssertEqual(host.runtime.value(of: LoomWidgetSession.responseErrorSlot), .string("busy"))
        pending?(.success(String(repeating: "a", count: LoomWidgetSession.maximumResponseBytes + 10)))
        XCTAssertEqual(host.runtime.value(of: LoomWidgetSession.responseSlot), .string(String(repeating: "a", count: LoomWidgetSession.maximumResponseBytes)))
        XCTAssertEqual(host.runtime.value(of: LoomWidgetSession.responseErrorSlot), .null)
        try host.tap("refresh")
        XCTAssertEqual(requests.count, 2)
        host.session.handle("request", [.string(String(repeating: "a", count: LoomWidgetSession.maximumRequestBytes + 1))])
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(host.runtime.value(of: LoomWidgetSession.responseErrorSlot), .string("tooLarge"))
    }

    func testAnUnnamedWidgetCannotRequest() throws {
        let host = try host(LoomWidgetsTests.weather, canRequest: false)
        try host.tap("refresh")
        XCTAssertEqual(requests, [])
        XCTAssertEqual(host.runtime.value(of: LoomWidgetSession.responseErrorSlot), .string("notAllowed"))
    }

    func testTheRuntimeKeepsTheWidgetLimitsAndGrants() throws {
        let rows = "VStack { for i in range(100) key i { HStack { for j in range(100) key j { Circle() } } } }"
        let runtime = try host(rows).runtime
        XCTAssertNotNil(runtime.exceeded)
        XCTAssertLessThanOrEqual(runtime.liveElements, LoomWidgetProfile.maximumElements)
        XCTAssertEqual(runtime.trust, .untrusted)
        XCTAssertEqual(Set(try XCTUnwrap(runtime.libraries).libraries.keys).intersection(["telegram", "store", "network", "plugin", "audio"]), [])
    }
}
