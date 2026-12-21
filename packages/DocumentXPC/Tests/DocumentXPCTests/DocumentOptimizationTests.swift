import XCTest
import AppKit
import IOSurface
@testable import DocumentXPC
@testable import DocumentServer

private final class PreemptWarmupService: FakeDocumentService {
    var warmupEntered: (() -> Void)?
    private var pendingWarmup: ((Bool) -> Void)?

    override func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) {
        let warmup = pendingWarmup; pendingWarmup = nil; warmup?(false)
        reply(DocumentWire.encode(DocumentAttributedText(text: "ok", runs: [])))
    }
    @objc func prewarmParts(_ parts: Int32, reply: @escaping (Bool) -> Void) { pendingWarmup = reply; warmupEntered?() }
}

final class DocumentOptimizationTests: XCTestCase {
    func testPreemptedWarmupExitTimerAndPoisonLedgerFastPaths() throws {
        let service = PreemptWarmupService()
        let client = try makeTestClient(service: service)
        client.preemptsWarmup = true
        let entered = expectation(description: "warmup entered"), warmed = expectation(description: "warmup finished")
        service.warmupEntered = { entered.fulfill() }
        client.prewarm { _ in warmed.fulfill() }
        wait(for: [entered], timeout: 2)
        let imported = expectation(description: "preempted")
        client.importSanitizedText(data: Data("hi".utf8), format: .rtf) { XCTAssertEqual($0?.text, "ok"); imported.fulfill() }
        wait(for: [imported, warmed], timeout: 2)
        XCTAssertEqual(client.lossBudget.failureCount, 0)

        let helper = DocumentService(requiresSandbox: false)
        helper.exitsWhenUnused = true; helper.unusedGrace = 0.25
        var terminatedAt: TimeInterval?
        let terminated = expectation(description: "terminated after second grace")
        helper.terminate = { terminatedAt = ProcessInfo.processInfo.systemUptime; terminated.fulfill() }
        let listener = NSXPCListener.anonymous()
        let first = FakeXPCConnection(NSObject()), second = FakeXPCConnection(NSObject())
        XCTAssertTrue(helper.listener(listener, shouldAcceptNewConnection: first)); first.invalidate()
        Thread.sleep(forTimeInterval: 0.14)
        XCTAssertTrue(helper.listener(listener, shouldAcceptNewConnection: second))
        Thread.sleep(forTimeInterval: 0.06)
        let secondDisconnect = ProcessInfo.processInfo.systemUptime
        second.invalidate()
        wait(for: [terminated], timeout: 2)
        XCTAssertGreaterThanOrEqual((terminatedAt ?? 0) - secondDisconnect, 0.20)

        let emptyFile = try makeTempPoisonFile(prefix: "document-opt-empty")
        let empty = DocumentFailurePolicy(file: emptyFile, build: "1")
        XCTAssertFalse(empty.hasAnyPoison)
        try withExclusiveSQLiteLock(file: emptyFile, mode: "EXCLUSIVE") { _ in XCTAssertFalse(empty.hasAnyPoison) }

        let file = try makeTempPoisonFile(prefix: "document-opt")
        var p1 = DocumentFailurePolicy(file: file, build: "1"), p2 = DocumentFailurePolicy(file: file, build: "1")
        let poisoned = Data(repeating: 7, count: 32), healthy = Data(repeating: 42, count: 32)
        XCTAssertFalse(p1.hasAnyPoison); XCTAssertFalse(p2.hasAnyPoison)
        p1.record(poisoned)
        XCTAssertTrue(p2.hasAnyPoison); XCTAssertTrue(p2.contains(poisoned))
        try withExclusiveSQLiteLock(file: file, mode: "EXCLUSIVE") { _ in
            let start = ProcessInfo.processInfo.systemUptime
            XCTAssertFalse(p1.contains(healthy))
            XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 0.05)
        }
    }
}
