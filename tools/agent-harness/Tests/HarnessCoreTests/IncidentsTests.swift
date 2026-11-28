import XCTest
@testable import HarnessCore

final class IncidentsTests: XCTestCase {
    func testRepeatedProblemsCoalesceAndRecoveryResolvesThem() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("incidents-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let incidents = HarnessIncidents(url: url)
        let start = Date()
        incidents.report("disk", "first", now: start)
        incidents.report("disk", "second", now: start.addingTimeInterval(60))
        incidents.report("task", "gave up", lasting: true, now: start.addingTimeInterval(61))
        XCTAssertEqual(incidents.all.count, 2)
        XCTAssertEqual(incidents.all.first { $0.title == "disk" }?.count, 2)
        XCTAssertEqual(incidents.all.first { $0.title == "disk" }?.detail, "second")
        incidents.resolveOpen()
        XCTAssertNotNil(incidents.all.first { $0.title == "disk" }?.resolved)
        XCTAssertTrue(incidents.needsAttention)
        let reloaded = HarnessIncidents(url: url)
        XCTAssertEqual(reloaded.all.count, 2)
        reloaded.dismiss()
        XCTAssertTrue(reloaded.all.isEmpty)
    }

    func testRestartNotesCloseRunningSteps() {
        var task = BackgroundTask(id: 3, title: "t", prompt: "p", chat: "c", startedAt: Date())
        XCTAssertEqual(BackgroundTasks.restartNote(task)["reset"] as? Bool, true)
        task.attempts = 2
        XCTAssertEqual(BackgroundTasks.resumedNote(task)["text"] as? String, "Resumed after a restart · attempt 2")
    }
}
