import InAppSettings
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import TelegramEngineBackend
@testable import TelegramScreenBackend
import TelegramUtils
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

    func testRecordsNamePicturesLikeTheScreens() {
        let file = TelegramMediaFile(fileId: MediaId(namespace: 0, id: 7), partialReference: nil, resource: LocalFileMediaResource(fileId: 7), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "", size: nil, attributes: [], alternativeRepresentations: [])
        XCTAssertEqual([group.avatarName, file.stickerName], [LoomPeerAvatars.name(group), LoomStickerFiles.name(file)])
    }

    func testOnlySavedMessagesAndRepliesGetALookOfTheirOwn() {
        XCTAssertEqual(TelegramPeerAvatars.savedLookName(me, accountPeerId: me), "peerLook:saved")
        XCTAssertEqual(TelegramPeerAvatars.savedLookName(repliesPeerId, accountPeerId: me), "peerLook:replies")
        XCTAssertEqual(TelegramPeerAvatars.savedLookName(user(5, "Ann").id, accountPeerId: me), LoomPeerAvatars.name(user(5, "Ann").id))
    }
}
