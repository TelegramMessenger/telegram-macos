import AccountTestSupport
import ChatExport
import Foundation
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend
import UITestSupport
import XCTest
@testable import ChatExportUI

private final class OfflineContext: TestAccountContext {
    let chats: PrivateChats
    init(_ chats: PrivateChats) { self.chats = chats; super.init() }
    override var engine: TelegramEngine { chats.engine }
    override var account: Account { chats.engine.account }
}

final class FullExportTests: XCTestCase {
    func testAnExportThatCannotLoadTheChatListFailsAndLeavesNoFolder() throws {
        let chats = try PrivateChats(), folder = FileManager.default.temporaryDirectory.appendingPathComponent("full-export-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { chats.close(); try? FileManager.default.removeItem(at: folder) }
        func updates(_ sections: FullExportSections) -> [ExportUpdate] {
            let ended = expectation(description: "the export ends"), settings = FullExportSettings(sections: sections, mediaTypes: [], sizeLimit: 0, path: folder.path, format: .json, encrypted: false, chatList: chats.engine.loadAllChats(), chatsTimeout: 0.5)
            var updates: [ExportUpdate] = []
            let export = (exportAllChatsToHtml(context: OfflineContext(chats), settings: settings) |> deliverOnMainQueue).start(next: { updates.append($0) }, completed: { ended.fulfill() })
            defer { export.dispose() }
            wait(for: [ended], timeout: 20)
            return updates
        }
        XCTAssertEqual(updates(.personalChats), [.failed(ExportFailure(.chats))])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
        guard case .completed? = updates([]).last else { return XCTFail("an export without chats doesn't wait for the list") }
    }
}
