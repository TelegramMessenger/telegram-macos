import AppKit
import ColorPalette
import LoomAppKit; import FoundationUtils; import Colors
import Postbox
import TelegramCore
import TelegramTheme
import ThemeSettings

enum FeatureScreensTestTheme {
    private static let installed: Void = {
        _ = NSApplication.shared; NSApp.setActivationPolicy(.accessory)
        let image = NSImage(size: NSSize(width: 24, height: 24), flipped: false) { rect in PlatformColor.black.nsColor.setFill(); rect.fill(); return true }
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { _ in LoomImage(image) }, icons: { generateIcons(from: $0, bubbled: $1) },
            setDefaultTheme: { _ in }, liteMode: { .standart }, darkAppearance: { theme }
        ))
        telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false), window: nil, animated: false)
    }()

    static func install() { _ = installed }
}

func testPeerId(_ ns: PeerId.Namespace, _ raw: Int64) -> PeerId { PeerId(namespace: ns, id: ._internalFromInt64Value(raw)) }

func testUser(_ raw: Int64, first: String? = "User", last: String? = nil, phone: String? = nil, botFlags: BotUserInfoFlags? = nil) -> TelegramUser {
    TelegramUser(id: testPeerId(Namespaces.Peer.CloudUser, raw), accessHash: nil, firstName: first, lastName: last, username: nil, phone: phone, photo: [], botInfo: botFlags.map { BotUserInfo(flags: $0, inlinePlaceholder: nil) }, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
}

func testChannel(_ raw: Int64, title: String = "Channel", broadcast: Bool = true, username: String? = nil, flags: TelegramChannelFlags = [], groupFlags: TelegramChannelGroupFlags = [], admin: Bool = false, banned: TelegramChatBannedRightsFlags = []) -> TelegramChannel {
    TelegramChannel(id: testPeerId(Namespaces.Peer.CloudChannel, raw), accessHash: nil, title: title, username: username, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: broadcast ? .broadcast(.init(flags: [])) : .group(.init(flags: groupFlags)), flags: flags, restrictionInfo: nil, adminRights: admin ? TelegramChatAdminRights(rights: [.canPostMessages]) : nil, bannedRights: banned.isEmpty ? nil : TelegramChatBannedRights(flags: banned, untilDate: .max), defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
}
