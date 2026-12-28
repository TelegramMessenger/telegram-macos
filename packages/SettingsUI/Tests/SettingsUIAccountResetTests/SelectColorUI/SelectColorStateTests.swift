import LoomCore
import Postbox
import TelegramCore
import TelegramTheme
import XCTest
@testable import SettingsUI

final class SelectColorStateTests: XCTestCase {
    private func state(nameColor: PeerNameColor? = .red, status: PeerEmojiStatus? = nil) -> SelectColorState {
        UITestBootstrap.install()
        let peer = TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42)), accessHash: nil, firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: status, usernames: [], storiesHidden: nil, nameColor: nameColor.map { .preset($0) }, backgroundEmojiId: 7, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let source = SelectColorSource.account(peer)
        return SelectColorState(peer: .user(peer), selected: source.nameColor(.name), selected_profile: source.nameColor(.profile), backgroundEmojiId: 7, emojiStatus: status, theme: theme)
    }

    private func selecting(_ changes: [String: Value], in state: SelectColorState) -> SelectColorState {
        guard case var .record(next) = state.selection else { return state }
        for (key, value) in changes { next[key] = value }
        var result = state
        result.select(next, from: [])
        return result
    }

    func testTheEchoedSelectionSelectsWhatItDescribes() {
        let start = state(status: PeerEmojiStatus(content: .emoji(fileId: 5), expirationDate: 9))
        XCTAssertEqual(selecting([:], in: start), start)
        guard case let .record(saved) = SelectColorState.saved(of: start.peer._asPeer()), case let .record(selection) = start.selection else { return XCTFail("no records") }
        for key in ["nameColor", "nameIcon", "profileColor", "profileIcon", "status"] { XCTAssertEqual(saved[key], selection[key], key) }
        XCTAssertEqual(selection["status"], "emoji:5:9")
    }

    func testPresetsIconsAndThePeersOwnStatusResolveFromTheirIds() {
        let start = state(status: PeerEmojiStatus(content: .emoji(fileId: 5), expirationDate: nil))
        let picked = selecting(["nameColor": "3", "nameIcon": "", "profileColor": "255", "profileIcon": "11", "status": ""], in: start)
        XCTAssertEqual(picked.selected, .preset(PeerNameColor(rawValue: 3)))
        XCTAssertNil(picked.backgroundEmojiId)
        XCTAssertEqual(picked.selected_profile, .preset(.other(255)))
        XCTAssertEqual(picked.backgroundEmojiId_profile, 11)
        XCTAssertNil(picked.emojiStatus)
        XCTAssertEqual(selecting(["nameColor": .string(SelectColorState.colorKey(start.peer.nameColor)), "status": "emoji:5"], in: picked).selected, start.selected)
        XCTAssertEqual(selecting(["status": "emoji:5"], in: picked).emojiStatus, start.emojiStatus)
    }

    func testAGiftThatIsNotShownIsNeverWorn() {
        let picked = selecting(["nameColor": "collectible:9", "nameGift": "9", "status": "gift:9", "statusGift": "9"], in: state())
        XCTAssertNil(picked.selected_Gift)
        XCTAssertNil(picked.emojiStatusGift)
        XCTAssertNil(picked.emojiStatus)
    }

    func testAPickedStatusGiftIsOfferedUntilItIsBought() {
        func gift(owner: PeerId) -> StarGift.UniqueGift {
            StarGift.UniqueGift(id: 9, giftId: 1, title: "Desk Calendar", number: 9, slug: "DeskCalendar-9",
                                owner: .peerId(owner), attributes: [], availability: .init(issued: 1, total: 1000),
                                giftAddress: nil, resellAmounts: nil, resellForTonOnly: false, releasedBy: nil,
                                valueAmount: nil, valueCurrency: nil, valueUsdAmount: nil, flags: [],
                                themePeerId: nil, peerColor: nil, hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil)
        }
        var picked = state()
        let me = picked.peer.id
        picked.emojiStatus = PeerEmojiStatus(content: .starGift(id: 9, fileId: 5, title: "Desk Calendar", slug: "DeskCalendar-9", patternFileId: 6, innerColor: 0, outerColor: 0, patternColor: 0, textColor: 0), expirationDate: nil)
        picked.emojiStatusGift = gift(owner: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(43)))
        XCTAssertNil(picked.unownedNameGift(by: me))
        XCTAssertEqual(picked.unownedStatusGift(by: me)?.id, 9)
        var both = picked
        both.selected_Gift = both.emojiStatusGift
        picked.purchased(9, as: gift(owner: me))
        XCTAssertNil(picked.unownedStatusGift(by: me))
        XCTAssertNil(picked.unownedNameGift(by: me))
        both.purchased(9, as: gift(owner: me))
        XCTAssertNil(both.unownedStatusGift(by: me))
        XCTAssertNil(both.unownedNameGift(by: me))
    }

    private func user(name: PeerNameColor, icon: Int64, profile: PeerNameColor, profileIcon: Int64) -> EnginePeer {
        .user(TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42)), accessHash: nil, firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: .preset(name), backgroundEmojiId: icon, profileColor: profile, profileBackgroundEmojiId: profileIcon, subscriberCount: nil, verificationIconFileId: nil))
    }

    func testApplyLaysOnlyWhatWasChosenHereOverWhatIsThereNow() {
        var page = state()
        page.peer = user(name: .red, icon: 7, profile: .red, profileIcon: 1)
        (page.selected_profile, page.backgroundEmojiId_profile) = (SelectColorState.profileColor(of: page.peer), 1)
        let now = user(name: .orange, icon: 8, profile: .violet, profileIcon: 2)

        XCTAssertEqual(page.nameColor(over: now).color, .preset(.orange))
        XCTAssertEqual(page.nameColor(over: now).emojiId, 8)
        XCTAssertEqual(page.profileColor(over: now).color, .violet)
        XCTAssertEqual(page.profileColor(over: now).emojiId, 2)

        (page.selected, page.backgroundEmojiId_profile) = (.preset(.green), nil)
        XCTAssertEqual(page.nameColor(over: now).color, .preset(.green))
        XCTAssertEqual(page.nameColor(over: now).emojiId, 8)
        XCTAssertEqual(page.profileColor(over: now).color, .violet)
        XCTAssertNil(page.profileColor(over: now).emojiId)
    }
}
