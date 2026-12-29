import SwiftSignalKit
import TelegramCore
import XCTest
@testable import CallRules

final class GroupCallSpeakersTests: XCTestCase {
    private typealias Participant = GroupCallParticipantsContext.Participant

    private let alice = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2))
    private let bob = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(3))

    private func participant(_ id: EnginePeer.Id, ssrc: UInt32?, screen: UInt32? = nil, isKnown: Bool = true) -> Participant {
        let user = TelegramUser(id: id, accessHash: nil, firstName: "Name", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [],
                                storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        return Participant(id: .peer(id), peer: isKnown ? .user(user) : nil, ssrc: ssrc, videoDescription: nil, presentationDescription: screen.map { .init(endpointId: "screen", ssrcGroups: [], audioSsrc: $0, isPaused: false) },
                           joinTimestamp: 1, raiseHandRating: nil, hasRaiseHand: false, activityTimestamp: nil, activityRank: nil, muteState: nil, volume: nil, about: nil, joinedVideo: false, paidStarsTotal: nil)
    }

    private func current<T>(_ signal: Signal<T, NoError>) -> T? {
        var value: T?
        signal.start(next: { value = $0 }).dispose()
        return value
    }

    func testAParticipantIsHeardOnTheMicrophoneAndTheScreen() {
        var mapping: [UInt32: GroupCallSsrcMapping] = [:]
        mapping.record(participant(alice, ssrc: 10, screen: 11))
        mapping.record(participant(bob, ssrc: 20, isKnown: false))
        mapping.record(participant(bob, ssrc: nil, screen: 21))
        XCTAssertEqual(mapping, [10: .init(peerId: alice, isPresentation: false), 11: .init(peerId: alice, isPresentation: true), 21: .init(peerId: bob, isPresentation: true)])
    }

    func testOnlyTheAskedSourcesAreNamed() {
        let participants = [participant(alice, ssrc: 10, screen: 11), participant(bob, ssrc: 10), participant(bob, ssrc: 20), participant(bob, ssrc: 30, isKnown: false)]
        XCTAssertEqual(groupCallUsers(of: [10, 11, 30, 40], in: participants), [10: 2, 11: 2])
        XCTAssertEqual(groupCallUsers(of: [], in: participants), [:])
    }

    func testASpeakerWhoPausesStaysForTwoSeconds() {
        let speakers = SpeakingParticipantsContext()
        speakers.update(levels: [(alice, 10, 0.5, true), (bob, 20, 0.5, false)], at: 100)
        XCTAssertEqual(current(speakers.get()), [alice: 10])
        speakers.update(levels: [(alice, 10, 0, false)], at: 101)
        XCTAssertEqual(current(speakers.get()), [alice: 10])
        speakers.update(levels: [(alice, 10, 0, false)], at: 102)
        XCTAssertEqual(current(speakers.get()), [:])
    }

    func testASpeakerWhoIsNoLongerHeardStaysForThreeSeconds() {
        let speakers = SpeakingParticipantsContext()
        speakers.update(levels: [(alice, 10, 0.5, true)], at: 100)
        speakers.update(levels: [], at: 102)
        XCTAssertEqual(current(speakers.get()), [alice: 10])
        speakers.update(levels: [(bob, 20, 0.1, true)], at: 103)
        XCTAssertEqual(current(speakers.get()), [:])
    }

    func testSilenceHasNoAudioLevel() {
        let speakers = SpeakingParticipantsContext()
        speakers.update(levels: [(alice, 10, 0.001, true), (bob, 20, 0.002, false)], at: 100)
        XCTAssertEqual(current(speakers.getAudioLevels())?.map(\.0), [bob])
    }
}
