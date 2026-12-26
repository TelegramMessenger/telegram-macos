import AppWiring
import AvatarEditorUI
import FeatureNavigation
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import SettingsUI
import StarsUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import XCTest

final class SettingsWiringTests: WiringTestCase {
    func testEveryAppInstallsThePagesOfTheSettings() throws {
        AppActions.unregister(.settingsDownloadAndApplyCloudTheme)
        AppHooks.install { nil }
        let context = try account()
        XCTAssertNotNil(SettingsHooks.shared.makeDrawnChatPreview(context, false))
        XCTAssertNotNil(SettingsHooks.shared.makeThemeChatPreview(context, true))
        XCTAssertTrue(AppActions.isRegistered(.settingsDownloadAndApplyCloudTheme))
        guard case let .record(times) = context.hooks.solarTimes(52.5, 13.4) else { return XCTFail("There is no record") }
        XCTAssertNotNil(times["sunset"])
    }

    func testAnAvatarFindsItsPersonWithoutThePageHandingItOver() throws {
        AppHooks.installAvatars()
        let context = try account(), id = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(77))
        let person = TelegramUser(id: id, accessHash: nil, firstName: "Ada", lastName: "Lovelace", username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let stored = expectation(description: "stored")
        _ = context.account.postbox.transaction { updatePeersCustom(transaction: $0, peers: [person]) { $1 } }.start(completed: { stored.fulfill() })
        wait(for: [stored], timeout: 30)
        var shown: LoomPixelImage?
        let avatars = LoomPeerAvatars.make(account: context.account, fallback: nil)
        let request = avatars.loadImage("peer:\(id.toInt64()):letters:30", size: CGSize(width: 120, height: 120), scale: 1) { image, _ in shown = image }
        withExtendedLifetime(avatars) { waitUntil("the letters of the person") { shown?.width == 120 } }
        request?.cancel()
    }

    func testTheStatesOfAVideoAvatarReachTheSettingsPageInOrder() {
        let states: [VideoAvatarGeneratorState] = [.start(thumb: "/missing/thumb.jpg"), .progress(0.5), .complete(thumb: "/missing/thumb.jpg", video: "/missing/film.mp4", keyFrame: 1.5), .error]
        var received: [SettingsAvatarVideoState] = []
        let done = expectation(description: "all states")
        let subscription = (settingsAvatarVideoImages(Signal<VideoAvatarGeneratorState, NoError> { subscriber in
            states.forEach(subscriber.putNext)
            subscriber.putCompletion()
            return EmptyDisposable
        })).start(next: { received.append($0.0) }, completed: { done.fulfill() })
        wait(for: [done], timeout: 30)
        subscription.dispose()
        XCTAssertEqual(received, [.start(thumb: "/missing/thumb.jpg"), .progress(0.5), .complete(thumb: "/missing/thumb.jpg", video: "/missing/film.mp4", keyFrame: 1.5), .error])
    }

    func testStarsAndPremiumAreAnsweredForEveryApp() {
        AppHooks.install { nil }
        XCTAssertTrue(AppActions.isRegistered(.featureShowPremiumLimit) && AppActions.isRegistered(.featureShowFileLimit) && AppActions.isRegistered(.featureShowMultigift))
        XCTAssertTrue(AppActions.isRegistered(.starsOpenMarketplaceWallet) && AppActions.isRegistered(.starsSendOnchainGiftOffer) && AppActions.isRegistered(.starsGiftMoveToGiftsAction))
        XCTAssertTrue(GiftOrder.self is any LoomGiftOrder.Type && PaymentSheet.self is any LoomPaymentHost.Type && StarReceipt.self is any LoomStarReceipt.Type)
    }
}
