import CallEngine
import CallRules
import Postbox
import TelegramCore
import XCTest
@testable import CallSessions

final class GroupCallAudioLevelsTests: XCTestCase {
    func testMapAudioLevels() {
        let me = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1))
        let alice = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(2))
        let bob = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(3))
        let mapping: [UInt32: GroupCallSsrcMapping] = [
            10: GroupCallSsrcMapping(peerId: alice, isPresentation: false),
            20: GroupCallSsrcMapping(peerId: bob, isPresentation: true),
        ]
        let input: [GroupCallInstance.Voice] = [
            .init(source: 0, level: 0.4, isSpeaking: true),
            .init(source: 10, level: 0.7, isSpeaking: true),
            .init(source: 20, level: 0.9, isSpeaking: true),
            .init(source: 30, level: 0.5, isSpeaking: false),
        ]

        let unmuted = mapGroupCallAudioLevels(levels: input, joinAsPeerId: me, ssrcMapping: mapping, isMuted: false, isStream: false)
        XCTAssertEqual(unmuted.mappedLevels.count, 2)
        XCTAssertEqual(unmuted.mappedLevels[0].0, me)
        XCTAssertEqual(unmuted.mappedLevels[0].1, 0)
        XCTAssertEqual(unmuted.mappedLevels[1].0, alice)
        XCTAssertEqual(unmuted.mappedLevels[1].1, 10)
        XCTAssertEqual(unmuted.reportedMyLevel, 0.6, accuracy: 0.0001)
        XCTAssertTrue(unmuted.reportedMyHasVoice)
        XCTAssertEqual(unmuted.ssrcsToEnsure, [30])

        let mutedStream = mapGroupCallAudioLevels(levels: input, joinAsPeerId: me, ssrcMapping: mapping, isMuted: true, isStream: true)
        XCTAssertEqual(mutedStream.reportedMyLevel, 0)
        XCTAssertFalse(mutedStream.reportedMyHasVoice)
        XCTAssertTrue(mutedStream.ssrcsToEnsure.isEmpty)
    }
}
