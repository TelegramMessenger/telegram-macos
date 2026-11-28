import XCTest
@testable import AgentHarnessApp

@MainActor
final class SettingsExpandGlowTests: XCTestCase {
    private func plan(_ previous: [String], _ next: [String], deleted: [Int] = [], inserted: [Int] = []) -> SettingsExpandGlow.Plan? {
        return SettingsExpandGlow.plan(id: AnyHashable("vm"), previous: previous.map { AnyHashable($0) }, next: next.map { AnyHashable($0) }, deleted: deleted, inserted: inserted)
    }

    func testOpeningCoversTheRowsInsertedRightUnderTheHeader() {
        XCTAssertEqual(plan(["top", "vm", "tail"], ["top", "vm", "cpu", "memory", "disk", "tail"], inserted: [2, 3, 4]), SettingsExpandGlow.Plan(old: 1, new: 1, opened: 3, closed: 0))
    }

    func testClosingCoversTheRowsDeletedRightUnderTheHeader() {
        XCTAssertEqual(plan(["top", "vm", "cpu", "memory", "disk", "tail"], ["top", "vm", "tail"], deleted: [2, 3, 4]), SettingsExpandGlow.Plan(old: 1, new: 1, opened: 0, closed: 3))
    }

    func testRowsInsertedElsewhereDoNotCount() {
        XCTAssertNil(plan(["top", "vm", "tail"], ["top", "vm", "tail", "more"], inserted: [3]))
        XCTAssertNil(plan(["top", "vm", "tail"], ["extra", "top", "vm", "tail"], inserted: [0]))
    }

    func testOnlyTheRunTouchingTheHeaderIsCovered() {
        XCTAssertEqual(plan(["top", "vm", "tail"], ["top", "vm", "cpu", "tail", "more"], inserted: [2, 4]), SettingsExpandGlow.Plan(old: 1, new: 1, opened: 1, closed: 0))
    }

    func testTheHeaderMayMoveWhenRowsAboveItChange() {
        XCTAssertEqual(plan(["vm", "tail"], ["notice", "vm", "cpu", "tail"], inserted: [0, 2]), SettingsExpandGlow.Plan(old: 0, new: 1, opened: 1, closed: 0))
    }

    func testTheHighlightStaysInsideTheHeadersOwnCard() {
        XCTAssertEqual(SettingsExpandGlow.extent([.first, .inner, .inner, .last]), 3)
        XCTAssertEqual(SettingsExpandGlow.extent([.first, .inner, .last, .single]), 2)
        XCTAssertEqual(SettingsExpandGlow.extent([.inner, .inner, .inner]), 2)
        XCTAssertEqual(SettingsExpandGlow.extent([.single, nil, .first, .last]), 0)
        XCTAssertEqual(SettingsExpandGlow.extent([.single, .first, .last]), 0)
        XCTAssertEqual(SettingsExpandGlow.extent([.first, nil, .inner]), 0)
        XCTAssertEqual(SettingsExpandGlow.extent([nil, .inner]), 0)
        XCTAssertEqual(SettingsExpandGlow.extent([.first]), 0)
    }

    func testNothingPlaysWhenTheHeaderIsGoneOrNothingChangedUnderIt() {
        XCTAssertNil(plan(["top", "vm", "tail"], ["top", "tail"], deleted: [1]))
        XCTAssertNil(plan(["top", "vm", "tail"], ["top", "vm", "tail"]))
        XCTAssertNil(plan(["top", "vm", "old", "tail"], ["top", "vm", "new", "tail"], deleted: [2], inserted: [2]))
    }
}
