import XCTest
import LoomCore
import Postbox
import TelegramCore
@testable import TelegramEngineBackend

final class LoomNotificationExceptionsTests: XCTestCase {
    func testExceptionRecordKeepsMessageAndStoryFieldsDistinct() {
        let settings = TelegramPeerNotificationSettings(
            muteState: .muted(until: .max), messageSound: .cloud(fileId: 1234567890123456789), displayPreviews: .show,
            storySettings: .init(mute: .unmuted, hideSender: .hide, sound: .none)
        )
        let channel = TelegramChannel(
            id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(42)),
            accessHash: nil, title: "Group", username: nil, photo: [], creationDate: 0, version: 1,
            participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil,
            adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil,
            nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
            emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
            sendPaidMessageStars: nil, linkedMonoforumId: nil
        )
        let exception = LoomNotificationException(peer: .channel(channel), settings: settings)
        XCTAssertEqual(LoomNotificationRecords.exception(exception), .record([
            "kind": .string("supergroup"), "mute": .string("muted"), "sound": .string("cloud.1234567890123456789"),
            "storyMute": .string("unmuted"), "storyHideSender": .string("hide"), "storySound": .string("none"),
        ]))
    }

    func testAnExceptionWhoseMuteRanOutReadsAsUnmutedAndAnUnsetOneAsDefault() {
        let now: Int32 = 1_800_000_000
        for (state, name, until) in [(PeerMuteState.muted(until: now - 1), "unmuted", nil), (.muted(until: now), "unmuted", nil), (.muted(until: now + 1), "muted", now + 1),
                                     (.muted(until: .max), "muted", .max), (.unmuted, "unmuted", nil), (.default, "default", nil)] as [(PeerMuteState, String, Int32?)] {
            let mute = LoomNotificationRecords.mute(state, serverNow: now)
            XCTAssertEqual(mute.name, name)
            XCTAssertEqual(mute.until, until)
        }
    }

    func testResetClearsTheSnapshotAndPreservesNewExceptionsInOrder() {
        let added = [PeerId(7001), PeerId(7002)]
        for size in [0, 1, 5, 1000] {
            let snapshot = (0..<size).map { PeerId(Int64($0 + 1)) }
            XCTAssertEqual(LoomNotificationExceptions.remainingPeerIds(snapshot, afterResetOf: snapshot), [])
            XCTAssertEqual(LoomNotificationExceptions.remainingPeerIds([], afterResetOf: snapshot), [])
            let current = [added[0]] + Array(snapshot.reversed()) + [added[1]]
            XCTAssertEqual(LoomNotificationExceptions.remainingPeerIds(current, afterResetOf: snapshot), added)
            if !snapshot.isEmpty {
                let replaced = [added[0]] + Array(snapshot.dropFirst())
                XCTAssertEqual(LoomNotificationExceptions.remainingPeerIds(replaced, afterResetOf: snapshot), [added[0]])
            }
        }
    }

    func testServerRefreshKeepsLocalOrderAndAppendsOnlyNewPeersInSourceOrder() {
        let settings = TelegramPeerNotificationSettings.defaultSettings
        for size in [0, 5, 32, 63, 64, 65, 1000] {
            let ids = (0..<size).map { PeerId(Int64($0 + 1)) }
            let incoming = Dictionary(uniqueKeysWithValues: ids.map { ($0, settings) }).keys
            let local = PeerId(5000)
            let cached = Array(ids.reversed())
            XCTAssertEqual(LoomNotificationExceptions.mergedPeerIds([], adding: incoming), Array(incoming))
            XCTAssertEqual(LoomNotificationExceptions.mergedPeerIds(cached, adding: incoming), cached)
            let current = [local] + Array(cached.prefix(size / 2))
            let expected = current + incoming.filter { !current.contains($0) }
            let merged = LoomNotificationExceptions.mergedPeerIds(current, adding: incoming)
            XCTAssertEqual(merged, expected)
            XCTAssertEqual(LoomNotificationExceptions.mergedPeerIds(merged, adding: incoming), expected)
            if !cached.isEmpty {
                let replaced = [local] + Array(cached.dropFirst())
                XCTAssertEqual(LoomNotificationExceptions.mergedPeerIds(replaced, adding: incoming), replaced + Array(cached.prefix(1)))
            }
        }
    }

    func testLegacyToneKeepsItsRawCategoryIndexAndSavedMembership() {
        let fileId: Int64 = 5078299559046677214
        let tone = PeerMessageSound.cloud(fileId: fileId)
        let file = TelegramMediaFile(
            fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: fileId), partialReference: nil,
            resource: LocalFileReferenceMediaResource(localFilePath: "/sample.m4a", randomId: 0),
            previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
            mimeType: "audio/mp4", size: nil, attributes: [], alternativeRepresentations: []
        )
        XCTAssertEqual(LoomNotificationTones.legacy(tone, saved: nil), [
            "category": "modern", "index": 6, "saved": false,
        ])
        XCTAssertEqual(LoomNotificationTones.legacy(tone, saved: [.init(file: file)]), [
            "category": "modern", "index": 6, "saved": true,
        ])
        XCTAssertEqual(LoomNotificationTones.legacy(defaultCloudPeerNotificationSound, saved: []), [
            "category": "modern", "index": 100, "saved": false,
        ])
        XCTAssertEqual(LoomNotificationTones.legacy(.cloud(fileId: 1), saved: []), .null)
    }
}
