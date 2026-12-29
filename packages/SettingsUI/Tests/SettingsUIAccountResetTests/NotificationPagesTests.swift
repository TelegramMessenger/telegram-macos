import InAppSettings
import LoomCore
import TelegramCore
import TelegramMediaResources
import XCTest
@testable import SettingsUI

final class NotificationPagesTests: XCTestCase {
    func testExceptionRecordKeepsMessageAndStoryFieldsDistinct() {
        let settings = TelegramPeerNotificationSettings(
            muteState: .muted(until: .max), messageSound: .cloud(fileId: 1234567890123456789), displayPreviews: .show,
            storySettings: .init(mute: .unmuted, hideSender: .hide, sound: .none)
        )
        let group = TelegramGroup(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(42)), title: "Group", photo: [], participantCount: 1,
                                  role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
        XCTAssertEqual(NotificationPage.exception(.init(peer: EnginePeer(group), settings: settings)), .record([
            "kind": .string("legacyGroup"), "mute": .string("muted"), "sound": .string("cloud.1234567890123456789"), "previews": .string("show"),
            "storyMute": .string("unmuted"), "storyHideSender": .string("hide"), "storySound": .string("none"),
        ]))
    }

    func testAnExceptionWhoseMuteRanOutReadsAsUnmutedAndAnUnsetOneAsDefault() {
        let now: Int32 = 1_800_000_000
        for (state, name, until) in [(PeerMuteState.muted(until: now - 1), "unmuted", nil), (.muted(until: now), "unmuted", nil), (.muted(until: now + 1), "muted", now + 1),
                                     (.muted(until: .max), "muted", .max), (.unmuted, "unmuted", nil), (.default, "default", nil)] as [(PeerMuteState, String, Int32?)] {
            let mute = NotificationPage.mute(state, now: now)
            XCTAssertEqual(mute.name, name)
            XCTAssertEqual(mute.until, until)
        }
    }

    func testServerRefreshKeepsLocalOrderAndAppendsOnlyNewPeersInSourceOrder() {
        let settings = TelegramPeerNotificationSettings.defaultSettings
        for size in [0, 5, 32, 63, 64, 65, 1000] {
            let ids = (0..<size).map { EnginePeer.Id(Int64($0 + 1)) }
            let incoming = Dictionary(uniqueKeysWithValues: ids.map { ($0, settings) }).keys
            let local = EnginePeer.Id(5000)
            let cached = Array(ids.reversed())
            XCTAssertEqual(NotificationExceptions.merged([], adding: incoming), Array(incoming))
            XCTAssertEqual(NotificationExceptions.merged(cached, adding: incoming), cached)
            let current = [local] + Array(cached.prefix(size / 2))
            let expected = current + incoming.filter { !current.contains($0) }
            let merged = NotificationExceptions.merged(current, adding: incoming)
            XCTAssertEqual(merged, expected)
            XCTAssertEqual(NotificationExceptions.merged(merged, adding: incoming), expected)
            if !cached.isEmpty {
                let replaced = [local] + Array(cached.dropFirst())
                XCTAssertEqual(NotificationExceptions.merged(replaced, adding: incoming), replaced + Array(cached.prefix(1)))
            }
        }
    }

    func testLegacyToneKeepsItsRawCategoryIndexAndSavedMembership() {
        let fileId: Int64 = 5078299559046677214
        let tone = PeerMessageSound.cloud(fileId: fileId)
        let file = TelegramMediaFile(
            fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: fileId), partialReference: nil,
            resource: LocalFileReferenceMediaResource(localFilePath: "/sample.m4a", randomId: 0),
            previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
            mimeType: "audio/mp4", size: nil, attributes: [], alternativeRepresentations: []
        )
        XCTAssertEqual(NotificationTones.legacy(tone, saved: nil), ["category": "modern", "index": 6, "saved": false])
        XCTAssertEqual(NotificationTones.legacy(tone, saved: [.init(file: file)]), ["category": "modern", "index": 6, "saved": true])
        XCTAssertEqual(NotificationTones.legacy(defaultCloudPeerNotificationSound, saved: []), ["category": "modern", "index": 100, "saved": false])
        XCTAssertEqual(NotificationTones.legacy(.cloud(fileId: 1), saved: []), .null)
    }

    func testToneIdsKeepTheirReservedValueRules() {
        for id in [".none", "default.", "modern.2147483648", "", "cloud"] { XCTAssertNil(NotificationTones.sound(id), id) }
        XCTAssertEqual(NotificationTones.sound("cloud.-9223372036854775808"), .cloud(fileId: .min))
        for sound: PeerMessageSound in [.none, .default, .bundledClassic(id: 2), .bundledModern(id: 5), .cloud(fileId: 42)] {
            XCTAssertEqual(NotificationTones.sound(NotificationTones.id(sound)), sound)
        }
    }
}
