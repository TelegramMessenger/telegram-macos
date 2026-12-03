import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramTheme
import TelegramContext
import TelegramMediaUtils
import ShortPeerRow
import SceneEffects
import LoomCore
import LoomUI
import InputDataUI

public enum StarSubscriptionHero {
    private static let sceneName = "starSubscription:scene"
    private static let avatarName = "starSubscription:avatar"
    private static let photoKey = "subscriptionPhoto"

    public static func media() -> LoomNativeControlFactory {
        { element, _ in
            guard element.kind == .media, element.style.image == sceneName else { return nil }
            return StarsSceneView.hiddenStar(size: element.frame.size)
        }
    }

    public static func state(subscription: Star_Subscription) -> [String: Value] {
        if subscription.native.photo != nil {
            return ["heroImage": .string(LoomMediaImages.name(photoKey)), "heroPhoto": .bool(true)]
        }
        return ["heroImage": .string(avatarName), "heroPhoto": .bool(false)]
    }

    public static func images(context: any AccountContextProtocol, subscription: Star_Subscription) -> LoomImageSource {
        let account = context.account
        let photos = LoomMediaImages()
        if let photo = subscription.native.photo {
            photos.update([photoKey: LoomMediaImages.Item(media: photo, dimensions: photo.dimensions?.size) { scale in
                Signal { subscriber in
                    let fetch = fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: .other, userContentType: .other, reference: .standalone(resource: photo.resource)).start()
                    let image = chatMessageWebFilePhoto(account: account, photo: photo, scale: scale).start(next: subscriber.putNext, completed: subscriber.putCompletion)
                    return ActionDisposable {
                        image.dispose()
                        fetch.dispose()
                    }
                }
            }])
        }
        let peer = subscription.peer._asPeer()
        let avatars = LoomPeerAvatars(account: account, fallback: nil, placeholderFont: { _ in .avatar(20) })
        avatars.update([peer])
        return Images(peerId: peer.id, avatars: avatars, photos: photos, fallback: (context as? LoomUIContextProviding)?.loomImages)
    }

    private final class Images: LoomImageSource {
        private let peerId: PeerId
        private let avatars: LoomPeerAvatars
        private let photos: LoomMediaImages
        private let fallback: LoomImageSource?

        init(peerId: PeerId, avatars: LoomPeerAvatars, photos: LoomMediaImages, fallback: LoomImageSource?) {
            self.peerId = peerId
            self.avatars = avatars
            self.photos = photos
            self.fallback = fallback
        }

        private func isPhoto(_ name: String) -> Bool {
            name.hasPrefix(LoomMediaImages.prefix)
        }

        func handles(_ name: String) -> Bool {
            name == StarSubscriptionHero.avatarName || isPhoto(name) || fallback?.handles(name) == true
        }

        func appliesTransforms(_ name: String) -> Bool {
            if name == StarSubscriptionHero.avatarName { return false }
            return isPhoto(name) || fallback?.appliesTransforms(name) == true
        }

        func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
            fallback?.inlineMedia(id, size: size, tint: tint)
        }

        func drawsRowThumbInWindowSpace(_ name: String) -> Bool {
            name != StarSubscriptionHero.avatarName && !isPhoto(name) && fallback?.drawsRowThumbInWindowSpace(name) == true
        }

        func imageSize(_ name: String, scale: CGFloat) -> CGSize? {
            if name == StarSubscriptionHero.avatarName || isPhoto(name) { return nil }
            return fallback?.imageSize(name, scale: scale)
        }

        func contentIdentity(_ name: String) -> String {
            fallback?.contentIdentity(name) ?? name
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            if name == StarSubscriptionHero.avatarName {
                return avatars.loadImage(LoomPeerAvatars.name(peerId), size: size, scale: scale, update: update)
            }
            if isPhoto(name) {
                return photos.loadImage(name, size: size, scale: scale, update: update)
            }
            return fallback?.loadImage(name, size: size, scale: scale, update: update)
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            if name == StarSubscriptionHero.avatarName {
                return loadImage(name, size: size, scale: scale, update: update)
            }
            if isPhoto(name) {
                return photos.loadImage(name, size: size, scale: scale, options: options, update: update)
            }
            guard let fallback else { return nil }
            return fallback.appliesTransforms(name)
                ? fallback.loadImage(name, size: size, scale: scale, options: options, update: update)
                : fallback.loadImage(name, size: size, scale: scale, update: update)
        }
    }
}
