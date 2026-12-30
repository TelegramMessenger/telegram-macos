import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

let testLogs: URL = {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("engine-tests-logs-" + UUID().uuidString)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    Logger.setSharedLogger(Logger(rootPath: folder.path, basePath: folder.path))
    Logger.shared.logToConsole = false
    return folder
}()

class FolderTests: XCTestCase {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("engine-tests-" + UUID().uuidString)

    override func setUpWithError() throws {
        _ = testLogs
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }
}

func awaited<T>(_ signal: Signal<T, NoError>) -> T? {
    let arrived = DispatchSemaphore(value: 0), value = Atomic<T?>(value: nil)
    let running = (signal |> take(1)).start(next: { next in
        _ = value.swap(next)
        arrived.signal()
    })
    defer { running.dispose() }
    return arrived.wait(timeout: .now() + 30) == .success ? value.with { $0 } : nil
}

func testPostbox(_ folder: URL) -> Postbox? {
    let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: true, key: .init(data: Data(repeating: 1, count: 32))!, salt: .init(data: Data(repeating: 2, count: 16))!)
    return awaited(openPostbox(basePath: folder.path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true,
                               isTemporary: false, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true) |> mapToSignal { result -> Signal<Postbox, NoError> in
        guard case let .postbox(postbox) = result else { return .complete() }
        return combineLatest(postbox.mediaBox.storageBox.totalSize(), postbox.mediaBox.cacheStorageBox.totalSize()) |> map { _ in postbox }
    })
}

func history(of chat: ChatLocationInput, in postbox: Postbox) -> Signal<(MessageHistoryView, ViewUpdateType, InitialMessageHistoryData?), NoError> {
    postbox.aroundMessageHistoryViewForLocation(chat, anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: 10,
                                                fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: nil,
                                                appendMessagesFromTheSameGroup: false, namespaces: .all, orderStatistics: [])
}
