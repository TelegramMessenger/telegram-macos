#if canImport(AppKit)
import AppKit
import LoomAppKit
#endif
import Foundation
import PlatformServices
import ChatCore
import InputDataUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testPasteboardKeepsExistingFilesInOrderWithDuplicates() throws {
        let context = try sharedCardAccount()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = directory.appendingPathComponent("first")
        let second = directory.appendingPathComponent("second")
        let missing = directory.appendingPathComponent("missing")
        try Data([1]).write(to: first)
        try Data([2]).write(to: second)

        let urls = [first, missing, second, first]
        #if canImport(AppKit)
        let native = NSPasteboard.withUniqueName(), pasteboard = native.platformPasteboard
        defer { native.releaseGlobally() }
        func write() -> Bool {
            native.writeObjects(urls.map { url in
                let item = NSPasteboardItem()
                item.setString(url.absoluteString, forType: .fileURL)
                return item
            })
        }
        #else
        let pasteboard: PlatformPasteboard = MemoryPasteboard()
        func write() -> Bool { pasteboard.writeFileURLs(urls) }
        #endif
        XCTAssertTrue(InputPasteboardParser.canProccessPasteboard(pasteboard, context: context))
        XCTAssertTrue(write())
        XCTAssertFalse(InputPasteboardParser.canProccessPasteboard(pasteboard, context: context))
        var received: [URL]?
        _ = InputPasteboardParser.getPasteboardUrls(pasteboard, context: context).start(next: { received = $0 })
        XCTAssertEqual(received, [first, second, first])
    }

    #if !canImport(AppKit)
    func testAPastedPictureIsRefusedOnlyWhereItCannotGoInAnyWay() throws {
        let context = try sharedCardAccount(), window = UITestBootstrap.window(), provider = LoomAsk.presentProvider
        setMimeTypesFileURL((0 ..< 5).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }.appendingPathComponent("Resources/data/mime-types.txt"))
        var refusals = 0
        LoomAsk.presentProvider = { _, _, _, _, _, _, _, _ in refusals += 1 }
        let picture = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        try Data([1]).write(to: picture)
        defer {
            LoomAsk.presentProvider = provider
            setMimeTypesFileURL(nil)
            try? FileManager.default.removeItem(at: picture)
        }
        let id = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(4))
        for (banned, isRefused) in [([], false), (.banSendPhotos, false), (.banSendFiles, false), ([.banSendPhotos, .banSendFiles], true)] as [(TelegramChatBannedRightsFlags, Bool)] {
            let group = TelegramGroup(id: id, title: "Group", photo: [], participantCount: 10, role: .member, membership: .Member, flags: [], defaultBannedRights: TelegramChatBannedRights(flags: banned, untilDate: Int32.max), migrationReference: nil, creationDate: 0, version: 0)
            let interaction = ChatInteraction(chatLocation: .peer(id), context: context), pasteboard: PlatformPasteboard = MemoryPasteboard()
            var opened: [[URL]] = []
            interaction.presentPreviewSender = { urls, _, _, _ in opened.append(urls) }
            interaction.update { $0.updatingHeader { $0.peer = group } }
            XCTAssertTrue(pasteboard.writeFileURLs([picture]))
            refusals = 0
            XCTAssertFalse(InputPasteboardParser.proccess(pasteboard: pasteboard, chatInteraction: interaction, window: window))
            XCTAssertEqual(opened, isRefused ? [] : [[picture]])
            XCTAssertEqual(refusals, isRefused ? 1 : 0)
        }
    }
    #endif
}
