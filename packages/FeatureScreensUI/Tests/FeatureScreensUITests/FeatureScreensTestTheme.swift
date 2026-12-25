import Foundation
#if os(macOS)
import AppKit
#endif
import ColorPalette
import Colors
import LoomCore
import LoomSignalBridge
import LoomUI
import PlatformServices
import Postbox
import TelegramCore
import TelegramTheme
import ThemeSettings

enum FeatureScreensTestTheme {
    private static let installed: Void = {
        #if os(macOS)
        NSApplication.shared.setActivationPolicy(.accessory)
        #endif
        let image = LoomImage(testPixels(24), size: CGSize(width: 24, height: 24))
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { _ in image }, icons: { generateIcons(from: $0, bubbled: $1) },
            setDefaultTheme: { _ in }, liteMode: { .standart }, darkAppearance: { theme }
        ))
        telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false), window: nil, animated: false)
    }()

    static func install() { Hosts.prepare(); installed }
}

func testPixels(_ side: Int) -> LoomPixelImage {
    let pixels = PlatformPixels(premultipliedRGBA: Data((0 ..< side * side).flatMap { _ in [0, 0, 0, 255] as [UInt8] }))
    return PlatformImage(width: side, height: side, pixels: pixels)!.cgImage!
}

func testPeerId(_ ns: PeerId.Namespace, _ raw: Int64) -> PeerId { PeerId(namespace: ns, id: ._internalFromInt64Value(raw)) }

func testUser(_ raw: Int64, first: String? = "User", last: String? = nil, phone: String? = nil, botFlags: BotUserInfoFlags? = nil) -> TelegramUser {
    TelegramUser(id: testPeerId(Namespaces.Peer.CloudUser, raw), accessHash: nil, firstName: first, lastName: last, username: nil, phone: phone, photo: [], botInfo: botFlags.map { BotUserInfo(flags: $0, inlinePlaceholder: nil) }, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
}

func testChannel(_ raw: Int64, title: String = "Channel", broadcast: Bool = true, username: String? = nil, flags: TelegramChannelFlags = [], groupFlags: TelegramChannelGroupFlags = [], admin: Bool = false, banned: TelegramChatBannedRightsFlags = []) -> TelegramChannel {
    TelegramChannel(id: testPeerId(Namespaces.Peer.CloudChannel, raw), accessHash: nil, title: title, username: username, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: broadcast ? .broadcast(.init(flags: [])) : .group(.init(flags: groupFlags)), flags: flags, restrictionInfo: nil, adminRights: admin ? TelegramChatAdminRights(rights: [.canPostMessages]) : nil, bannedRights: banned.isEmpty ? nil : TelegramChatBannedRights(flags: banned, untilDate: .max), defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
}
