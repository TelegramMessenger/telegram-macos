import Cocoa
import ColorPalette
import CurrencyFormat
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramIconsTheme
import TelegramMediaResources
import TelegramTheme
import TelegramUtils
import TGUIKit

public enum FragmentItemInfoScreenSubject {
    case phoneNumber(String)
    case username(String)
}

public struct FragmentItemInfoScreenInitialData: Equatable {
    enum ResolvedSubject: Equatable {
        struct Username: Equatable {
            var username: String
            var info: TelegramCollectibleItemInfo

            init(username: String, info: TelegramCollectibleItemInfo) {
                self.username = username
                self.info = info
            }
        }

        struct PhoneNumber: Equatable {
            var phoneNumber: String
            var info: TelegramCollectibleItemInfo

            init(phoneNumber: String, info: TelegramCollectibleItemInfo) {
                self.phoneNumber = phoneNumber
                self.info = info
            }
        }

        case username(Username)
        case phoneNumber(PhoneNumber)
    }

    let peer: EnginePeer?
    let subject: ResolvedSubject

    init(peer: EnginePeer?, subject: ResolvedSubject) {
        self.peer = peer
        self.subject = subject
    }

    public var collectibleItemInfo: TelegramCollectibleItemInfo {
        switch self.subject {
        case let .username(username):
            return username.info
        case let .phoneNumber(phoneNumber):
            return phoneNumber.info
        }
    }
}

public func FragmentItemInitialData(context: any AccountContextProtocol, peerId: EnginePeer.Id, subject: FragmentItemInfoScreenSubject) -> Signal<FragmentItemInfoScreenInitialData?, NoError> {
    switch subject {
    case let .username(username):
        return combineLatest(
            context.engine.data.get(
                TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)
            ),
            context.engine.peers.getCollectibleUsernameInfo(username: username)
        )
        |> map { peer, result -> FragmentItemInfoScreenInitialData? in
            guard let result else {
                return nil
            }
            return FragmentItemInfoScreenInitialData(peer: peer, subject: .username(FragmentItemInfoScreenInitialData.ResolvedSubject.Username(
                username: username,
                info: result
            )))
        }
    case let .phoneNumber(phoneNumber):
        return combineLatest(
            context.engine.data.get(
                TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)
            ),
            context.engine.peers.getCollectiblePhoneNumberInfo(phoneNumber: phoneNumber)
        )
        |> map { peer, result -> FragmentItemInfoScreenInitialData? in
            guard let result else {
                return nil
            }
            return FragmentItemInfoScreenInitialData(peer: peer, subject: .phoneNumber(FragmentItemInfoScreenInitialData.ResolvedSubject.PhoneNumber(
                phoneNumber: phoneNumber,
                info: result
            )))
        }
    }
}

public enum FragmentCollectibleLoomLibrary {
    public static func make(context: any AccountContextProtocol, data: FragmentItemInfoScreenInitialData) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.implementSource("collectible.info") { _, call, update in
            if let origin = call.origin as? NSView, let screen = LoomScreenController.owner(of: origin) {
                let fallback = (screen.images as? CollectibleImages)?.fallback ?? screen.images
                screen.images = CollectibleImages(account: context.account, peer: data.peer?._asPeer(), fallback: fallback)
            }
            let info = data.collectibleItemInfo
            let kind: String
            let subject: String
            let formattedPhone: String?
            switch data.subject {
            case let .username(username):
                kind = "username"
                subject = username.username
                formattedPhone = nil
            case let .phoneNumber(phoneNumber):
                kind = "phoneNumber"
                subject = phoneNumber.phoneNumber
                formattedPhone = AppActions.perform(.monetizationFormatPhoneNumber, context, subject)
            }
            let date = stringForMediumDate(timestamp: info.purchaseDate)
            let crypto = formatCurrencyAmount(info.cryptoCurrencyAmount, currency: info.cryptoCurrency).prettyCurrencyNumber
            let fiat = formatCurrencyAmount(info.currencyAmount, currency: info.currency).prettyCurrencyNumber
            let peer: Value = data.peer.map { peer in
                var fields: [String: Value] = ["avatar": .string(CollectibleImages.avatarName)]
                switch peer {
                case let .user(user):
                    fields["user"] = .record([
                        "firstName": user.firstName.map(Value.string) ?? .null,
                        "lastName": user.lastName.map(Value.string) ?? .null,
                        "phone": user.phone.map(Value.string) ?? .null,
                        "anonymous": .bool(user.id.isAnonymousSavedMessages),
                    ])
                case let .legacyGroup(group):
                    fields["title"] = .string(group.title)
                case let .channel(channel):
                    fields["title"] = .string(channel.title)
                case let .community(community):
                    fields["title"] = .string(community.title)
                case .secretChat:
                    break
                }
                return .record(fields)
            } ?? .null
            update(.record([
                "ready": .bool(true),
                "kind": .string(kind),
                "subject": .string(subject),
                "formattedPhone": formattedPhone.map(Value.string) ?? .null,
                "date": .string(date),
                "crypto": .string(crypto),
                "fiat": .string(fiat),
                "url": .string(info.url),
                "peer": peer,
            ]))
            return {}
        }
        libraries.implementAction("collectible.copy") { args, _ in
            guard let text = args.first?.asString, !text.isEmpty else { return }
            copyToClipboard(text)
        }
        return libraries
    }

    public static func buttonTheme() -> ModalViewController.Theme {
        .init(background: theme.colors.background, grayForeground: theme.colors.background, activeBackground: theme.colors.background, listBackground: theme.colors.background)
    }
}

private final class CollectibleImages: LoomImageSource {
    static let avatarName = "collectible:avatar"
    static let brilliantName = "emoji:brilliant_static"

    private let account: Account
    private let peer: Peer?
    let fallback: LoomImageSource?

    init(account: Account, peer: Peer?, fallback: LoomImageSource?) {
        self.account = account
        self.peer = peer
        self.fallback = fallback
    }

    func handles(_ name: String) -> Bool {
        if name == Self.avatarName { return peer != nil }
        if name == Self.brilliantName { return true }
        return fallback?.handles(name) ?? false
    }

    func appliesTransforms(_ name: String) -> Bool {
        if name == Self.avatarName || name == Self.brilliantName { return false }
        return fallback?.appliesTransforms(name) ?? false
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name == Self.avatarName {
            guard let peer else { return nil }
            let disposable = (avatar(peer: peer, size: size, scale: scale) |> deliverOnImageDisplayQueue).start(next: { image, animated in
                update(image, animated)
            })
            return LoomImageRequest { disposable.dispose() }
        }
        if name == Self.brilliantName {
            let resource = LocalBundleResource(name: "brilliant_static", ext: "tgs")
            let file = TelegramMediaFile(fileId: MediaId(namespace: 0, id: MediaId.Id(resource.name.hashValue)), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: nil, attributes: [.Sticker(displayText: "", packReference: nil, maskData: nil), .Animated, .FileName(fileName: "telegram-animoji.tgs")], alternativeRepresentations: [])
            let dimensions = file.dimensions?.size ?? NSMakeSize(512, 512)
            let arguments = TransformImageArguments(corners: ImageCorners(), imageSize: dimensions.aspectFitted(size), boundingSize: size, intrinsicInsets: NSEdgeInsets(), scale: scale)
            let signal = chatMessageAnimatedSticker(postbox: account.postbox, file: .standalone(media: file), small: false, scale: scale, size: dimensions.aspectFitted(NSMakeSize(64, 64)), fetched: true, thumbAtFrame: 0, isVideo: false)
                |> deliverOn(Queue.concurrentDefaultQueue())
                |> map { transformation -> CGImage? in
                    let empty = transformation.data.thumbnailData == nil && transformation.data.fullSizeData == nil
                    return empty ? nil : transformation.execute(arguments, transformation.data)?.generateImage()
                }
                |> deliverOnImageDisplayQueue
            let disposable = signal.start(next: { image in
                if let image {
                    update(image, false)
                }
            })
            return LoomImageRequest { disposable.dispose() }
        }
        return fallback?.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name == Self.avatarName || name == Self.brilliantName {
            return loadImage(name, size: size, scale: scale, update: update)
        }
        return fallback?.loadImage(name, size: size, scale: scale, options: options, update: update)
    }

    private func avatar(peer: Peer, size: CGSize, scale: CGFloat) -> Signal<(CGImage?, Bool), NoError> {
        if let user = peer as? TelegramUser, user.firstName == nil && user.lastName == nil {
            let icon = theme.icons.deletedAccount
            let colors = theme.colors.peerColors(Int(user.id.id._internalGetInt64Value() % 7))
            let iconSize = icon.backingSize.aspectFitted(NSMakeSize(min(50, size.width - 20), min(50, size.height - 20)))
            return generateEmptyPhoto(size, type: .icon(colors: colors, icon: icon, iconSize: iconSize, cornerRadius: nil), bubble: user.isMonoForum)
                |> map { ($0, false) }
        }
        let photo: PeerPhoto = .peer(peer, peer.smallProfileImage, peer.namePeerColor, TelegramUtilsHooks.shared.peerLetters(peer), nil, nil)
        return peerAvatarImage(account: account, photo: photo, displayDimensions: size, scale: scale, font: .avatar(12), disableForum: !peer.isForumOrMonoForum)
    }
}
