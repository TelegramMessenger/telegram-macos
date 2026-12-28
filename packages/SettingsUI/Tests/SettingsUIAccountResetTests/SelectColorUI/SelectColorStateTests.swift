import LoomCore
import TelegramCore
import TelegramTheme
import XCTest
@testable import SettingsUI

final class SelectColorStateTests: XCTestCase {
    private func state(nameColor: PeerNameColor? = .red, status: PeerEmojiStatus? = nil, icon: Int64 = 7, profile: PeerNameColor? = nil, profileIcon: Int64? = nil) -> SelectColorState {
        UITestBootstrap.install()
        let peer = TelegramUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42)), accessHash: nil, firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: status, usernames: [], storiesHidden: nil, nameColor: nameColor.map { .preset($0) }, backgroundEmojiId: icon, profileColor: profile, profileBackgroundEmojiId: profileIcon, subscriberCount: nil, verificationIconFileId: nil)
        return SelectColorState(peer: .user(peer), selected: peer.nameColor, selected_profile: peer.profileColor.map(PeerColor.preset), backgroundEmojiId: icon, backgroundEmojiId_profile: profileIcon, emojiStatus: status, theme: theme)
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
        func gift(owner: EnginePeer.Id) -> StarGift.UniqueGift {
            StarGift.UniqueGift(id: 9, giftId: 1, title: "Desk Calendar", number: 9, slug: "DeskCalendar-9",
                                owner: .peerId(owner), attributes: [], availability: .init(issued: 1, total: 1000),
                                giftAddress: nil, resellAmounts: nil, resellForTonOnly: false, releasedBy: nil,
                                valueAmount: nil, valueCurrency: nil, valueUsdAmount: nil, flags: [],
                                themePeerId: nil, peerColor: nil, hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil)
        }
        var picked = state()
        let me = picked.peer.id
        picked.emojiStatus = PeerEmojiStatus(content: .starGift(id: 9, fileId: 5, title: "Desk Calendar", slug: "DeskCalendar-9", patternFileId: 6, innerColor: 0, outerColor: 0, patternColor: 0, textColor: 0), expirationDate: nil)
        picked.emojiStatusGift = gift(owner: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(43)))
        XCTAssertNil(picked.selected_Gift)
        XCTAssertEqual(picked.giftScope(by: me, profile: picked), "profile")
        XCTAssertEqual(picked.emojiStatusGift?.id, 9)
        var both = picked
        both.selected_Gift = both.emojiStatusGift
        XCTAssertEqual(both.giftScope(by: me, profile: both), "name")
        picked.purchased(9, as: gift(owner: me))
        XCTAssertEqual(picked.giftScope(by: me, profile: picked), "")
        XCTAssertEqual(picked.emojiStatusGift?.owner, .peerId(me))
        both.purchased(9, as: gift(owner: me))
        XCTAssertEqual(both.giftScope(by: me, profile: both), "")
        XCTAssertEqual(both.selected_Gift?.owner, .peerId(me))
        XCTAssertEqual(both.emojiStatusGift?.owner, .peerId(me))
    }

    func testApplyLaysOnlyWhatWasChosenHereOverWhatIsThereNow() throws {
        var page = state(profile: .red, profileIcon: 1)
        let now = state(nameColor: .orange, icon: 8, profile: .violet, profileIcon: 2).peer

        let fresh = try XCTUnwrap(page.colors(over: now, profile: page))
        XCTAssertEqual(fresh.name, .preset(.orange))
        XCTAssertEqual(fresh.nameIcon, 8)
        XCTAssertEqual(fresh.profile, .violet)
        XCTAssertEqual(fresh.profileIcon, 2)

        (page.selected, page.backgroundEmojiId_profile) = (.preset(.green), nil)
        let merged = try XCTUnwrap(page.colors(over: now, profile: page))
        XCTAssertEqual(merged.name, .preset(.green))
        XCTAssertEqual(merged.nameIcon, 8)
        XCTAssertEqual(merged.profile, .violet)
        XCTAssertNil(merged.profileIcon)
    }
}
