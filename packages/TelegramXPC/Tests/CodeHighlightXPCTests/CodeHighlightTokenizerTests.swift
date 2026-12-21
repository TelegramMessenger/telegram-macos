import XCTest
@testable import CodeHighlightServer
import CodeHighlightXPC

final class CodeHighlightTokenizerTests: XCTestCase {
    private final class Inert: NSXPCConnection { override func resume() {}; override func invalidate() {} }

    private func grammarData() throws -> Data {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 { root.deleteLastPathComponent() }
        return try Data(contentsOf: root.appendingPathComponent("submodules/libprisma/libprisma/grammars.dat"))
    }

    private func tokenizer() throws -> CodeHighlightTokenizer {
        try XCTUnwrap(CodeHighlightTokenizer(grammarData: try grammarData()))
    }

    private func syntheticGrammar(pattern: String) -> Data {
        var data = Data()
        func byte(_ v: UInt8) { data.append(v) }
        func word(_ v: UInt16) { byte(UInt8(v & 255)); byte(UInt8(v >> 8)) }
        func string(_ v: String) { byte(UInt8(v.utf8.count)); data.append(contentsOf: v.utf8) }
        word(1); string(pattern); word(1); byte(1); string("keyword"); byte(1); word(0); word(1); string("javascript"); string("JavaScript"); word(0)
        return data
    }

    func testLanguagesUnicodePaletteLimitsConcurrencyAndLargeBlocks() throws {
        let tokenizer = try tokenizer()
        for (lang, code) in [("swift", "let value = 42\n"), ("javascript", "const value = true;\n"), ("python", "value = True\n")] {
            XCTAssertFalse(try XCTUnwrap(tokenizer.tokenize(language: lang, code: code).flatMap { CodeHighlightLimits.decode($0, code: code) }).isEmpty)
        }
        let code = "let bear = \"🐻\u{0}e\u{301}\"\nlet value = 42\n"
        let unicodeSpans = try XCTUnwrap(tokenizer.tokenize(language: "swift", code: code).flatMap { CodeHighlightLimits.decode($0, code: code) })
        XCTAssertTrue(unicodeSpans.contains { $0.range == (code as NSString).range(of: "42") && $0.kind == .number })
        let palette: [(String, String, CodeHighlightTokenKind)] = [
            ("javascript", "function run(value) { return value; }", .function), ("javascript", "const pattern = /a+/g;", .regex),
            ("css", "a { color: red !important; }", .important), ("bash", "echo \"$value\"", .variable),
        ]
        for (lang, sample, kind) in palette {
            let spans = try XCTUnwrap(tokenizer.tokenize(language: lang, code: sample).flatMap { CodeHighlightLimits.decode($0, code: sample) })
            XCTAssertTrue(spans.contains { $0.kind == kind }, "Missing \(kind.themeKey) in \(lang)")
        }
        XCTAssertNil(tokenizer.tokenize(language: "../../swift", code: "let x = 1"))
        XCTAssertNil(tokenizer.tokenize(language: "swift", code: String(repeating: "x", count: 65537)))

        let lock = NSLock(); var successes = 0
        DispatchQueue.concurrentPerform(iterations: 64) { i in
            let c = "let value\(i) = \(i)\n"
            if tokenizer.tokenize(language: "swift", code: c).flatMap({ CodeHighlightLimits.decode($0, code: c) }) != nil { lock.lock(); successes += 1; lock.unlock() }
        }
        XCTAssertEqual(successes, 64)

        let blocks = [
            ("swift", "func item(_ value: Int) -> String {\n    let label = \"item \\(value)\"\n    return value > 5 ? label : \"small\"\n}\n"),
            ("python", "def item(value):\n    label = f\"item {value}\"\n    return label if value > 5 else \"small\"\n\n"),
            ("javascript", "function item(value) {\n    const label = `item ${value}`;\n    return value > 5 ? label : \"small\";\n}\n"),
        ]
        for (lang, line) in blocks {
            let big = String(repeating: line, count: 60_000 / line.utf8.count)
            let spans = try XCTUnwrap(tokenizer.tokenize(language: lang, code: big).flatMap { CodeHighlightLimits.decode($0, code: big) }, lang)
            XCTAssertFalse(spans.isEmpty); XCTAssertLessThan(spans.count, CodeHighlightLimits.maximumSpans)
        }
        for pattern in ["/.+/,,0", "/[/,,"] {
            XCTAssertNil(try XCTUnwrap(CodeHighlightTokenizer(grammarData: syntheticGrammar(pattern: pattern))).tokenize(language: "javascript", code: "value"))
        }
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
        client.highlight(code: "let value = 42", language: "swift") { spans in
            XCTAssertTrue(spans?.contains { $0.kind == .keyword } == true && spans?.contains { $0.kind == .number } == true)
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(loaderSawBusyWatchdog, false)
        withExtendedLifetime(service) {}
    }
}
