import XCTest
import Postbox
import TelegramCore
import InlineStickerLayer
import LoomCore; import LoomUI; import PlatformServices; import LoomSignalBridge; import FoundationUtils; import Colors
import TelegramTheme
import ThemeSettings
import ColorPalette
@testable import ChatUI

final class ChatAuthorVerificationTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func user(id: Int64 = 2, icon: Int64? = 42) -> TelegramUser {
        return TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), accessHash: nil, firstName: "Verified sender", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: icon)
    }

    private func channel(id: Int64 = 3) -> TelegramChannel {
        return TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id)), accessHash: nil, title: "Verified channel", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: 43, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    func testUsersAndPostingChannelsUseTheirOwnVerification() {
        let chat = channel(id: 4)
        XCTAssertEqual(ChatAuthorVerification.peer(author: user(), chatId: chat.id, displaysAuthor: true)?.verificationIconFileId, 42)
        XCTAssertEqual(ChatAuthorVerification.peer(author: channel(), chatId: chat.id, displaysAuthor: true)?.verificationIconFileId, 43)
    }

    func testChatItselfAndAnonymousAdminNeverRepeatHeaderVerification() {
        let chat = channel()
        XCTAssertNil(ChatAuthorVerification.peer(author: chat, chatId: chat.id, displaysAuthor: true))
    }

    func testMissingAuthorNameOrIconReservesNoSpace() {
        XCTAssertNil(ChatAuthorVerification.peer(author: user(icon: nil), chatId: channel().id, displaysAuthor: true))
        XCTAssertNil(ChatAuthorVerification.peer(author: user(), chatId: channel().id, displaysAuthor: false))
        XCTAssertNil(ChatAuthorVerification.peer(author: nil, chatId: channel().id, displaysAuthor: true))
        XCTAssertEqual(ChatAuthorVerification.inset(for: nil), 0)
    }

    func testIconInsetMatchesControlWidthPlusSpacing() throws {
        let author = user()
        let size = try XCTUnwrap(PremiumStatusControl.controlSize(author, false, left: true))
        XCTAssertEqual(ChatAuthorVerification.inset(for: author), size.width + 4)
    }

    func testIncomingOutgoingAndListBadgesUseTheirOwnAccent() {
        for palette in [dayClassicPalette, nightAccentPalette] {
            let presentation = generateTheme(palette: palette, cloudTheme: nil, bubbled: true, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false)
            XCTAssertEqual(ChatAuthorVerification.color(incoming: true, bubbled: true, presentation: presentation), palette.linkBubble_incoming)
            XCTAssertEqual(ChatAuthorVerification.color(incoming: false, bubbled: true, presentation: presentation), palette.linkBubble_outgoing)
            XCTAssertEqual(ChatAuthorVerification.color(incoming: true, bubbled: false, presentation: presentation), palette.accent)
            XCTAssertEqual(ChatAuthorVerification.color(incoming: false, bubbled: false, presentation: presentation), palette.accent)
        }
    }
}
