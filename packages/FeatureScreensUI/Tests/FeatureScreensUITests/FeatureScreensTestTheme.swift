import Foundation
import UITestSupport
#if os(macOS)
import AppKit
#endif
import LoomCore
import LoomSignalBridge
import LoomUI
import PlatformServices
import TelegramCore

enum FeatureScreensTestTheme {
    private static let installed: Void = {
        #if os(macOS)
        NSApplication.shared.setActivationPolicy(.accessory)
        #endif
        TestTheme.once
    }()

    static func install() { Hosts.prepare(); installed }
}

func testPixels(_ side: Int) -> LoomPixelImage {
    let pixels = PlatformPixels(premultipliedRGBA: Data((0 ..< side * side).flatMap { _ in [0, 0, 0, 255] as [UInt8] }))
    return PlatformImage(width: side, height: side, pixels: pixels)!.cgImage!
}

func testPeerId(_ ns: EnginePeer.Id.Namespace, _ raw: Int64) -> EnginePeer.Id { EnginePeer.Id(namespace: ns, id: ._internalFromInt64Value(raw)) }

func words(_ values: Int32...) -> Data { Data(values.flatMap { value in (0 ..< 4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }) }

func testUser(_ raw: Int64, accessHash: TelegramPeerAccessHash? = nil, first: String? = "User", last: String? = nil, phone: String? = nil, botFlags: BotUserInfoFlags? = nil, flags: UserInfoFlags = []) -> TelegramUser {
    TelegramUser(id: testPeerId(Namespaces.Peer.CloudUser, raw), accessHash: accessHash, firstName: first, lastName: last, username: nil, phone: phone, photo: [], botInfo: botFlags.map { BotUserInfo(flags: $0, inlinePlaceholder: nil) }, restrictionInfo: nil, flags: flags, emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
}

func testChannel(_ raw: Int64, accessHash: TelegramPeerAccessHash? = nil, title: String = "Channel", broadcast: Bool = true, username: String? = nil, flags: TelegramChannelFlags = [], groupFlags: TelegramChannelGroupFlags = [], admin: Bool = false, banned: TelegramChatBannedRightsFlags = [], price: Int64? = nil) -> TelegramChannel {
    TelegramChannel(id: testPeerId(Namespaces.Peer.CloudChannel, raw), accessHash: accessHash, title: title, username: username, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: broadcast ? .broadcast(.init(flags: [])) : .group(.init(flags: groupFlags)), flags: flags, restrictionInfo: nil, adminRights: admin ? TelegramChatAdminRights(rights: [.canPostMessages]) : nil, bannedRights: banned.isEmpty ? nil : TelegramChatBannedRights(flags: banned, untilDate: .max), defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: price.map { StarsAmount(value: $0, nanos: 0) }, linkedMonoforumId: nil)
}
