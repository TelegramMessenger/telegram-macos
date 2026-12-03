import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import TGUIKit

public enum PeerInfoPhotoLoomLibrary {
    public static func make(context: any AccountContextProtocol, peerId: PeerId, thumbnail: Signal<URL, NoError>) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.implementSource("peerInfo.photoConfirmation") { _, call, update in
            guard let origin = call.origin as? NSView, let screen = LoomScreenController.owner(of: origin) else { return {} }
            let account = context.account
            let preview = combineLatest(getPeerView(peerId: peerId, postbox: account.postbox), thumbnail)
            let disposable = (preview |> deliverOnMainQueue).start(next: { [weak screen] peer, thumbnail in
                guard let screen else { return }
                guard let user = peer as? TelegramUser else {
                    screen.images = nil
                    update(.null)
                    return
                }
                let images: PhotoImages
                if let previous = screen.images as? PhotoImages, previous.user == user, previous.thumbnail == thumbnail {
                    images = previous
                } else {
                    images = PhotoImages(account: account, user: user, thumbnail: thumbnail)
                    screen.images = images
                }
                update(.record([
                    "name": .string(user.compactDisplayTitle),
                    "current": .string(images.current),
                    "proposed": .string(images.proposed),
                ]))
            })
            return { disposable.dispose() }
        }
        return libraries
    }
}

private final class PhotoImages: LoomImageSource {
    let user: TelegramUser
    let thumbnail: URL
    let current: String
    let proposed: String
    private let account: Account

    init(account: Account, user: TelegramUser, thumbnail: URL) {
        self.account = account
        self.user = user
        self.thumbnail = thumbnail
        let id = UUID().uuidString
        self.current = "contactPhoto:current:\(id)"
        self.proposed = "contactPhoto:proposed:\(id)"
    }

    func handles(_ name: String) -> Bool {
        name == current || name == proposed
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name == proposed {
            let disposable = (isolatedImageSignal(thumbnail) |> deliverOnMainQueue).start(next: { image in
                update(image?._cgImage, false)
            })
            return LoomImageRequest { disposable.dispose() }
        }
        guard name == current else { return nil }
        let disposable = (avatar(size: size, scale: scale) |> deliverOnImageDisplayQueue).start(next: { image, animated in
            update(image, animated)
        })
        return LoomImageRequest { disposable.dispose() }
    }

    private func avatar(size: CGSize, scale: CGFloat) -> Signal<(CGImage?, Bool), NoError> {
        if user.firstName == nil && user.lastName == nil {
            let icon = theme.icons.deletedAccount
            let colors = theme.colors.peerColors(Int(user.id.id._internalGetInt64Value() % 7))
            let iconSize = icon.backingSize.aspectFitted(NSMakeSize(min(50, size.width - 20), min(50, size.height - 20)))
            return generateEmptyPhoto(size, type: .icon(colors: colors, icon: icon, iconSize: iconSize, cornerRadius: nil), bubble: user.isMonoForum)
                |> map { ($0, false) }
        }
        let photo: PeerPhoto = .peer(user, user.smallProfileImage, user.namePeerColor, TelegramUtilsHooks.shared.peerLetters(user), nil, nil)
        return peerAvatarImage(account: account, photo: photo, displayDimensions: size, scale: scale, font: .avatar(20), disableForum: !user.isForumOrMonoForum)
    }
}
