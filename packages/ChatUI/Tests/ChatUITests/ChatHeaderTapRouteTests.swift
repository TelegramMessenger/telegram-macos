import XCTest
import LoomTelegram
import Postbox
import TelegramCore
@testable import ChatUI

final class ChatHeaderTapRouteTests: XCTestCase {
    private let legacy = [
        "AddContactView: add → addContact, block → blockContact, unarchive → unarchive",
        "ShareInfoView: share → shareSelfContact(nil) then dismissPeerStatusOptions",
        "ChatReportView: report → reportBotInvitationSpam when the peer status has a bot inviter, else blockContact; block bot → blockContact; unarchive → unarchive; the status line's Telegram Premium link → Premium boarding",
        "ChatSetBotPhotoView: the button → openSetPeerAvatar",
        "ChatTranslateHeader: a click on the panel → toggleTranslate; the options button → the translation settings menu, nothing without a translate state",
        "ChatRequestChat: a click → alert with the request text (when the panel has a window), then openPendingRequests",
        "ChatBotManager: a click on the panel → the bot's manage URL in app (nothing without one); Stop/Start → toggleChatManagingBotIsPaused; settings → Manage / Revoke menu; nothing without bot data",
        "ChatRemovePaidMessage: Remove Fee → paid revenue progress then confirmation; scope is the account and target the peer, or scope the peer and target the monoforum user",
        "ChatPendingRequests: a click → openPendingRequests; the cross → dismissPendingRequests with the shown peers",
        "ChatAdHeaderView: a click → the ad link (only with an ad attribute); what's this → message menu; the cross → turn ads off for Premium with an opaque id, else Premium boarding (no_ads)",
        "ChatSponsoredView: the cross → remove the promo title and the initial action; a click → the proxy alert, or the PSA alert when it has a Learn More link",
    ]

    private let unrelated: [LoomChatHeaderAction] = [.call, .openTitle, .joinGroupCall]

    func testAddContact() {
        XCTAssertEqual(ChatHeaderPanelActions.addContact(.addContact), [.addContact], legacy[0])
        XCTAssertEqual(ChatHeaderPanelActions.addContact(.blockContact), [.blockContact], legacy[0])
        XCTAssertEqual(ChatHeaderPanelActions.addContact(.unarchive), [.unarchive], legacy[0])
        for id in unrelated {
            XCTAssertEqual(ChatHeaderPanelActions.addContact(id), [], legacy[0])
        }
    }

    func testShareInfo() {
        XCTAssertEqual(ChatHeaderPanelActions.shareInfo(.shareContact), [.shareSelfContact, .dismissPeerStatus], legacy[1])
        for id in unrelated {
            XCTAssertEqual(ChatHeaderPanelActions.shareInfo(id), [], legacy[1])
        }
    }

    func testReport() {
        XCTAssertEqual(ChatHeaderPanelActions.report(.reportSpam, botInviter: true), [.reportBotInvitationSpam], legacy[2])
        XCTAssertEqual(ChatHeaderPanelActions.report(.reportSpam, botInviter: false), [.blockContact], legacy[2])
        for inviter in [true, false] {
            XCTAssertEqual(ChatHeaderPanelActions.report(.blockContact, botInviter: inviter), [.blockContact], legacy[2])
            XCTAssertEqual(ChatHeaderPanelActions.report(.unarchive, botInviter: inviter), [.unarchive], legacy[2])
            XCTAssertEqual(ChatHeaderPanelActions.report(.profilePremium, botInviter: inviter), [.premiumBoarding], legacy[2])
            for id in unrelated {
                XCTAssertEqual(ChatHeaderPanelActions.report(id, botInviter: inviter), [], legacy[2])
            }
        }
    }

    func testSetBotPhoto() {
        XCTAssertEqual(ChatHeaderPanelActions.setBotPhoto(.setBotPhoto), [.setPeerAvatar], legacy[3])
        for id in unrelated {
            XCTAssertEqual(ChatHeaderPanelActions.setBotPhoto(id), [], legacy[3])
        }
    }

    func testTranslate() {
        XCTAssertEqual(ChatHeaderPanelActions.translate(.toggleTranslation, hasState: true), [.toggleTranslate], legacy[4])
        XCTAssertEqual(ChatHeaderPanelActions.translate(.toggleTranslation, hasState: false), [.toggleTranslate], legacy[4])
        XCTAssertEqual(ChatHeaderPanelActions.translate(.translationMenu, hasState: true), [.translateMenu], legacy[4])
        XCTAssertEqual(ChatHeaderPanelActions.translate(.translationMenu, hasState: false), [], legacy[4])
        for id in unrelated {
            XCTAssertEqual(ChatHeaderPanelActions.translate(id, hasState: true), [], legacy[4])
        }
    }

    func testTranslateSlideDirection() {
        let on = ChatTranslateLoomView.slide(translated: true, height: 36)
        XCTAssertEqual(on.removeTo, 36, "Translating: the old line leaves downward (performSubviewPosRemoval to y + height)")
        XCTAssertEqual(on.appearFrom, -36, "Translating: the new line comes from above")
        let off = ChatTranslateLoomView.slide(translated: false, height: 40)
        XCTAssertEqual(off.removeTo, -40, "Showing the original: the old line leaves upward")
        XCTAssertEqual(off.appearFrom, 40, "Showing the original: the new line comes from below")
    }

    func testRequestChat() {
        XCTAssertEqual(ChatHeaderPanelActions.requestChat(.requestChat, alert: "Info"), [.requestInfo(alert: "Info"), .openPendingRequests], legacy[5])
        XCTAssertEqual(ChatHeaderPanelActions.requestChat(.requestChat, alert: nil), [.openPendingRequests], legacy[5])
        for id in unrelated + [.dismissPendingRequests] {
            XCTAssertEqual(ChatHeaderPanelActions.requestChat(id, alert: "Info"), [], legacy[5])
        }
    }

    func testBotManager() {
        XCTAssertEqual(ChatHeaderPanelActions.botManager(.manageBot, hasBot: true, manageUrl: "https://t.me/bot"), [.manageBot(url: "https://t.me/bot")], legacy[6])
        XCTAssertEqual(ChatHeaderPanelActions.botManager(.manageBot, hasBot: true, manageUrl: nil), [], legacy[6])
        XCTAssertEqual(ChatHeaderPanelActions.botManager(.toggleBotPaused, hasBot: true, manageUrl: nil), [.toggleBotPaused], legacy[6])
        XCTAssertEqual(ChatHeaderPanelActions.botManager(.botSettingsMenu, hasBot: true, manageUrl: nil), [.botSettingsMenu], legacy[6])
        XCTAssertEqual(ChatHeaderPanelActions.botManager(.botManagerAvatar, hasBot: true, manageUrl: "https://t.me/bot"), [], legacy[6])
        let actions: [LoomChatHeaderAction] = [.manageBot, .toggleBotPaused, .botSettingsMenu, .botManagerAvatar]
        for id in actions {
            XCTAssertEqual(ChatHeaderPanelActions.botManager(id, hasBot: false, manageUrl: "https://t.me/bot"), [], legacy[6])
        }
    }

    func testRemovePaid() {
        let peer = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7))
        let user = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(9))
        XCTAssertEqual(ChatHeaderPanelActions.removePaid(.removeFee, peer: peer, monoforum: nil, title: "Ann"), [.removeFee(peer: peer, monoforum: nil, title: "Ann")], legacy[7])
        XCTAssertEqual(ChatHeaderPanelActions.removePaid(.removeFee, peer: peer, monoforum: user, title: "Bob"), [.removeFee(peer: peer, monoforum: user, title: "Bob")], legacy[7])
        XCTAssertEqual(ChatHeaderPanelActions.removePaid(.removeFee, peer: nil, monoforum: user, title: "Bob"), [], legacy[7])
        for id in unrelated {
            XCTAssertEqual(ChatHeaderPanelActions.removePaid(id, peer: peer, monoforum: nil, title: "Ann"), [], legacy[7])
        }
    }

    func testPendingRequests() {
        let peers = [7, 8, 9].map { PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value($0)) }
        XCTAssertEqual(ChatHeaderPanelActions.pendingRequests(.openPendingRequests, peers: peers), [.openPendingRequests], legacy[8])
        XCTAssertEqual(ChatHeaderPanelActions.pendingRequests(.dismissPendingRequests, peers: peers), [.dismissPendingRequests(peers)], legacy[8])
        for id in unrelated {
            XCTAssertEqual(ChatHeaderPanelActions.pendingRequests(id, peers: peers), [], legacy[8])
        }
    }

    func testBotAd() {
        XCTAssertEqual(ChatBotAdTap.route(.openBotAd, hasLink: true, isPremium: false, hasOpaqueId: true), .open, legacy[9])
        XCTAssertNil(ChatBotAdTap.route(.openBotAd, hasLink: false, isPremium: false, hasOpaqueId: true), legacy[9])
        XCTAssertEqual(ChatBotAdTap.route(.botAdMenu, hasLink: false, isPremium: false, hasOpaqueId: false), .menu, legacy[9])
        XCTAssertEqual(ChatBotAdTap.route(.dismissBotAd, hasLink: true, isPremium: true, hasOpaqueId: true), .disableAds, legacy[9])
        XCTAssertEqual(ChatBotAdTap.route(.dismissBotAd, hasLink: true, isPremium: true, hasOpaqueId: false), .premium, legacy[9])
        XCTAssertEqual(ChatBotAdTap.route(.dismissBotAd, hasLink: true, isPremium: false, hasOpaqueId: true), .premium, legacy[9])
        for id in unrelated {
            XCTAssertNil(ChatBotAdTap.route(id, hasLink: true, isPremium: true, hasOpaqueId: true), legacy[9])
        }
    }

    func testPromo() {
        XCTAssertEqual(ChatPromoTap.route(.dismissPromo, kind: nil), .dismiss, legacy[10])
        XCTAssertEqual(ChatPromoTap.route(.dismissPromo, kind: .proxy), .dismiss, legacy[10])
        XCTAssertEqual(ChatPromoTap.route(.openPromo, kind: .proxy), .proxyAlert, legacy[10])
        XCTAssertNil(ChatPromoTap.route(.openPromo, kind: nil), legacy[10])
        for id in unrelated {
            XCTAssertNil(ChatPromoTap.route(id, kind: .proxy), legacy[10])
        }
    }
}
