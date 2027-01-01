import PlatformServices
import XCTest
@testable import CodeHighlightXPC

final class CodeHighlightClientTests: XCTestCase {
    private static let name = "CodeHighlightService"
    private static let keyword = Data([0, 0, 0, 0, 1, 0, 0, 0, 25, 0, 0, 0])

    private func client(_ helpers: HeadlessIsolatedHelpers, poisonFile: URL? = nil) -> CodeHighlightClient {
        let service = Platform.headless(isolatedHelpers: helpers).isolatedService(.codeHighlight)
        return CodeHighlightClient(poisonFile: poisonFile) { service }
    }

    private func helpers(_ answer: @escaping (CodeHighlightRequest) -> HeadlessIsolatedHelpers.Answer = { _ in .reply(keyword) }) -> HeadlessIsolatedHelpers {
        let helpers = HeadlessIsolatedHelpers()
        helpers.handle(Self.name) { request, reply in CodeHighlightRequest(request.payload).map { reply(answer($0)) } }
        return helpers
    }

    private func highlight(_ client: CodeHighlightClient, _ code: String = "let value = 1", language: String = "swift", expectsValue: Bool,
                           file: StaticString = #filePath, line: UInt = #line) {
        let done = expectation(description: "highlight")
        done.assertForOverFulfill = true
        client.highlight(code: code, language: language) { XCTAssertEqual($0 != nil, expectsValue, file: file, line: line); done.fulfill() }
        wait(for: [done], timeout: 3)
    }

    private func calls(_ helpers: HeadlessIsolatedHelpers) -> [String] {
        helpers.receivedPayloads(of: Self.name).compactMap { CodeHighlightRequest($0)?.code }
    }

    func testResultsAreCachedPerCodeAndLanguageAndDeliveredOffTheMainThread() {
        let helpers = helpers(), client = client(helpers), done = expectation(description: "background")
        client.highlight(code: "let value = 1", language: "Swift") { XCTAssertFalse(Thread.isMainThread); XCTAssertEqual($0?.count, 1); done.fulfill() }
        wait(for: [done], timeout: 3)
        highlight(client, expectsValue: true)
        XCTAssertEqual(calls(helpers).count, 1)
        highlight(client, language: "python", expectsValue: true)
        highlight(client, "let value = 2", expectsValue: true)
        XCTAssertEqual(calls(helpers).count, 3)
        XCTAssertNotNil(client.cachedSpans(code: "let value = 1", language: "swift"))
        XCTAssertNil(client.cachedSpans(code: "let value = 3", language: "swift"))
    }

    func testTheCacheEvictsTheOldestResultAndExpires() {
        let helpers = helpers(), client = client(helpers)
        client.cacheLimitBytes = 3 * (MemoryLayout<CodeHighlightSpan>.stride + 192)
        for index in [0, 1, 2, 0, 3] { highlight(client, "let value = \(index)", expectsValue: true) }
        XCTAssertEqual(calls(helpers).count, 4)
        XCTAssertNotNil(client.cachedSpans(code: "let value = 0", language: "swift"))
        XCTAssertNil(client.cachedSpans(code: "let value = 1", language: "swift"))
        let expiring = self.client(helpers)
        expiring.cacheLifetime = 0.05
        highlight(expiring, expectsValue: true)
        let deadline = Date(timeIntervalSinceNow: 3)
        while expiring.cachedByteCount > 0, Date() < deadline { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01)) }
        XCTAssertEqual(expiring.cachedByteCount, 0)
    }

    func testDuplicateRequestsShareOneHelperCall() {
        let helpers = HeadlessIsolatedHelpers(), client = client(helpers), done = expectation(description: "shared")
        helpers.handle(Self.name) { _, reply in DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { reply(.reply(Self.keyword)) } }
        done.expectedFulfillmentCount = 200
        for _ in 0 ..< 200 { client.highlight(code: "let value = 1", language: "swift") { XCTAssertNotNil($0); done.fulfill() } }
        wait(for: [done], timeout: 3)
        XCTAssertEqual(calls(helpers).count, 1)
    }

    func testInvalidInputNeverReachesTheHelperAndInvalidSpansNeverReachTheApp() {
        let helpers = helpers { $0.language == "python" ? .reply(Data([0, 0, 0, 0, 99, 0, 0, 0, 25, 0, 0, 0])) : .reply(Self.keyword) }
        let client = client(helpers)
        highlight(client, String(repeating: "x", count: 65537), expectsValue: false)
        highlight(client, language: "../../swift", expectsValue: false)
        XCTAssertEqual(calls(helpers), [])
        highlight(client, language: "python", expectsValue: false)
        XCTAssertNil(client.cachedSpans(code: "let value = 1", language: "python"))
        highlight(client, expectsValue: true)
    }

    func testTheReplyCheckAtAByteOrderMarkBeforeASurrogatePair() throws {
        #if canImport(Darwin)
        let pair: UInt8 = 1
        #else
        let pair: UInt8 = 0
        #endif
        let request = try XCTUnwrap(CodeHighlightRequest(code: "\u{FEFF}🐻", language: "swift"))
        for start: UInt8 in [0, 1] {
            let helpers = helpers { _ in .reply(Data([start, 0, 0, 0, 2, 0, 0, 0, 25, 0, 0, 0])) }, done = expectation(description: "checked")
            let service = Platform.headless(isolatedHelpers: helpers).isolatedService(.codeHighlight)
            service.submit(.codeHighlight, payload: request.payload, timeout: 3) {
                if case let .failure(error) = $0 { XCTAssertEqual(error, .rejected(.internalError)) }
                XCTAssertEqual((try? $0.get()) != nil, start == pair)
                _ = service
                done.fulfill()
            }
            wait(for: [done], timeout: 3)
            highlight(client(helpers), request.code, expectsValue: start == 1 && pair == 1)
        }
    }

    func testAMissingHelperFailsWithoutParsingInTheApp() {
        highlight(client(HeadlessIsolatedHelpers()), expectsValue: false)
    }

    func testACrashFailsItsInputOnceTheNextSucceedsAndASecondCrashSuppressesIt() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("poison.bin"), helpers = helpers { $0.code == "bad" ? .crash : .reply(Self.keyword) }
        let client = client(helpers, poisonFile: file)
        highlight(client, "bad", expectsValue: false)
        highlight(client, expectsValue: true)
        highlight(client, "bad", expectsValue: false)
        XCTAssertEqual(calls(helpers), ["bad", "let value = 1"])
        Thread.sleep(forTimeInterval: 0.3)
        highlight(client, "bad", expectsValue: false)
        Thread.sleep(forTimeInterval: 0.6)
        highlight(client, "bad", expectsValue: false)
        XCTAssertEqual(calls(helpers), ["bad", "let value = 1", "bad"])
        highlight(self.client(helpers, poisonFile: file), "bad", expectsValue: false)
        XCTAssertEqual(calls(helpers).count, 3)
    }

    func testAnInputThatExceedsTheTimeLimitIsSuppressedAtOnce() {
        let helpers = HeadlessIsolatedHelpers(), client = client(helpers)
        helpers.handle(Self.name) { request, reply in if CodeHighlightRequest(request.payload)?.code != "slow" { reply(.reply(Self.keyword)) } }
        highlight(client, "slow", expectsValue: false)
        highlight(client, expectsValue: true)
        Thread.sleep(forTimeInterval: 0.3)
        highlight(client, "slow", expectsValue: false)
        XCTAssertEqual(calls(helpers), ["slow", "let value = 1"])
    }

    func testCacheKeyMatchesExpectedSHA256Hex() {
        for (code, language, expected) in [
            ("let x = 1", "swift", "c5dd0823c73fafdf96cdaf8444bd4090f4682df3759dfb494d967eca7c78dad9"),
            ("", "", "6e340b9cffb37a989ca544e6bb780a2c78901d3fb33738768511a30617afa01d"),
            ("print(\"héllo 🚀\")", "python", "611c3ac3f353a26a395952343017013dac6754a002eb6025971cbc43a759e31c"),
        ] { XCTAssertEqual(CodeHighlightClient.key(code: code, language: language), expected) }
    }
}
