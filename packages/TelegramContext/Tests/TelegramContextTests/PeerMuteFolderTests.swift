@testable import AccountTestSupport
import Foundation
import InAppSettings
import SwiftSignalKit
import TelegramCore
import XCTest

final class PeerMuteFolderTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDown() { OfflineAccount.removeAccountDirectory(root) }

    private func channel(_ raw: Int64, broadcast: Bool) -> TelegramChannel {
        TelegramChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(raw)), accessHash: nil, title: "C\(raw)", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: broadcast ? .broadcast(.init(flags: [])) : .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    func testAFolderIsMutedWhenEveryChatInItIsMutedAsTheListShowsIt() throws {
        let engine = TelegramEngine(account: try OfflineAccount.open(at: root.path).account), postbox = engine.account.postbox
        let now: Int32 = 1_800_000_000
        let running = channel(1, broadcast: true), ended = channel(2, broadcast: true), plain = channel(3, broadcast: true), group = channel(4, broadcast: false), untouched = channel(6, broadcast: true)
        let community = TelegramCommunity(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(5)), accessHash: nil, title: "T", photo: [], creationDate: 0, participationStatus: .member, flags: [], collapsedInDialogs: nil, adminRights: nil, defaultBannedRights: nil)
        func settings(_ state: PeerMuteState) -> TelegramPeerNotificationSettings { TelegramPeerNotificationSettings(muteState: state, messageSound: .default, displayPreviews: .default, storySettings: .default) }
        let folders: [[EnginePeer.Id]] = [[running.id, plain.id], [running.id, ended.id], [running.id, group.id], [plain.id], [], [community.id], [untouched.id], [EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(99))]]
        let answers = try OfflineAccount.first(updateGlobalNotificationSettingsInteractively(postbox: postbox) { settings in var settings = settings; settings.channels.enabled = false; return settings }
            |> mapToSignal { _ in postbox.transaction { transaction in
                transaction.updatePeersInternal([running, ended, plain, group, community, untouched] as [EngineRawPeer]) { _, new in new }
                transaction.updateCurrentPeerNotificationSettings([running.id: settings(.muted(until: now + 100)), ended.id: settings(.muted(until: now - 100)), plain.id: settings(.default)])
            } }
            |> mapToSignal { _ in combineLatest(folders.map { PeerMuteRules.allMuted(engine, peerIds: $0, serverNow: now) }) },
            timeout: 10)
        XCTAssertEqual(answers, [true, false, false, true, true, true, true, false])
    }
}
