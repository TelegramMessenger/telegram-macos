import Foundation
import XCTest
import FeatureNavigation
import Postbox
import SwiftSignalKit
import TelegramCore

private func peerId(_ value: Int64) -> PeerId {
    PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(value))
}

private func user(_ value: Int64, username: String?) -> TelegramUser {
    TelegramUser(id: peerId(value), accessHash: nil, firstName: "Alice", lastName: nil, username: username, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
}

private final class ImmediateRenderer: LottieFrameRenderer {
    private(set) var drawn: [Int32] = []

    func renderFrameIfPossible(with index: Int32, pixels: inout [UInt8], width: Int32, height: Int32, bytesPerRow: Int32) -> Bool {
        drawn.append(index)
        pixels[0] = UInt8(width)
        return true
    }

    func endFrame() -> Int32 { 1 }
}

final class FeatureNavigationRulesTests: XCTestCase {
    func testAPrivateListDecidesAloneWhichChatsAreVisible() {
        let hidden = FeatureHiddenChatsVisibility(hiddenPeerIds: [peerId(1)], privatePeerIds: nil)
        XCTAssertFalse(hidden.isPrivate)
        XCTAssertEqual([1, 2].map { hidden.isVisible(peerId($0)) }, [false, true])
        let inPrivate = FeatureHiddenChatsVisibility(hiddenPeerIds: [peerId(1)], privatePeerIds: [peerId(1)])
        XCTAssertTrue(inPrivate.isPrivate)
        XCTAssertEqual([1, 2].map { inPrivate.isVisible(peerId($0)) }, [true, false])
        XCTAssertTrue(FeatureHiddenChatsVisibility.unfiltered.isVisible(peerId(1)))
    }

    func testAHiddenChatIsSilentUntilThePrivateListNamesIt() {
        let outside = FeatureHiddenChatsVisibility(hiddenPeerIds: [peerId(1), peerId(2)], privatePeerIds: nil)
        let inside = FeatureHiddenChatsVisibility(hiddenPeerIds: [peerId(1), peerId(2)], privatePeerIds: [peerId(1)])
        XCTAssertEqual([1, 2, 3].map { outside.allowsActivity(from: peerId($0)) }, [false, false, true])
        XCTAssertEqual([1, 2, 3].map { inside.allowsActivity(from: peerId($0)) }, [true, false, true])
        XCTAssertEqual([1, 2, 3].map { inside.opensWithoutHistory(peerId($0)) }, [false, true, false])
    }

    func testAHiddenUserLooksLikeAStrangerFromFourLettersOfTheUsername() {
        let hidden = FeatureHiddenChatsVisibility(hiddenPeerIds: [peerId(1)], privatePeerIds: nil)
        let alice = user(1, username: "AliceSmith")
        XCTAssertTrue(hidden.showsAsStranger(alice, query: "  @Alic\n"))
        XCTAssertTrue(hidden.showsAsStranger(alice, query: "alicesmith"))
        XCTAssertFalse(hidden.showsAsStranger(alice, query: "@ali"))
        XCTAssertFalse(hidden.showsAsStranger(alice, query: "smith"))
        XCTAssertFalse(hidden.showsAsStranger(user(1, username: nil), query: "alice"))
        XCTAssertFalse(hidden.showsAsStranger(user(2, username: "AliceSmith"), query: "alice"))
        XCTAssertFalse(FeatureHiddenChatsVisibility(hiddenPeerIds: [peerId(1)], privatePeerIds: []).showsAsStranger(alice, query: "alice"))
    }

    func testARendererWithoutAWaitingDrawDrawsAtOnce() {
        let renderer = ImmediateRenderer()
        var pixels: [UInt8] = [0, 0, 0, 0]
        XCTAssertTrue(renderer.renderFrameWaiting(with: 7, pixels: &pixels, width: 1, height: 1, bytesPerRow: 4, timeout: 1))
        XCTAssertEqual(renderer.drawn, [7])
        XCTAssertEqual(pixels[0], 1)
    }

    func testUntilHooksAreInstalledLocationIsDisabledAndNothingIsModal() {
        let hooks = FeatureNavigationHooks()
        var disabled = false
        _ = hooks.requestUserLocation().start(next: { if case .disabled = $0 { disabled = true } })
        XCTAssertTrue(disabled)
        XCTAssertFalse(hooks.hasFeatureModal(.premiumBoarding, nil))
        XCTAssertFalse(hooks.hasFeatureModal(.previewSender, nil))
    }

    func testAPeerTitleComesFromTheInstalledProvider() {
        let previous = FeaturePeerAvatars.peerDisplayTitleProvider
        defer { FeaturePeerAvatars.peerDisplayTitleProvider = previous }
        FeaturePeerAvatars.peerDisplayTitleProvider = nil
        XCTAssertEqual(FeaturePeerAvatars.peerDisplayTitle(user(1, username: nil)), "Alice")
        FeaturePeerAvatars.peerDisplayTitleProvider = { _ in "Saved Messages" }
        XCTAssertEqual(FeaturePeerAvatars.peerDisplayTitle(user(1, username: nil)), "Saved Messages")
    }
}
