import XCTest
import SwiftSignalKit
import TelegramCore
@testable import InlineStickers

final class PremiumStatusPeerObservationTests: XCTestCase {
    private func makeUser(id: Int64, firstName: String) -> TelegramUser {
        TelegramUser(
            id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)),
            accessHash: nil,
            firstName: firstName,
            lastName: nil,
            username: nil,
            phone: nil,
            photo: [],
            botInfo: nil,
            restrictionInfo: nil,
            flags: [],
            emojiStatus: nil,
            usernames: [],
            storiesHidden: nil,
            nameColor: nil,
            backgroundEmojiId: nil,
            profileColor: nil,
            profileBackgroundEmojiId: nil,
            subscriberCount: nil,
            verificationIconFileId: nil
        )
    }

    func testPeerMutationForSamePeerIdReusesExistingSubscription() {
        let owner = NSObject()
        let observation = PremiumStatusPeerObservation()
        let pipe = ValuePipe<EngineRawPeer>()
        var subscriptions = 0
        var disposed = 0
        var receivedFromLatest: [String] = []

        let observe: () -> Signal<EngineRawPeer, NoError> = {
            subscriptions += 1
            return pipe.signal() |> afterDisposed { disposed += 1 }
        }

        let user1 = makeUser(id: 42, firstName: "Alice")
        let user2 = makeUser(id: 42, firstName: "Alice Updated")
        let user3 = makeUser(id: 42, firstName: "Alice Final")

        observation.update(peer: user1, owner: owner, enabled: true, observe: observe) { _ in
            XCTFail("superseded callback should not fire")
        }
        XCTAssertEqual(subscriptions, 1)
        XCTAssertEqual(disposed, 0)

        observation.update(peer: user2, owner: owner, enabled: true, observe: observe) { updated in
            if let user = updated as? TelegramUser, let name = user.firstName {
                receivedFromLatest.append(name)
            }
        }
        XCTAssertEqual(subscriptions, 1)
        XCTAssertEqual(disposed, 0)

        pipe.putNext(user3)
        XCTAssertEqual(receivedFromLatest, ["Alice Final"])

        let otherUser = makeUser(id: 99, firstName: "Bob")
        observation.update(peer: otherUser, owner: owner, enabled: true, observe: observe) { _ in }
        XCTAssertEqual(subscriptions, 2)
        XCTAssertEqual(disposed, 1)
    }
}
