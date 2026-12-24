import XCTest
import Postbox
import TelegramCore
@testable import TelegramCallsCore

final class CallPresentationTests: XCTestCase {
    private let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42))

    private func user(username: String? = nil) -> TelegramUser {
        TelegramUser(id: peerId, accessHash: nil, firstName: "Alice", lastName: nil, username: username,
                     phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil,
                     usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                     profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    func testRequestedChannelsUseTheParticipantsAudioSource() {
        typealias Participant = GroupCallParticipantsContext.Participant
        var participant = Participant(id: .peer(peerId), peer: .user(user()), ssrc: 25,
                                      videoDescription: .init(endpointId: "camera", ssrcGroups: [], audioSsrc: nil, isPaused: false),
                                      presentationDescription: .init(endpointId: "screen", ssrcGroups: [], audioSsrc: 26, isPaused: true),
                                      joinTimestamp: 1, raiseHandRating: nil, hasRaiseHand: false, activityTimestamp: nil,
                                      activityRank: nil, muteState: nil, volume: nil, about: nil, joinedVideo: true, paidStarsTotal: nil)
        let camera = participant.requestedVideoChannel(minQuality: .thumbnail, maxQuality: .full)
        XCTAssertEqual(camera?.audioSsrc, 25)
        XCTAssertEqual(camera?.peerId, 42)
        XCTAssertEqual(camera?.endpointId, "camera")
        XCTAssertEqual(camera?.ssrcGroups.count, 0)
        XCTAssertEqual(camera?.minQuality, .thumbnail)
        XCTAssertEqual(camera?.maxQuality, .full)
        let screen = participant.requestedPresentationVideoChannel(minQuality: .medium, maxQuality: .full)
        XCTAssertEqual(screen?.audioSsrc, 25)
        XCTAssertEqual(screen?.peerId, 42)
        XCTAssertEqual(screen?.endpointId, "screen")
        XCTAssertEqual(screen?.minQuality, .medium)
        XCTAssertEqual(screen?.maxQuality, .full)

        participant.videoDescription = nil
        XCTAssertNil(participant.requestedVideoChannel(minQuality: .thumbnail, maxQuality: .full))
        XCTAssertNotNil(participant.requestedPresentationVideoChannel(minQuality: .thumbnail, maxQuality: .full))
        participant.ssrc = nil
        XCTAssertNil(participant.requestedPresentationVideoChannel(minQuality: .thumbnail, maxQuality: .full))
        participant.ssrc = 25
        participant.peer = nil
        XCTAssertNil(participant.requestedPresentationVideoChannel(minQuality: .thumbnail, maxQuality: .full))
    }
}
