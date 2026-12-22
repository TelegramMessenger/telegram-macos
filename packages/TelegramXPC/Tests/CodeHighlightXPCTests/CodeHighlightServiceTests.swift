import XCTest
@testable import CodeHighlightServer
import CodeHighlightTokenizerCore
import CodeHighlightXPC

final class CodeHighlightServiceTests: XCTestCase {
    private final class Inert: NSXPCConnection { override func resume() {}; override func invalidate() {} }

    private func grammarData() throws -> Data {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 { root.deleteLastPathComponent() }
        return try Data(contentsOf: root.appendingPathComponent("submodules/libprisma/libprisma/grammars.dat"))
    }

    func testAnonymousXPCServiceColdGrammarLoadAndUnusedExitLifecycle() throws {
        let s1 = CodeHighlightService(requiresSandbox: false)
        s1.exitsWhenUnused = true; s1.unusedGrace = 0.05
        let early = expectation(description: "used"); early.isInverted = true
        s1.terminate = { early.fulfill() }
        let c1 = Inert(), c2 = Inert()
        XCTAssertTrue(s1.listener(NSXPCListener.anonymous(), shouldAcceptNewConnection: c1))
        XCTAssertTrue(s1.listener(NSXPCListener.anonymous(), shouldAcceptNewConnection: c2))
        c1.invalidationHandler?(); wait(for: [early], timeout: 0.2)
        let terminated = expectation(description: "exits"); s1.terminate = { terminated.fulfill() }
        c2.invalidationHandler?(); wait(for: [terminated], timeout: 1)

        let staying = CodeHighlightService(requiresSandbox: false); staying.unusedGrace = 0.01
        let noExit = expectation(description: "stay"); noExit.isInverted = true; staying.terminate = { noExit.fulfill() }
        let c3 = Inert(); XCTAssertTrue(staying.listener(NSXPCListener.anonymous(), shouldAcceptNewConnection: c3))
        c3.invalidationHandler?(); wait(for: [noExit], timeout: 0.1)

        let s2 = CodeHighlightService(requiresSandbox: false); s2.exitsWhenUnused = true; s2.unusedGrace = 0.25
        var terminatedAt: TimeInterval?; let term2 = expectation(description: "stale timer")
        s2.terminate = { terminatedAt = ProcessInfo.processInfo.systemUptime; term2.fulfill() }
        let l = NSXPCListener.anonymous(), a = Inert(), b = Inert()
        XCTAssertTrue(s2.listener(l, shouldAcceptNewConnection: a)); a.invalidationHandler?(); Thread.sleep(forTimeInterval: 0.14)
        XCTAssertTrue(s2.listener(l, shouldAcceptNewConnection: b)); Thread.sleep(forTimeInterval: 0.06)
        let secondDisconnect = ProcessInfo.processInfo.systemUptime; b.invalidationHandler?()
        wait(for: [term2], timeout: 2)
        XCTAssertGreaterThanOrEqual((terminatedAt ?? 0) - secondDisconnect, 0.20)

        try XCTSkipIf(CodeHighlightLimits.makeBoard() == nil, "IOSurface unavailable")
        let grammar = try grammarData()
        var loaderSawBusyWatchdog: Bool?
        let service = CodeHighlightService(grammarLoader: { loaderSawBusyWatchdog = CodeHighlightWatchdog.shared.hasActiveEntries; return grammar }, requiresSandbox: false)
        let listener = NSXPCListener.anonymous(); listener.delegate = service; listener.resume(); defer { listener.invalidate() }
        let endpoint = listener.endpoint, client = CodeHighlightClient { NSXPCConnection(listenerEndpoint: endpoint) }
        let done = expectation(description: "real XPC")
        let code = "let 🐻 = \"e\u{301} Ж\"\nlet value = 42"
        let expected = CodeHighlightTokenizer(grammarData: grammar)?.tokenize(language: "swift", code: code).flatMap { CodeHighlightLimits.decode($0, code: code) }
        client.highlight(code: code, language: "swift") { spans in
            XCTAssertTrue(spans?.contains { $0.kind == .keyword } == true && spans?.contains { $0.kind == .number } == true)
            XCTAssertEqual(spans, expected)
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(loaderSawBusyWatchdog, false)
        withExtendedLifetime(service) {}
    }
}
