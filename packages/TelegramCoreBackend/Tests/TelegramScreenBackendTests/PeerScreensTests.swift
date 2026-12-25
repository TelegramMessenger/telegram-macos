import ColorPalette
import InAppSettings
import InputDataUI
import Localization
import LoomCore
import LoomUI
import Postbox
import TelegramCore
@testable import TelegramScreenBackend
import TelegramTheme
import TelegramUtils
import ThemeSettings
import XCTest

final class PeerScreensTests: XCTestCase {
    private let me = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
    private let group = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(2))

    private func user(_ value: Int64, _ first: String, _ last: String? = nil) -> TelegramUser {
        TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(value)), accessHash: nil, firstName: first, lastName: last, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    func testAnswerOfThePickerKeepsOrderAndSkipsWhatIsNoPeer() {
        XCTAssertEqual(PeerPickerSession.peerIds(from: .list([.string("7"), .string("x"), .string(""), .string("\(group.toInt64())"), .string("7")])), [PeerId(7), group, PeerId(7)])
        XCTAssertEqual(PeerPickerSession.peerIds(from: .list([])), [])
        XCTAssertNil(PeerPickerSession.peerIds(from: .null))
        XCTAssertNil(PeerPickerSession.peerIds(from: .string("7")))
    }

    func testActivityLineTakesItsStringFromTheKindOfChat() throws {
        let ann = user(5, "Ann", "Lee")
        let direct = try XCTUnwrap(resolveChatActivity((ann.id, [(ann, .recordingVoice)]), includesCompactTitle: false))
        XCTAssertEqual(direct.text, translate(key: "Peer.Activity.User.RecordingAudio", []))
        XCTAssertEqual(direct.fallbackText, direct.text)
        let inGroup = try XCTUnwrap(resolveChatActivity((group, [(ann, .recordingVoice)]), includesCompactTitle: false))
        XCTAssertEqual(inGroup.text, translate(key: "Peer.Activity.Chat.RecordingAudio", [ann.compactDisplayTitle]))
        XCTAssertEqual(inGroup.fallbackText, direct.text)
        XCTAssertNil(resolveChatActivity((group, []), includesCompactTitle: true))
    }

    func testSendingAVideoMessageIsNotShownAsTyping() throws {
        let ann = user(5, "Ann", "Lee"), bo = user(6, "Bo")
        let direct = try XCTUnwrap(resolveChatActivity((ann.id, [(ann, .uploadingInstantVideo(progress: 1))]), includesCompactTitle: false))
        XCTAssertEqual(direct.text, translate(key: "Peer.Activity.User.SendingVideo", []))
        let inGroup = try XCTUnwrap(resolveChatActivity((group, [(ann, .uploadingInstantVideo(progress: 1))]), includesCompactTitle: false))
        XCTAssertEqual(inGroup.text, translate(key: "Peer.Activity.Chat.SendingVideo", [ann.compactDisplayTitle]))
        let several = try XCTUnwrap(resolveChatActivity((group, [(ann, .uploadingInstantVideo(progress: 1)), (bo, .uploadingInstantVideo(progress: 1))]), includesCompactTitle: false))
        XCTAssertEqual(several.text, translate(key: "Peer.Activity.Chat.Multi.SendingVideo1", [ann.displayTitle, 1]))
        XCTAssertEqual(several.animation, .uploading)
    }

    func testActivityLinePicksItsAnimation() throws {
        let ann = user(5, "Ann")
        let expected: [(PeerInputActivity, ChatActivityAnimation)] = [
            (.typingText, .text), (.playingGame, .text), (.recordingVoice, .recording), (.recordingInstantVideo, .recording),
            (.uploadingFile(progress: 1), .uploading), (.uploadingPhoto(progress: 1), .uploading), (.uploadingVideo(progress: 1), .uploading),
            (.uploadingInstantVideo(progress: 1), .uploading),
            (.choosingSticker, .choosingSticker), (.seeingEmojiInteraction(emoticon: "👍"), .choosingSticker),
        ]
        for (activity, animation) in expected {
            XCTAssertEqual(try XCTUnwrap(resolveChatActivity((group, [(ann, activity)]), includesCompactTitle: false)).animation, animation, "\(activity)")
        }
        XCTAssertEqual(try XCTUnwrap(resolveChatActivity((group, [(ann, .recordingVoice), (user(6, "Bo"), .typingText)]), includesCompactTitle: false)).animation, .text)
    }

    private func installTheme(_ palette: ColorPalette) throws {
        let pixel = LoomImage(try XCTUnwrap(LoomBitmap.image([255, 255, 255, 255], width: 1, height: 1, bytesPerRow: 4, space: LoomRasterSpace.sRGB)), size: CGSize(width: 1, height: 1))
        TelegramThemeHooks.install(TelegramThemeHooks(image: { _ in pixel }, icons: { generateIcons(from: $0, bubbled: $1) }, setDefaultTheme: { _ in }, liteMode: { .standart }, darkAppearance: { theme }))
        telegramUpdateTheme(generateTheme(palette: palette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false), window: nil, animated: false)
    }

    func testOnlySavedMessagesAndRepliesGetALookOfTheirOwn() throws {
        try installTheme(dayClassicPalette)
        let saved = TelegramPeerAvatars.savedLookName(me, accountPeerId: me)
        let replies = TelegramPeerAvatars.savedLookName(repliesPeerId, accountPeerId: me)
        XCTAssertTrue(saved.hasPrefix("peerLook:saved:"))
        XCTAssertTrue(replies.hasPrefix("peerLook:replies:"))
        XCTAssertEqual(saved.split(separator: ":").last, replies.split(separator: ":").last)
        XCTAssertEqual(TelegramPeerAvatars.savedLookName(user(5, "Ann").id, accountPeerId: me), LoomPeerAvatars.name(user(5, "Ann").id))
        try installTheme(nightAccentPalette)
        XCTAssertTrue(saved.hasSuffix("-0"))
        XCTAssertTrue(TelegramPeerAvatars.savedLookName(me, accountPeerId: me).hasSuffix("-1"))
    }
}
