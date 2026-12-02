import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

enum WebAppEmojiStatusPermissionLoomLibrary {
    private final class Feed {
        var emojis: [String] = []
    }

    static func make(context: any AccountContextProtocol, bot: EnginePeer, account: EnginePeer) -> LoomScreenConfiguration {
        let libraries = LoomLibraries([LoomTelegramLibraries.webApp])
        let avatars = LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, placeholderFont: { _ in .avatar(10) })
        avatars.update([account._asPeer()])
        libraries.implementSource("webApp.emojiStatusPermission") { _, _, update in
            let feed = Feed()
            let publish: () -> Void = {
                update(record(bot: bot, account: account, emojis: feed.emojis))
            }
            publish()
            let disposable = DisposableSet()
            disposable.add((appearanceSignal |> deliverOnMainQueue).start(next: { _ in
                publish()
            }))
            disposable.add((context.engine.stickers.loadedStickerPack(reference: .iconStatusEmoji, forceActualized: false) |> map { value -> [String] in
                switch value {
                case let .result(_, items, installed: _):
                    return items.map { "emoji:\($0.file._parse().fileId.id)" }
                default:
                    return []
                }
            } |> deliverOnMainQueue).start(next: { emojis in
                feed.emojis = emojis
                publish()
            }))
            return {
                disposable.dispose()
            }
        }
        let monochrome = theme.colors.parent.isMonochrome
        return LoomScreenConfiguration(
            libraries: libraries,
            images: avatars,
            meta: [
                "width": .double(Double(width())),
                "border": .bool(monochrome),
                "modalBackground": .string(backgroundToken(monochrome: monochrome)),
            ]
        )
    }

    private static func width() -> CGFloat {
        let ok = buttonTitleWidth(L.webapp.emojiStatusRequestedAllow) + 40
        let decline = max(buttonTitleWidth(L.webapp.emojiStatusRequestedDecline) + 40, ok - 80)
        return max(round(max(decline + ok + 10 + 40, 260)), 280)
    }

    private static func buttonTitleWidth(_ title: String) -> CGFloat {
        NSAttributedString.initialize(string: title, font: .medium(.text)).sizeFittingWidth(.greatestFiniteMagnitude).width
    }

    private static func backgroundToken(monochrome: Bool) -> String {
        monochrome ? (theme.colors.isDark ? "surface" : "card") : "background"
    }

    private static func record(bot: EnginePeer, account: EnginePeer, emojis: [String]) -> Value {
        let colors = theme.colors
        let grayText = hex(colors.darkGrayText)
        return .record([
            "ready": .bool(true),
            "bgColor": .string(backgroundToken(monochrome: colors.parent.isMonochrome)),
            "infoColor": .string(grayText),
            "secondColor": .string(grayText),
            "bot": .string(bot._asPeer().displayTitle),
            "name": .string(account._asPeer().displayTitle),
            "avatar": .string(LoomPeerAvatars.name(account.id)),
            "emojis": .list(emojis.map { .string($0) }),
        ])
    }

    private static func hex(_ color: NSColor) -> String {
        guard let rgb = color.usingColorSpace(.sRGB) else { return "text" }
        let channels = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent, rgb.alphaComponent].map { Int(($0 * 255).rounded()) }
        return String(format: "#%02X%02X%02X%02X", channels[0], channels[1], channels[2], channels[3])
    }
}
