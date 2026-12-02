import XCTest
import AppAnalytics
import ChatModeTypes
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramUtils
@testable import PeerInfoUI

final class PeerInfoAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.similarPeersOpenChat)
        AppActions.unregister(.peerInfoHasWallet)
        AppActions.unregister(.peerInfoSendMoney)
        AppActions.unregister(.peerInfoPreloadPeerCard)
        AppActions.unregister(.peerInfoShowPeerBalance)
        AppActions.unregister(.peerInfoMakeGroupsInCommonController)
        AppActions.unregister(.peerInfoOpenQrStudio)
        AppActions.unregister(.peerInfoPrefetchQrStudio)
        AppActions.unregister(.peerInfoShowTranslateModal)
        AppActions.unregister(.peerInfoMakeChannelVisibilityController)
        AppActions.unregister(.peerInfoMakeChannelDiscussionSetupController)
        AppActions.unregister(.peerInfoMakeWelcomeMessageController)
        AppActions.unregister(.peerInfoMakeGroupReactionsSettingsController)
        AppActions.unregister(.peerInfoShowChannelReactions)
        AppActions.unregister(.peerInfoMakeForumTopicEditController)
        AppActions.unregister(.peerInfoOpenFragment)
        AppActions.unregister(.peerInfoMakeStarMonetizationController)
        AppActions.unregister(.peerInfoShowChannelParticipant)
        AppActions.unregister(.peerInfoMakeSelectColorController)
        AppActions.unregister(.peerInfoPeerColorsLabelIcon)
        AppActions.unregister(.peerInfoFreezeAlert)
        AppActions.unregister(.peerInfoFormatPhoneNumber)
        AppActions.unregister(.peerInfoResolveUsername)
        AppActions.unregister(.peerInfoPremiumConfiguration)
        AppActions.unregister(.peerInfoShowDisableSharingModal)
        AppActions.unregister(.peerInfoExecuteNftLink)
        AppActions.unregister(.peerInfoNavigateToChat)
        super.tearDown()
    }

    func testPeerInfoAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(PeerId, AnalyticsContext), Void>.similarPeersOpenChat.name, "similarPeers.openChat")
        XCTAssertEqual(AppAction<Void, Bool>.peerInfoHasWallet.name, "peerInfo.hasWallet")
        XCTAssertEqual(AppAction<(Peer, AnalyticsContext), Void>.peerInfoSendMoney.name, "peerInfo.sendMoney")
        XCTAssertEqual(AppAction<WalletCard, Void>.peerInfoPreloadPeerCard.name, "peerInfo.preloadPeerCard")
        XCTAssertEqual(AppAction<(Peer, (() -> NSView?)?, AnalyticsContext), Void>.peerInfoShowPeerBalance.name, "peerInfo.showPeerBalance")
        XCTAssertEqual(AppAction<(PeerId, Signal<PeerInfoProfileColors?, NoError>, AnalyticsContext), ViewController?>.peerInfoMakeGroupsInCommonController.name, "peerInfo.makeGroupsInCommonController")
        XCTAssertEqual(AppAction<(PeerId, (() -> NSView?)?, AnalyticsContext), Void>.peerInfoOpenQrStudio.name, "peerInfo.openQrStudio")
        XCTAssertEqual(AppAction<Peer, Void>.peerInfoPrefetchQrStudio.name, "peerInfo.prefetchQrStudio")
        XCTAssertEqual(AppAction<(String?, String, String), Void>.peerInfoShowTranslateModal.name, "peerInfo.showTranslateModal")
        XCTAssertEqual(AppAction<(PeerId, Bool, AnyObject?), (controller: ViewController, onComplete: Signal<PeerId?, NoError>)?>.peerInfoMakeChannelVisibilityController.name, "peerInfo.makeChannelVisibilityController")
        XCTAssertEqual(AppAction<Peer, ViewController>.peerInfoMakeChannelDiscussionSetupController.name, "peerInfo.makeChannelDiscussionSetupController")
        XCTAssertEqual(AppAction<PeerId, ViewController>.peerInfoMakeWelcomeMessageController.name, "peerInfo.makeWelcomeMessageController")
        XCTAssertEqual(AppAction<(PeerId, PeerAllowedReactions?, AvailableReactions?), ViewController>.peerInfoMakeGroupReactionsSettingsController.name, "peerInfo.makeGroupReactionsSettingsController")
        XCTAssertEqual(AppAction<(PeerId, PeerAllowedReactions?, AvailableReactions, Int32?, Bool?), Void>.peerInfoShowChannelReactions.name, "peerInfo.showChannelReactions")
        XCTAssertEqual(AppAction<(PeerId, MessageHistoryThreadData, Int64), ViewController>.peerInfoMakeForumTopicEditController.name, "peerInfo.makeForumTopicEditController")
        XCTAssertEqual(AppAction<(PeerId, PeerInfoFragmentSubject, (String) -> Void), Void>.peerInfoOpenFragment.name, "peerInfo.openFragment")
        XCTAssertEqual(AppAction<(PeerId, StarsRevenueStatsContext), ViewController?>.peerInfoMakeStarMonetizationController.name, "peerInfo.makeStarMonetizationController")
        XCTAssertEqual(AppAction<(PeerId, RenderedChannelParticipant, AnalyticsContext), Void>.peerInfoShowChannelParticipant.name, "peerInfo.showChannelParticipant")
        XCTAssertEqual(AppAction<Peer, ViewController?>.peerInfoMakeSelectColorController.name, "peerInfo.makeSelectColorController")
        XCTAssertEqual(AppAction<Peer?, CGImage>.peerInfoPeerColorsLabelIcon.name, "peerInfo.peerColorsLabelIcon")
        XCTAssertEqual(AppAction<Void, Void>.peerInfoFreezeAlert.name, "peerInfo.freezeAlert")
        XCTAssertEqual(AppAction<String, String>.peerInfoFormatPhoneNumber.name, "peerInfo.formatPhoneNumber")
        XCTAssertEqual(AppAction<String, Signal<Peer?, NoError>>.peerInfoResolveUsername.name, "peerInfo.resolveUsername")
        XCTAssertEqual(AppAction<Void, any PeerInfoPremiumConfiguration>.peerInfoPremiumConfiguration.name, "peerInfo.premiumConfiguration")
        XCTAssertEqual(AppAction<(PeerId, (Bool) -> Void), Void>.peerInfoShowDisableSharingModal.name, "peerInfo.showDisableSharingModal")
        XCTAssertEqual(AppAction<(String, String), Void>.peerInfoExecuteNftLink.name, "peerInfo.executeNftLink")
        XCTAssertEqual(AppAction<(NavigationViewController?, ChatLocation, ChatMode, ChatFocusTarget?, Atomic<ChatLocationContextHolder?>?, AnalyticsContext), Void>.peerInfoNavigateToChat.name, "peerInfo.navigateToChat")
        AppActions.register(.similarPeersOpenChat) { _, _ in }
        AppActions.register(.peerInfoHasWallet) { _, _ in false }
        AppActions.register(.peerInfoMakeGroupsInCommonController) { _, _ in nil }
        AppActions.register(.peerInfoFormatPhoneNumber) { _, number in number }
        XCTAssertTrue(AppActions.isRegistered(.similarPeersOpenChat))
        XCTAssertTrue(AppActions.isRegistered(.peerInfoHasWallet))
        XCTAssertTrue(AppActions.isRegistered(.peerInfoMakeGroupsInCommonController))
        XCTAssertTrue(AppActions.isRegistered(.peerInfoFormatPhoneNumber))
    }
}
