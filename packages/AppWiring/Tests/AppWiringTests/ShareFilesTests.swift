import AppWiring
import ChatModeTypes
import FeatureNavigation
import InputDataUI
import Foundation
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import XCTest

final class ShareFilesTests: WiringTestCase {
    private let chat = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42))
    private var openings: [ChatOpening] = []
    private var folderOfFiles: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        folderOfFiles = try folder()
        AppActions.register(.chatOpen) { [unowned self] _, opening in openings.append(opening) }
        AppActions.unregister(.featureFileSizeLimitExceed)
        watch("share.modal")
    }

    override func tearDownWithError() throws {
        AppActions.unregister(.chatOpen)
        AppActions.unregister(.featureFileSizeLimitExceed)
        AppActions.unregister(.featureShowPremiumLimit)
        try super.tearDownWithError()
    }

    private func file(_ name: String, bytes: Int = 4) throws -> URL {
        let url = folderOfFiles.appendingPathComponent(name)
        try Data(repeating: 1, count: bytes).write(to: url)
        return url
    }

    private func shareWindow(_ urls: [URL]) throws -> ShareFilesObject {
        ShareFilesObject.present(urls, in: try account())
        waitUntil("The share window opens") { !OpenedScreen.opened.isEmpty }
        return try XCTUnwrap(OpenedScreen.opened.last?.native("share") as ShareFilesObject?)
    }

    func testTheShareWindowOpensWithTheFilesAndNothingIsOpenedOrSentByIt() throws {
        let files = [try file("a.txt"), try file("b.png")]
        let share = try shareWindow(files)
        settle()
        XCTAssertEqual(OpenedScreen.opened.count, 1)
        XCTAssertEqual(share.urls, files)
        XCTAssertEqual(share.messagesCount, 2)
        XCTAssertFalse(share.multipleSelection || share.mutableSelection || share.hasInteraction)
        XCTAssertEqual(share.limit, 1)
        XCTAssertEqual(openings.count, 0)
        XCTAssertEqual(sent.count, 0)
    }

    func testNoFileOpensNoWindow() throws {
        XCTAssertFalse(ShareFilesObject.present([], in: try account()))
        settle()
        XCTAssertEqual(OpenedScreen.opened.count, 0)
    }

    func testChoosingAChatOpensItWithTheFilesWaitingForTheSendButton() throws {
        let files = [try file("a.txt"), try file("b.png")]
        let share = try shareWindow(files)
        var finished = false
        _ = share.perform(to: [chat, PeerId(7)], threadId: nil).start(completed: { finished = true })
        waitUntil("The chat opens") { finished && openings.count == 1 }
        XCTAssertEqual(openings[0].location, .peer(chat))
        XCTAssertEqual(openings[0].action, .files(list: files.map(\.path), behavior: .automatic))
        XCTAssertEqual(sent.count, 0)
    }

    func testAFileOverTheLimitIsLeftOutAndWhenNoneFitsNoChatOpens() throws {
        AppActions.register(.featureFileSizeLimitExceed) { _, size in size <= 10 }
        var limits: [PremiumLimitKind] = []
        AppActions.register(.featureShowPremiumLimit) { _, input in limits.append(input.0) }
        let small = try file("small.txt"), large = try file("large.bin", bytes: 100)

        _ = try shareWindow([small, large]).perform(to: [chat], threadId: nil).start()
        waitUntil("The chat opens") { openings.count == 1 }
        XCTAssertEqual(openings[0].action, .files(list: [small.path], behavior: .automatic))
        XCTAssertEqual(limits, [])

        _ = try shareWindow([large]).perform(to: [chat], threadId: nil).start()
        waitUntil("The limit is shown") { !limits.isEmpty }
        XCTAssertEqual(limits, [.uploadFile(100)])
        XCTAssertEqual(openings.count, 1)
    }

    func testAFileThatIsGoneByTheTimeOfTheChoiceIsNotOffered() throws {
        let gone = try file("gone.txt"), kept = try file("kept.txt")
        let share = try shareWindow([gone, kept])
        try FileManager.default.removeItem(at: gone)
        _ = share.perform(to: [chat], threadId: nil).start()
        waitUntil("The chat opens") { openings.count == 1 }
        XCTAssertEqual(openings[0].action, .files(list: [kept.path], behavior: .automatic))

        try FileManager.default.removeItem(at: kept)
        var problem: String?
        _ = share.perform(to: [chat], threadId: nil).start(error: { problem = $0 }, completed: { XCTFail("The window closes") })
        settle()
        XCTAssertEqual(problem, "Couldn't read gone.txt, kept.txt, so it wasn't sent.")
        XCTAssertEqual(openings.count, 1)
    }

    func testOnlyChatsThatTakeFilesAreOffered() throws {
        func channel(flags: TelegramChannelFlags = [], banned: TelegramChatBannedRightsFlags = []) -> TelegramChannel {
            TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(3)), accessHash: nil, title: "Group", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member,
                            info: .group(.init(flags: [])), flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil,
                            defaultBannedRights: TelegramChatBannedRights(flags: banned, untilDate: Int32.max), usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
                            approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        }
        let share = try shareWindow([try file("a.txt")])
        XCTAssertTrue(share.possibilityPerformTo(wiringUser(PeerId(7), "Person")))
        XCTAssertTrue(share.possibilityPerformTo(channel()))
        XCTAssertFalse(share.possibilityPerformTo(channel(flags: [.isForum])))
        XCTAssertFalse(share.possibilityPerformTo(channel(banned: .banSendText)))
    }
}
