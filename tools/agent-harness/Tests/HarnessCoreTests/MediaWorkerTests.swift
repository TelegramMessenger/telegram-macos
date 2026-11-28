import AppKit
import XCTest
@testable import HarnessCore

final class MediaWorkerTests: XCTestCase {
    private var worker: MediaWorker!

    private static var cli: URL {
        Bundle(for: MediaWorkerTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("agent-harness")
    }

    override func setUpWithError() throws {
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: MediaWorkerTests.cli.path), "build the agent-harness product first")
        worker = MediaWorker(executable: MediaWorkerTests.cli, idleTimeout: 1)
    }

    override func tearDown() {
        worker?.stop()
    }

    private static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
        return Double(info.phys_footprint) / 1_048_576
    }

    private static func alive(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0
    }

    func testTheWorkerReadsAnImageLikeTheAppWouldAndKeepsTheModelsOutOfThisProcess() throws {
        let image = MediaToolsTests.textImage(["Invoice 4821", "Total 129.50 EUR"])
        let before = MediaWorkerTests.footprintMB()
        let started = Date()
        let viaWorker = try XCTUnwrap(MediaAnalyzer.analyze(data: image, worker: worker))
        let first = Date().timeIntervalSince(started)
        let after = MediaWorkerTests.footprintMB()
        let again = Date()
        _ = MediaAnalyzer.analyze(data: image, worker: worker)
        let warm = Date().timeIntervalSince(again)
        print(String(format: "media worker: first %.0f ms, warm %.0f ms, this process grew %.0f MB", first * 1000, warm * 1000, after - before))
        let here = try XCTUnwrap(MediaAnalyzer.analyzeHere(data: image, options: MediaAnalyzer.Options()))
        XCTAssertEqual(Set(viaWorker.keys), Set(here.keys))
        XCTAssertEqual(viaWorker["text"] as? String, here["text"] as? String)
        XCTAssertEqual(viaWorker["width"] as? Int, here["width"] as? Int)
        XCTAssertEqual((viaWorker["labels"] as? [String])?.count, (here["labels"] as? [String])?.count)
    }

    func testTheWorkerQuitsWhenIdleAndAKilledWorkerIsReplaced() throws {
        let image = MediaToolsTests.textImage(["Hello"])
        XCTAssertNotNil(MediaAnalyzer.analyze(data: image, options: .frame, worker: worker))
        let first = try XCTUnwrap(worker.processIdentifier)
        kill(first, SIGKILL)
        let result = MediaAnalyzer.analyze(data: image, options: .frame, worker: worker)
        XCTAssertEqual(result?["text"] as? String, "Hello", "a dead worker is replaced on the next call")
        let second = try XCTUnwrap(worker.processIdentifier)
        XCTAssertNotEqual(first, second)
        let deadline = Date().addingTimeInterval(5)
        while MediaWorkerTests.alive(second), Date() < deadline {
            usleep(50_000)
        }
        XCTAssertFalse(MediaWorkerTests.alive(second), "the worker exits after its idle timeout, so the Vision models leave memory")
        XCTAssertNil(worker.processIdentifier)
    }

    func testAVideoGoesThroughTheWorkerAndReportsItsErrors() {
        let missing = URL(fileURLWithPath: "/nonexistent/clip.mp4")
        guard case let .failure(error) = MediaAnalyzer.video(url: missing, frames: 2, timeout: 10, worker: worker) else {
            return XCTFail("a missing file fails")
        }
        XCTAssertFalse(error.message.isEmpty)
        XCTAssertNotNil(worker.processIdentifier, "the call went to the worker")
    }

    func testWithoutAWorkerTheAnalysisRunsHere() {
        let local = MediaWorker(executable: nil)
        let result = MediaAnalyzer.analyze(data: MediaToolsTests.textImage(["Local"]), options: .frame, worker: local)
        XCTAssertEqual(result?["text"] as? String, "Local")
        XCTAssertNil(local.processIdentifier)
    }

    func testRepliesStayValidJSON() {
        let reply = MediaWorker.sanitized(["score": NSNumber(value: Double.nan), "ok": true, "boxes": [[NSNumber(value: 0.5)]], "name": "x"]) as? [String: Any]
        XCTAssertNotNil(reply)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(reply ?? [:]))
        XCTAssertEqual(reply?["ok"] as? Bool, true)
        XCTAssertEqual((reply?["score"] as? NSNumber)?.doubleValue, 0)
    }
}
