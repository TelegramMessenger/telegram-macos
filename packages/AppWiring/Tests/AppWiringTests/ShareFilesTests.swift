import AppWiring
import ChatModeTypes
import FeatureNavigation
import Foundation
import SwiftSignalKit
import TelegramContext
import TelegramCore
import XCTest

final class ShareFilesTests: WiringTestCase {
    private let chat = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42))
    private var openings: [ChatOpening] = [], folderOfFiles: URL!

    override func setUpWithError() throws {
        try super.setUpWithError(); folderOfFiles = try folder()
        AppActions.register(.chatOpen) { [unowned self] _, opening in openings.append(opening) }
        watch("share.modal")
    }

    override func tearDownWithError() throws {
        AppActions.unregister(.chatOpen); AppActions.unregister(.featureFileSizeLimitExceed)
        try super.tearDownWithError()
    }

    private func file(_ name: String) throws -> URL {
        let url = folderOfFiles.appendingPathComponent(name)
        try Data(repeating: 1, count: 4).write(to: url)
        return url
    }

    private func shareWindow(_ urls: [URL]) throws -> ShareFilesObject {
        ShareFilesObject.present(urls, in: try account())
        waitUntil("The share window opens") { !OpenedScreen.opened.isEmpty }
        return try XCTUnwrap(OpenedScreen.opened.last?.native("share") as ShareFilesObject?)
    }

    func testTheShareWindowOpensWithTheFilesAndNothingIsOpenedOrSentByIt() throws {
        let files = [try file("a.txt"), try file("b.png")], share = try shareWindow(files)
        settle()
        XCTAssertEqual(OpenedScreen.opened.count, 1)
        XCTAssertEqual(share.urls, files)
        XCTAssertEqual(share.messagesCount, 2)
        XCTAssertFalse(share.multipleSelection || share.mutableSelection || share.hasInteraction)
        XCTAssertEqual(share.limit, 1)
        XCTAssertEqual([openings.count, sent.count], [0, 0])
    }

    func testNoFileOpensNoWindow() throws {
        XCTAssertFalse(ShareFilesObject.present([], in: try account()))
        settle(); XCTAssertEqual(OpenedScreen.opened.count, 0)
    }

    func testChoosingAChatOpensItWithTheFilesWaitingForTheSendButton() throws {
        let files = [try file("a.txt"), folderOfFiles.appendingPathComponent("gone.png")], share = try shareWindow(files)
        var finished = false
        _ = share.perform(to: [chat, EnginePeer.Id(7)], threadId: nil).start(completed: { finished = true })
        waitUntil("The chat opens") { finished && openings.count == 1 }
        XCTAssertEqual(openings[0].location, .peer(chat))
        XCTAssertEqual(openings[0].action, .files(list: files.map(\.path), behavior: .automatic))
        XCTAssertEqual(sent.count, 0)
    }

    func testRejectedFilesKeepThePickerOpen() throws {
        AppActions.register(.featureFileSizeLimitExceed) { _, size in size <= 1 }
        for url in [folderOfFiles.appendingPathComponent("gone.txt"), try file("large")] {
            var error: String?
            _ = ShareFilesObject(try account(), urls: [url]).perform(to: [chat], threadId: nil).start(error: { error = $0 }, completed: { XCTFail("closed") })
            waitUntil("the file is refused") { error?.isEmpty == false }
            XCTAssertTrue(openings.isEmpty && sent.isEmpty)
        }
    }
    func testOnlyChatsThatTakeFilesAreOffered() throws {
        func channel(flags: TelegramChannelFlags = [], banned: TelegramChatBannedRightsFlags = []) -> TelegramChannel {
            TelegramChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(3)), accessHash: nil, title: "Group", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member,
                            info: .group(.init(flags: [])), flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil,
                            defaultBannedRights: TelegramChatBannedRights(flags: banned, untilDate: Int32.max), usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
                            approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        }
        let share = try shareWindow([try file("a.txt")])
        XCTAssertTrue(share.possibilityPerformTo(wiringUser(EnginePeer.Id(7), "Person")))
        XCTAssertTrue(share.possibilityPerformTo(channel()))
        XCTAssertFalse(share.possibilityPerformTo(channel(flags: [.isForum])))
        XCTAssertFalse(share.possibilityPerformTo(channel(banned: .banSendText)))
    }
}
