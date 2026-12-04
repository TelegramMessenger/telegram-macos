import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

public enum WebbotEmojiSetLoomLibrary {
    public static func make(context: any AccountContextProtocol, bot: EnginePeer, file: TelegramMediaFile) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.webApp])
        let emoji = emojiName(file)
        libraries.implementSource("webApp.emojiStatusPreview") { _, call, update in
            let peer = context.myPeer
            if let peer, let origin = call.origin as? NSView, let screen = LoomScreenController.owner(of: origin) {
                screen.images = EmojiStatusAvatar(account: context.account, peer: peer, fallback: screen.images)
            }
            update(.record([
                "bot": .string(bot._asPeer().displayTitle),
                "emoji": .string(emoji),
                "name": peer.map { .string($0.displayTitle) } ?? .null,
                "avatar": peer == nil ? .null : .string(EmojiStatusAvatar.name),
            ]))
            return {}
        }
        return libraries
    }

    public static func buttonTheme() -> ModalViewController.Theme {
        .init(listBackground: theme.colors.background)
    }

    private static func emojiName(_ file: TelegramMediaFile) -> String {
        "emoji:\(file.fileId.id)"
    }
}

private final class EmojiStatusAvatar: LoomImageSource {
    static let name = "emojiStatusPreview:avatar"
    private let account: Account
    private let peer: Peer
    private let fallback: LoomImageSource?

    init(account: Account, peer: Peer, fallback: LoomImageSource?) {
        self.account = account
        self.peer = peer
        self.fallback = (fallback as? EmojiStatusAvatar)?.fallback ?? fallback
    }

    func handles(_ name: String) -> Bool {
        name == Self.name || fallback?.handles(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name == Self.name else { return fallback?.loadImage(name, size: size, scale: scale, update: update) }
        let photo: PeerPhoto = .peer(peer, peer.smallProfileImage, peer.namePeerColor, TelegramUtilsHooks.shared.peerLetters(peer), nil, nil)
        let signal = peerAvatarImage(account: account, photo: photo, displayDimensions: size, scale: scale, font: .avatar(10), disableForum: true)
        let disposable = (signal |> deliverOnImageDisplayQueue).start(next: { image, animated in
            update(image, animated)
        })
        return LoomImageRequest { disposable.dispose() }
    }
}
