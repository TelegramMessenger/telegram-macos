import XCTest
import LoomApp
import TelegramCore
import TelegramContext
@testable import FeatureScreensUI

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
        let opened: LoomRecord = ["title": "Trip", "tasks": [["text": "Pack", "taskId": 1], ["text": "Old", "taskId": 2]]]
        let session = AccountDrafts(), key = ChecklistScreen.Draft(message: EngineMessage.Id(peerId: EnginePeer.Id(4), namespace: 0, id: 1), appends: false)
        session[ChecklistScreen.Refused.self][key] = (typed, opened)
        XCTAssertNil(AccountDrafts()[ChecklistScreen.Refused.self][key])
        let kept = try XCTUnwrap(session[ChecklistScreen.Refused.self].removeValue(forKey: key))
        let edit = try XCTUnwrap(ChecklistScreen.restored(server, kept: kept.fields, opened: kept.opened, appends: false))
        XCTAssertEqual(edit["title"]?.asString, "Trip to Rome")
        XCTAssertEqual(edit["tasks"], [["text": "Pack", "taskId": 1], ["text": "Tickets"], ["text": "Added by a friend", "taskId": 3]])
        let appended = try XCTUnwrap(ChecklistScreen.restored(server, kept: ["title": "Trip", "tasks": [["text": "Tickets"]]], opened: opened, appends: true))
        XCTAssertEqual(appended["tasks"], [["text": "Pack", "taskId": 1], ["text": "Added by a friend", "taskId": 3], ["text": "Tickets"]])
    }

    private func editedItems(_ tasks: [Value], opened: [Int32], current: [Int32], appends: Bool = false) -> [TelegramMediaTodo.Item] {
        func rows(_ ids: [Int32]) -> Value { .list(ids.map { ["taskId": .int(Int($0)), "text": "Old"] }) }
        let merged = ChecklistScreen.restored(["tasks": rows(current)], kept: ["tasks": .list(tasks)], opened: ["tasks": rows(opened)], appends: false)
        return ChecklistScreen.items(appends ? tasks : merged?["tasks"]?.asList ?? [], current: current.map { .init(text: "", entities: [], id: $0) }, appends: appends)
    }

    func testNewTasksOfAChecklistGetIdsThatNobodyUses() {
        let tasks: [Value] = [["text": "Old", "taskId": 3], ["text": "Tickets"], ["text": "Old", "taskId": 9]]
        let edited: [Value] = [["text": "Pack", "taskId": 3], ["text": "Tickets"], ["text": "Water", "taskId": 9]]
        let opened: [Int32] = [3, 5, 9]
        XCTAssertEqual(editedItems([["text": "A"], ["text": "B"], ["text": "C"]], opened: opened, current: []).map(\.id), [1, 2, 3])
        XCTAssertEqual(editedItems([["taskId": 3, "text": "A"], ["text": "B"], ["text": "C"]], opened: opened, current: [3, 5]).map(\.id), [3, 6, 7])
        XCTAssertEqual(editedItems(tasks, opened: opened, current: []).map(\.id), [1])
        XCTAssertEqual(editedItems(tasks, opened: opened, current: [3, 5]).map(\.id), [3, 6])
        XCTAssertEqual(editedItems(edited, opened: opened, current: []).map(\.id), [1, 2, 3])
        XCTAssertEqual(editedItems(edited, opened: opened, current: [3, 5]).map(\.id), [3, 6, 7])
        XCTAssertEqual(editedItems(edited, opened: opened, current: [3, 5], appends: true).map(\.id), [6, 7, 8])
        XCTAssertEqual(editedItems([["text": "Pack"]], opened: opened, current: [.max], appends: true).map(\.id), [1])
        XCTAssertEqual(editedItems(edited, opened: opened, current: [3, 5, 9, 10]).map(\.id), [3, 11, 9, 10], "a task that somebody added while the list was being edited stays")
    }

    func testAnEditedChecklistKeepsTheMarksOfTheTasksItStillHas() {
        let done = [3, 5, 9].map { TelegramMediaTodo.Completion(id: $0, date: 100, completedBy: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))) }
        let items = editedItems([["text": "Pack now", "taskId": 3], ["text": "Tickets"]], opened: [3, 5], current: done.map(\.id))
        XCTAssertEqual(ChecklistScreen.checklist("Trip", items, [:], completions: done).completions, [done[0], done[2]])
        XCTAssertEqual(ChecklistScreen.checklist("Trip", items, [:]).completions, [])
    }
}
