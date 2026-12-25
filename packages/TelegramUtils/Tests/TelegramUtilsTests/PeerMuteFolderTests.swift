import InAppSettings
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class PeerMuteFolderTests: XCTestCase {
    private func channel(_ raw: Int64, broadcast: Bool) -> TelegramChannel {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(raw)), accessHash: nil, title: "C\(raw)", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: broadcast ? .broadcast(.init(flags: [])) : .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    func testAFolderIsMutedWhenEveryChatInItIsMutedAsTheListShowsIt() throws {
        let postbox = try openFixturePostbox()
        let now: Int32 = 1_800_000_000
        let running = channel(1, broadcast: true), ended = channel(2, broadcast: true), plain = channel(3, broadcast: true), group = channel(4, broadcast: false)
        func settings(_ state: PeerMuteState) -> TelegramPeerNotificationSettings { TelegramPeerNotificationSettings(muteState: state, messageSound: .default, displayPreviews: .default, storySettings: .default) }
        let folders: [[PeerId]] = [[running.id, plain.id], [running.id, ended.id], [running.id, group.id], [plain.id], [], [PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(99))]]
        let done = expectation(description: "Folders asked")
        var answers: [Bool] = []
        let request = (updateGlobalNotificationSettingsInteractively(postbox: postbox) { settings in var settings = settings; settings.channels.enabled = false; return settings }
            |> mapToSignal { _ in postbox.transaction { transaction in
                transaction.updatePeersInternal([running, ended, plain, group]) { _, new in new }
                transaction.updateCurrentPeerNotificationSettings([running.id: settings(.muted(until: now + 100)), ended.id: settings(.muted(until: now - 100)), plain.id: settings(.default)])
            } }
            |> mapToSignal { _ in combineLatest(folders.map { PeerMuteRules.allMuted(postbox, peerIds: $0, serverNow: now) }) }
            |> take(1) |> deliverOnMainQueue).start(next: { answers = $0; done.fulfill() })
        defer { request.dispose() }
        wait(for: [done], timeout: 10)
        // the channels of the account are muted by its settings: a channel left on default is muted, one whose mute ran out is not,
        // a group follows the groups setting (on), an empty folder counts as muted, a chat the database doesn't know has only its own setting
        XCTAssertEqual(answers, [true, false, false, true, true, false])
    }
}
