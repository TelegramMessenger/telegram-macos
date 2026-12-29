import XCTest
import LoomCore
import TelegramCore
import TelegramContext
@testable import PollResultsUI

final class NewPollMediaTests: XCTestCase {
    func testLocationChangesWhenItsThumbnailLoads() {
        let map = TelegramMediaMap(latitude: 37.79, longitude: -122.39, heading: nil, accuracyRadius: nil, venue: nil)
        let pending = NewPollMedia(media: map)
        let loaded = NewPollMedia(media: map, hasThumbnail: true)
        XCTAssertFalse(pending.hasThumbnail)
        XCTAssertTrue(loaded.hasThumbnail)
        XCTAssertNotEqual(pending, loaded)
        XCTAssertEqual(loaded, .init(media: map, hasThumbnail: true))
        XCTAssertTrue(loaded.media.isEqual(to: map))
    }

    func testARefusedChecklistEditComesBackWithWhatWasTyped() throws {
        let server: LoomRecord = ["title": "Trip", "tasks": .list([["text": "Pack", "taskId": 1], ["text": "Added by a friend", "taskId": 3]])]
        let typed: LoomRecord = ["title": "Trip to Rome", "tasks": .list([["text": "Pack", "taskId": 1], ["text": "Tickets"]])]
        func texts(_ record: LoomRecord) -> [String] {
            (record["tasks"]?.asList ?? []).compactMap { guard case let .record(task) = $0 else { return nil }; return task["text"]?.asString }
        }
        let opened: LoomRecord = ["title": "Trip", "tasks": [["text": "Pack", "taskId": 1], ["text": "Old", "taskId": 2]]]
        let session = AccountDrafts(), key = ChecklistScreen.Draft(message: EngineMessage.Id(peerId: EnginePeer.Id(4), namespace: 0, id: 1), appends: false)
        session[ChecklistScreen.Refused.self][key] = (typed, opened)
        XCTAssertNil(AccountDrafts()[ChecklistScreen.Refused.self][key])
        let kept = try XCTUnwrap(session[ChecklistScreen.Refused.self].removeValue(forKey: key))
        let edit = try XCTUnwrap(ChecklistScreen.restored(server, kept: kept.fields, opened: kept.opened, appends: false))
        XCTAssertEqual(edit["title"]?.asString, "Trip to Rome")
        XCTAssertEqual(texts(edit), ["Pack", "Tickets", "Added by a friend"])
        let appended = try XCTUnwrap(ChecklistScreen.restored(server, kept: ["title": "Trip", "tasks": [["text": "Tickets"]]], opened: opened, appends: true))
        XCTAssertEqual(texts(appended), ["Pack", "Added by a friend", "Tickets"])
    }

    func testNewTasksOfAChecklistGetIdsThatNobodyUses() {
        let tasks: [Value] = [["text": "Pack", "taskId": 3], ["text": "Tickets"], ["text": "Water", "taskId": 9]]
        func ids(_ tasks: [Value], _ current: [Int32], appends: Bool = false) -> [Int32] {
            func rows(_ ids: [Int32]) -> Value { .list(ids.map { ["taskId": .int(Int($0)), "text": "Old"] }) }
            let merged = ChecklistScreen.restored(["tasks": rows(current)], kept: ["tasks": .list(tasks)], opened: ["tasks": rows([3, 5, 9])], appends: false)
            return ChecklistScreen.items(appends ? tasks : merged?["tasks"]?.asList ?? [], current: current.map { .init(text: "", entities: [], id: $0) }, appends: appends).map(\.id)
        }
        XCTAssertEqual(ids([["text": "A"], ["text": "B"], ["text": "C"]], []), [1, 2, 3])
        XCTAssertEqual(ids([["taskId": 3, "text": "A"], ["text": "B"], ["text": "C"]], [3, 5]), [3, 6, 7])
        XCTAssertEqual(ids(tasks, []), [1])
        XCTAssertEqual(ids(tasks, [3, 5]), [3, 6])
        XCTAssertEqual(ids(tasks, [3, 5], appends: true), [6, 7, 8])
        XCTAssertEqual(ids([["text": "Pack"]], [.max], appends: true), [1])
        XCTAssertEqual(ids(tasks, [3, 5, 9, 10]), [3, 11, 9, 10], "a task that somebody added while the list was being edited stays")
    }

    func testAnEditedChecklistKeepsTheMarksOfTheTasksItStillHas() {
        let done = [3, 5, 9].map { TelegramMediaTodo.Completion(id: $0, date: 100, completedBy: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))) }
        let opened: [Value] = [["text": "Pack", "taskId": 3], ["text": "Food", "taskId": 5]]
        let server: LoomRecord = ["tasks": .list(opened + [["text": "Water", "taskId": 9]])]
        let kept: LoomRecord = ["tasks": [["text": "Pack now", "taskId": 3], ["text": "Tickets"]]]
        let merged = ChecklistScreen.restored(server, kept: kept, opened: ["tasks": .list(opened)], appends: false)
        let items = ChecklistScreen.items(
            merged?["tasks"]?.asList ?? [], current: done.map { .init(text: "", entities: [], id: $0.id) }, appends: false
        )
        XCTAssertEqual(ChecklistScreen.checklist("Trip", items, [:], completions: done).completions, [done[0], done[2]])
        XCTAssertEqual(ChecklistScreen.checklist("Trip", items, [:]).completions, [])
    }
}
