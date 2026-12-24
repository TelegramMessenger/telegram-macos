@testable import ClientApp
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientSavedVisibilityTests: XCTestCase {
    private func write(_ entry: PreferencesEntry?, _ key: ValueBoxKey, _ manager: AccountManager<TelegramAccountManagerTypes>) {
        XCTAssertNotNil(first(manager.transaction { $0.updateSharedData(key, { _ in entry }) }))
    }

    func testVisibilityFollowsChangesInBothStores() throws {
        let sample = try SampleApp(self, opensSettings: false)
        let manager = sample.app.session.manager
        let account = sample.account
        let signal = HiddenChatsStorage.confirmedAbsent(accountManager: manager, postbox: account.postbox, userId: account.peerId)
        var values: [Bool] = []
        let subscription = (signal |> deliverOnMainQueue).start(next: { values.append($0) })
        defer { subscription.dispose() }

        func writeLegacy(_ entry: PreferencesEntry?) {
            XCTAssertEqual(first(account.postbox.transaction { transaction -> Bool in
                transaction.updatePreferencesEntry(key: HiddenChatsStorage.key, { _ in entry })
                return true
            }), true)
        }

        try sample.settle("подтверждённое отсутствие записей") { values == [true] }

        let current = HiddenChatsAccountEntry(userId: account.peerId.toInt64(), settings: .empty)
        write(PreferencesEntry(HiddenChatsSharedData(entries: [current])), HiddenChatsStorage.key, manager)
        try sample.settle("блокировка при появлении своей записи") { values.last == false }

        let otherId = ClientSample.user(9_000_000_001, "Другой аккаунт").peer.id
        let other = HiddenChatsAccountEntry(userId: otherId.toInt64(), settings: .empty)
        write(PreferencesEntry(HiddenChatsSharedData(entries: [other])), HiddenChatsStorage.key, manager)
        try sample.settle("доступ при наличии только чужой записи") { values.last == true }

        write(PreferencesEntry(HiddenSpaceOccupancy(slots: [])), HiddenChatsStorage.key, manager)
        try sample.settle("блокировка при ошибке декодирования") { values.last == false }
        write(nil, HiddenChatsStorage.key, manager)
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

        try sample.settle("ожидание проверки существующего каталога") { values == [false] }
        let empty = PreferencesEntry(HiddenSpaceOccupancy(slots: []))
        write(empty, HiddenChatsStorage.occupancyKey, manager)
        try sample.settle("доступ при подтверждённых пустых слотах") { values == [false, true] }
        write(nil, HiddenChatsStorage.occupancyKey, manager)
        try sample.settle("блокировка при неизвестной занятости") { values.last == false }
        write(empty, HiddenChatsStorage.occupancyKey, manager)
        try sample.settle("повторное подтверждение пустых слотов") { values.last == true }
        write(PreferencesEntry(HiddenSpaceOccupancy(slots: [0])), HiddenChatsStorage.occupancyKey, manager)
        try sample.settle("блокировка при занятом слоте") { values.last == false }
        write(empty, HiddenChatsStorage.occupancyKey, manager)
        try sample.settle("доступ после освобождения слота") { values.last == true }
        write(PreferencesEntry(HiddenChatsSharedData(entries: [])), HiddenChatsStorage.occupancyKey, manager)
        try sample.settle("блокировка при ошибке декодирования занятости") { values.last == false }
        XCTAssertEqual(values, [false, true, false, true, false, true, false])
    }
}
