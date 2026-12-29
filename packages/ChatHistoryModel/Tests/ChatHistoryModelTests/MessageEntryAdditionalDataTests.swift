import Foundation
import UITestSupport
import XCTest
@testable import TelegramCore
@testable import ChatHistoryModel

final class MessageEntryAdditionalDataTests: XCTestCase {
    func testDownloadSettingsSurviveHistoryProjectionAndOverlayCopies() {
        let defaults = MessageEntryAdditionalData().automaticDownload
        let disabled = defaults.settings.with(\.automaticDownload, false)
        let moved = defaults.settings.with(\.downloadFolder, "/custom/downloads")
        let video = defaults.settings.categories.video.with(\.fileSize, 1024)
        let limited = defaults.settings.with(\.categories, defaults.settings.categories.with(\.video, video))
        for settings in [defaults.settings, disabled, moved, limited] {
            let data = MessageEntryAdditionalData(automaticDownload: .init(settings))
            let overlay = data.withOverlay(isRevealed: true, factCheckRevealed: false, solutionRevealed: true, pollStateData: .init(), isThreadLoading: false, transribeState: nil)
            XCTAssertEqual(data.automaticDownload.settings, settings)
            XCTAssertEqual(overlay.automaticDownload.settings, settings)
            XCTAssertEqual(overlay.automaticDownload, MessageEntryAdditionalData.AutoDownloadProjection(settings))
            XCTAssertEqual(data == MessageEntryAdditionalData(), settings == defaults.settings)
        }
    }

    func testARevealedSpoilerMakesANewRowForThatMessageOnly() {
        TestTheme.once
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7))
        func message(_ id: Int32) -> EngineRawMessage {
            EngineRawMessage(stableId: UInt32(id), stableVersion: 0, id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1000 + id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "a secret", attributes: [], media: [], peers: EngineSimpleDictionary(), associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }
        let history = [1, 2].map { EngineRawMessageHistoryEntry(message: message($0), isRead: true, location: nil, monthLocation: nil, attributes: EngineRawMutableMessageHistoryEntryAttributes(authorIsContact: false)) }
        func rows(_ revealed: Set<EngineMessage.Id>) -> [Int32: MessageEntryAdditionalData] {
            var result: [Int32: MessageEntryAdditionalData] = [:]
            for entry in messageEntries(history, spoilersRevealed: revealed) {
                if let message = entry.message { result[message.id.id] = entry.additionalData }
            }
            return result
        }

        let hidden = rows([])
        let shown = rows([message(1).id])
        XCTAssertNotEqual(shown[1], hidden[1])
        XCTAssertEqual(shown[2], hidden[2])
        XCTAssertEqual(shown[1]?.spoilerRevealed, true)
        XCTAssertEqual(hidden[1]?.withOverlay(isRevealed: false, factCheckRevealed: false, solutionRevealed: false, pollStateData: .init(), isThreadLoading: false, transribeState: nil, spoilerRevealed: true).spoilerRevealed, true)
    }

    func testWallpaperProjectionTracksPresenceAndComparesValuesAcrossUpdates() throws {
        typealias Projection = MessageEntryAdditionalData.CachedDataProjection
        let user = CachedUserData()
        let channel = CachedChannelData()
        let plain = try XCTUnwrap(Projection(from: user))
        let first = try XCTUnwrap(Projection(from: user.withUpdatedWallpaper(.color(0x112233))))
        let same = try XCTUnwrap(Projection(from: channel.withUpdatedWallpaper(.color(0x112233))))
        let changed = try XCTUnwrap(Projection(from: channel.withUpdatedWallpaper(.color(0x445566))))
        XCTAssertNil(Projection(from: nil))
        XCTAssertNil(plain.wallpaper)
        XCTAssertEqual(first.wallpaper, .color(0x112233))
        XCTAssertEqual(first, same)
        XCTAssertNotEqual(first, changed)
        XCTAssertNotEqual(first, plain)
        XCTAssertNotEqual(MessageEntryAdditionalData(cachedData: plain), MessageEntryAdditionalData())
        XCTAssertEqual(MessageEntryAdditionalData(cachedData: first), MessageEntryAdditionalData(cachedData: same))
        XCTAssertNotEqual(MessageEntryAdditionalData(cachedData: first), MessageEntryAdditionalData(cachedData: changed))
    }

    func testEventLogSurvivesOverlayChangesAndKeepsEditsDistinct() throws {
        let channelId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(3000))
        let channel = TelegramChannel(id: channelId, accessHash: nil, title: "Channel", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        let original = EngineRawMessage(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: channelId, namespace: Namespaces.Message.Cloud, id: 10), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1000, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "comment", attributes: [], media: [], peers: EngineSimpleDictionary([channelId: channel]), associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let edit = original.withUpdatedText("Edited")
        let first = AdminLogEvent(id: 100, peerId: channelId, date: 1010, action: .editMessage(prev: original, new: edit))
        let second = AdminLogEvent(id: 101, peerId: channelId, date: 1020, action: .deleteMessage(edit))
        func row(_ event: AdminLogEvent?) -> ChatHistoryEntry {
            .MessageEntry(edit, edit.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init(nil, .init(eventLog: event)))
        }

        let ordinary = row(nil)
        let older = row(first)
        let newer = row(second)
        XCTAssertNil(ordinary.additionalData.eventLog)
        XCTAssertEqual(ordinary.stableId, .message(edit))
        XCTAssertNotEqual(ordinary, older)
        XCTAssertNotEqual(older, newer)
        XCTAssertNotEqual(older.stableId, newer.stableId)
        XCTAssertEqual(older, row(first))
        XCTAssertEqual(newer.additionalData.eventLog, second)
        let revealed = try XCTUnwrap(older.withUpdatedMessageData(for: [edit.id]) { _, data in
            data.withOverlay(isRevealed: true, factCheckRevealed: false, solutionRevealed: false, pollStateData: .init(), isThreadLoading: false, transribeState: nil)
        })
        XCTAssertEqual(revealed.stableId, older.stableId)
        XCTAssertEqual(revealed.additionalData.eventLog, first)
        XCTAssertEqual(revealed.additionalData.isRevealed, true)
        XCTAssertNil(older.additionalData.isRevealed)
        guard case let .editMessage(previous, current) = revealed.additionalData.eventLog?.action else {
            return XCTFail("Missing edit")
        }
        XCTAssertTrue(previous === original)
        XCTAssertTrue(current === edit)
    }

}
