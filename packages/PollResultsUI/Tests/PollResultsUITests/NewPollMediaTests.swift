import XCTest
import LoomCore
import TelegramCore
@testable import PollResultsUI

final class NewPollMediaTests: XCTestCase {
    func testLocationChangesWhenItsThumbnailLoads() {
        let map = TelegramMediaMap(latitude: 37.79, longitude: -122.39, heading: nil, accuracyRadius: nil, venue: nil)
        let pending = NewPollMedia.location(map, hasThumbnail: false)
        let loaded = NewPollMedia.location(map, hasThumbnail: true)
        XCTAssertFalse(pending.hasThumbnail)
        XCTAssertTrue(loaded.hasThumbnail)
        XCTAssertNotEqual(pending, loaded)
        XCTAssertEqual(loaded, .location(map, hasThumbnail: true))
        XCTAssertTrue(loaded.media.isEqual(to: map))
        XCTAssertFalse(NewPollMedia.cloud(map).hasThumbnail)
    }

    func testARefusedChecklistEditComesBackWithWhatWasTyped() {
        let server: LoomRecord = ["title": "Trip", "tasks": .list([["text": "Pack", "taskId": 1], ["text": "Added by a friend", "taskId": 3]])]
        let typed: LoomRecord = ["title": "Trip to Rome", "tasks": .list([["text": "Pack", "taskId": 1], ["text": "Tickets"]])]
        func texts(_ record: LoomRecord) -> [String] {
            (record["tasks"]?.asList ?? []).compactMap { guard case let .record(task) = $0 else { return nil }; return task["text"]?.asString }
        }
        let edit = ChecklistScreen.restored(server, kept: typed, opened: [1, 2], appends: false)
        XCTAssertEqual(edit["title"]?.asString, "Trip to Rome")
        XCTAssertEqual(texts(edit), ["Pack", "Tickets", "Added by a friend"])
        let appended = ChecklistScreen.restored(server, kept: ["title": "Trip", "tasks": .list([["text": "Tickets"]])], opened: [1], appends: true)
        XCTAssertEqual(texts(appended), ["Pack", "Added by a friend", "Tickets"])
    }

    func testNewTasksOfAChecklistGetIdsThatNobodyUses() {
        let tasks: [Value] = [["text": "Pack", "taskId": 3], ["text": "Tickets"], ["text": "Water", "taskId": 9]]
        func ids(_ tasks: [Value], _ current: [Int32], appends: Bool = false) -> [Int32] { ChecklistScreen.items(tasks, opened: [3, 5, 9], current: current.map { .init(text: "", entities: [], id: $0) }, appends: appends).map(\.id) }
        XCTAssertEqual(ids(tasks, []), [1, 2, 3])
        XCTAssertEqual(ids(tasks, [3, 5]), [3, 6, 7])
        XCTAssertEqual(ids(tasks, [3, 5], appends: true), [6, 7, 8])
        XCTAssertEqual(ids([["text": "Pack"]], [.max], appends: true), [1])
        XCTAssertEqual(ids(tasks, [3, 5, 9, 10]), [3, 11, 9, 10], "a task that somebody added while the list was being edited stays")
    }

    func testAnEditedChecklistKeepsTheMarksOfTheTasksItStillHas() {
        let done = [3, 5, 9].map { TelegramMediaTodo.Completion(id: $0, date: 100, completedBy: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))) }
        let items = ChecklistScreen.items([["text": "Pack now", "taskId": 3], ["text": "Tickets"]], opened: [3, 5], current: done.map { .init(text: "", entities: [], id: $0.id) }, appends: false)
        XCTAssertEqual(ChecklistScreen.checklist("Trip", items, [:], completions: done).completions, [done[0], done[2]])
        XCTAssertEqual(ChecklistScreen.checklist("Trip", items, [:]).completions, [])
    }
}
