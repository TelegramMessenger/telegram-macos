@testable import ClientApp
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientSavedVisibilityTests: XCTestCase {
    func testVisibilityFollowsChangesInBothStores() throws {
        let sample = try SampleApp(self, opensSettings: false)
        let manager = sample.app.session.manager
        let account = sample.account
        let signal = HiddenChatsStorage.confirmedAbsent(accountManager: manager, postbox: account.postbox, userId: account.peerId)
        var values: [Bool] = []
        let subscription = (signal |> deliverOnMainQueue).start(next: { values.append($0) })
        defer { subscription.dispose() }

        func writeShared(_ entry: PreferencesEntry?) {
            XCTAssertEqual(first(manager.transaction { transaction -> Bool in
                transaction.updateSharedData(HiddenChatsStorage.key, { _ in entry })
                return true
            }), true)
        }

        func writeLegacy(_ entry: PreferencesEntry?) {
            XCTAssertEqual(first(account.postbox.transaction { transaction -> Bool in
                transaction.updatePreferencesEntry(key: HiddenChatsStorage.key, { _ in entry })
                return true
            }), true)
        }

        try sample.settle("подтверждённое отсутствие записей") { values == [true] }

        let current = HiddenChatsAccountEntry(userId: account.peerId.toInt64(), settings: .empty)
        writeShared(PreferencesEntry(HiddenChatsSharedData(entries: [current])))
        try sample.settle("блокировка при появлении своей записи") { values.last == false }

        let otherId = ClientSample.user(9_000_000_001, "Другой аккаунт").peer.id
        let other = HiddenChatsAccountEntry(userId: otherId.toInt64(), settings: .empty)
        writeShared(PreferencesEntry(HiddenChatsSharedData(entries: [other])))
        try sample.settle("доступ при наличии только чужой записи") { values.last == true }

        writeShared(PreferencesEntry(HiddenSpaceOccupancy(slots: [])))
        try sample.settle("блокировка при ошибке декодирования") { values.last == false }
        writeShared(nil)
        try sample.settle("доступ после удаления повреждённой записи") { values.last == true }

        writeLegacy(PreferencesEntry(HiddenChatsSettings.empty))
        try sample.settle("блокировка при появлении старой записи") { values.last == false }
        writeLegacy(nil)
        try sample.settle("доступ после удаления старой записи") { values.last == true }
        XCTAssertEqual(values, [true, false, true, false, true, false, true])
    }

    func testVisibilityRequiresConfirmedSlotOccupancyForExistingSpace() throws {
        let sample = try SampleApp(self, opensSettings: false)
        let manager = sample.app.session.manager
        let account = sample.account
        let directory = URL(fileURLWithPath: manager.basePath, isDirectory: true)
            .deletingLastPathComponent().appendingPathComponent("hidden-space", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)

        let signal = HiddenChatsStorage.confirmedAbsent(accountManager: manager, postbox: account.postbox, userId: account.peerId)
        var values: [Bool] = []
        let subscription = (signal |> deliverOnMainQueue).start(next: { values.append($0) })
        defer { subscription.dispose() }

        func writeSlots(_ entry: PreferencesEntry?) {
            XCTAssertEqual(first(manager.transaction { transaction -> Bool in
                transaction.updateSharedData(HiddenChatsStorage.occupancyKey, { _ in entry })
                return true
            }), true)
        }

        try sample.settle("ожидание проверки существующего каталога") { values == [false] }
        let empty = PreferencesEntry(HiddenSpaceOccupancy(slots: []))
        writeSlots(empty)
        try sample.settle("доступ при подтверждённых пустых слотах") { values == [false, true] }
        writeSlots(nil)
        try sample.settle("блокировка при неизвестной занятости") { values.last == false }
        writeSlots(empty)
        try sample.settle("повторное подтверждение пустых слотов") { values.last == true }
        writeSlots(PreferencesEntry(HiddenSpaceOccupancy(slots: [0])))
        try sample.settle("блокировка при занятом слоте") { values.last == false }
        writeSlots(empty)
        try sample.settle("доступ после освобождения слота") { values.last == true }
        writeSlots(PreferencesEntry(HiddenChatsSharedData(entries: [])))
        try sample.settle("блокировка при ошибке декодирования занятости") { values.last == false }
        XCTAssertEqual(values, [false, true, false, true, false, true, false])
    }
}
