import Cocoa
import LoomUI
import ImageDecodeXPC
import Postbox
import SwiftSignalKit
import TelegramCore
#if !SHARE
import TelegramMediaResources
#endif
import LoomAppKit; import Colors; import FoundationUtils
#if SHARE
import TelegramThemeShare
#else
import TelegramTheme
#endif

public let graphicsThreadPool = ThreadPool(threadCount: 5, threadPriority: 1)

public enum PeerPhoto {
    case peer(Peer, TelegramMediaImageRepresentation?, PeerNameColor?, [String], Message?, CGFloat?)
    case topic(EngineMessageHistoryThread.Info, Bool)
}

private struct AvatarPlaceholderKey: Hashable {
    let width: Int
    let height: Int
    let colorArgb: UInt32
    let cornerRadiusBits: UInt64
    let bubble: Bool
    let scaleBits: UInt64
}

private let capHolder: Atomic<[AvatarPlaceholderKey: CGImage]> = Atomic(value: [:])

internal func cachedAvatarPlaceholder(displayDimensions: NSSize, foregroundColor: NSColor, cornerRadius: CGFloat, bubble: Bool, scale: CGFloat) -> CGImage {
    let size = NSMakeSize(max(15, displayDimensions.width), max(15, displayDimensions.height))
    let factor = max(1, scale)
    let key = AvatarPlaceholderKey(
        width: Int(size.width.rounded()),
        height: Int(size.height.rounded()),
        colorArgb: foregroundColor.argb,
        cornerRadiusBits: Double(cornerRadius).bitPattern,
        bubble: bubble,
        scaleBits: Double(factor).bitPattern
    )
    if let image = capHolder.with({ $0[key] }) {
        return image
    }
    let image = generateAvatarPlaceholderImage(foregroundColor: foregroundColor, size: size, cornerRadius: cornerRadius, bubble: bubble, scale: factor)
    _ = capHolder.modify { current in
        var current = current
        if current.count >= 64 { current.removeAll(keepingCapacity: true) }
        current[key] = image
        return current
    }
    return image
}

#if !SHARE
private func isDefaultStatusesPack(_ reference: StickerPackReference?) -> Bool {
    if case let .id(id, _) = reference, id == 773947703670341676 || id == 2964141614563343 {
        return true
    }
    return reference == .iconStatusEmoji
}
#endif

private func emptyAvatarCacheKey(letters: [String], font: NSFont, cornerRadius: CGFloat?, bottomColor: NSColor) -> String {
    let prefix = letters.prefix(2).joined()
    let radius = cornerRadius.map { String(format: "%.2f", Double($0)) } ?? "c"
    return "\(prefix)|\(font.fontName)|\(font.pointSize)|\(radius)|\(bottomColor.hashValue)"
}

private func avatarColors(_ peerId: PeerId) -> (top: NSColor, bottom: NSColor) {
    theme.colors.peerColors(Int(abs(peerId.id._internalGetInt64Value() % 7)))
}

private func isAvatarForum(_ peer: Peer, disableForum: Bool, forceForum: Bool) -> Bool {
    ((peer.isForumOrMonoForum || peer is TelegramCommunity) || forceForum) && !disableForum
}

private func communityCornerRadius(_ dimensions: CGSize) -> CGFloat {
    floor(min(dimensions.width, dimensions.height) * 0.176)
}

private func emptyAvatarCornerRadius(_ dimensions: CGSize, isForum: Bool, forceForum: Bool) -> CGFloat? {
    forceForum ? communityCornerRadius(dimensions) : (isForum ? floor(dimensions.height / 3) : nil)
}

private func avatarResourceReference(peer: Peer, message: Message?, resource: MediaResource) -> MediaResourceReference {
    if let message, message.author?.id == peer.id {
        return .messageAuthorAvatar(message: MessageReference(message), resource: resource)
    }
    if let reference = PeerReference(peer) {
        return .avatar(peer: reference, resource: resource)
    }
    return .standalone(resource: resource)
}

private func clippedAvatarContext(size: CGSize, scale: CGFloat, bubble: Bool, cornerRadius: CGFloat) -> CGContext {
    let context = CGContext.bitmap(size: size, scale: scale, clear: true)
    let bounds = context.size.bounds
    if bubble { context.withFlippedContext(vertical: true) { addAvatarBubblePath(context: $0, rect: bounds) } }
    else { context.addPath(LoomImageOptions(radius: min(cornerRadius, min(bounds.width, bounds.height) / 2)).cornerPath(in: bounds)) }
    context.clip()
    return context
}

internal func renderClippedAvatarPhoto(_ source: CGImage, size: CGSize, scale: CGFloat, corner: CGFloat, bubble: Bool, blur: CGFloat) -> CGImage? {
    guard let avatar = LoomImageTransform.apply(source, size: size, scale: scale, options: LoomImageOptions(radius: 0, blur: blur)) else { return nil }
    let context = clippedAvatarContext(size: size, scale: scale, bubble: bubble, cornerRadius: bubble ? 0 : corner)
    context.draw(avatar, in: context.size.bounds)
    return context.makeImage()
}

public func cachedPeerAvatarImage(peer: Peer, representation: TelegramMediaImageRepresentation?, displayLetters: [String], displayDimensions: CGSize, scale: CGFloat, font: NSFont, disableForum: Bool = false, forceForum: Bool = false) -> CGImage? {
    let isForum = isAvatarForum(peer, disableForum: disableForum, forceForum: forceForum)
    let isMonoforum = peer.isMonoForum
    if let representation {
        return cachedPeerPhotoImage(peer.id, representation: representation, peerNameColor: nil, size: displayDimensions, scale: scale, isForum: isForum, isMonoforum: isMonoforum)
    }
    let color = avatarColors(peer.id)
    let cornerRadius = emptyAvatarCornerRadius(displayDimensions, isForum: isForum, forceForum: forceForum)
    let symbol = emptyAvatarCacheKey(letters: displayLetters, font: font, cornerRadius: cornerRadius, bottomColor: color.bottom)
    return cachedEmptyPeerPhotoImage(peer.id, symbol: symbol, color: color.top, size: displayDimensions, scale: scale, isForum: isForum, isMonoforum: isMonoforum)
}

public func peerAvatarImage(account: Account, photo: PeerPhoto, displayDimensions: CGSize = CGSize(width: 60.0, height: 60.0), scale: CGFloat = 1.0, font: NSFont = .medium(17), genCap: Bool = true, synchronousLoad: Bool = false, disableForum: Bool = false, forceForum: Bool = false) -> Signal<(CGImage?, Bool), NoError> {
    switch photo {
    case let .peer(peer, representation, _, displayLetters, message, cornerRadius):
        let isForum = isAvatarForum(peer, disableForum: disableForum, forceForum: forceForum)
        let isMonoforum = peer.isMonoForum

        guard let representation else {
            let color = avatarColors(peer.id)
            let resolvedCornerRadius = emptyAvatarCornerRadius(displayDimensions, isForum: isForum, forceForum: forceForum)
            let symbol = emptyAvatarCacheKey(letters: displayLetters, font: font, cornerRadius: resolvedCornerRadius, bottomColor: color.bottom)
            return cachedEmptyPeerPhoto(peer.id, symbol: symbol, color: color.top, size: displayDimensions, scale: scale, isForum: isForum, isMonoforum: isMonoforum) |> mapToSignal { cached in
                if let cached { return .single((cached, false)) }
                let emptyPhoto = Signal<CGImage?, NoError> { s in s.putNext(renderEmptyPhoto(displayDimensions, type: .peer(colors: color, letter: displayLetters, font: font, cornerRadius: resolvedCornerRadius), bubble: isMonoforum, scale: scale)); s.putCompletion(); return EmptyDisposable }
                return (synchronousLoad ? emptyPhoto : emptyPhoto |> runOn(graphicsThreadPool)) |> mapToSignal { image in
                    guard let image else { return .single((nil, false)) }
                    return cacheEmptyPeerPhoto(image: image, peerId: peer.id, symbol: symbol, color: color.top, size: displayDimensions, scale: scale, isForum: isForum, isMonoforum: isMonoforum) |> map { (image, false) }
                }
            }
        }

        return cachedPeerPhoto(peer.id, representation: representation, peerNameColor: nil, size: displayDimensions, scale: scale, isForum: isForum, isMonoforum: isMonoforum) |> mapToSignal { cached in
            autoreleasepool {
                if let cached { return .single((cached, false)) }
                let useForumRadius = isForum && !forceForum
                let radius = forceForum ? communityCornerRadius(displayDimensions) : cornerRadius
                let mediaBox = account.postbox.mediaBox
                let imageData = mediaBox.resourceData(representation.resource, attemptSynchronously: synchronousLoad)
                    |> take(1)
                    |> mapToSignal { maybeData -> Signal<(Data?, Bool, Bool), NoError> in
                        autoreleasepool {
                            if maybeData.complete {
                                return .single((maybeData.read(), false, false))
                            }
                            return Signal { subscriber in
                                if let data = representation.immediateThumbnailData {
                                    subscriber.putNext((decodeTinyThumbnail(data: data), false, true))
                                }
                                let resourceDisposable = mediaBox.resourceData(representation.resource, attemptSynchronously: synchronousLoad).start(next: { data in
                                    if data.complete {
                                        subscriber.putNext((data.read(), true, false))
                                        subscriber.putCompletion()
                                    }
                                }, completed: subscriber.putCompletion)
                                let fetchDisposable = fetchedMediaResource(mediaBox: mediaBox, userLocation: .peer(peer.id), userContentType: .avatar, reference: avatarResourceReference(peer: peer, message: message, resource: representation.resource), statsCategory: .image).start()
                                return ActionDisposable {
                                    resourceDisposable.dispose()
                                    fetchDisposable.dispose()
                                }
                            }
                        }
                    }

                let decoded = imageData |> mapToSignal { data, animated, tiny -> Signal<(CGImage?, Bool, Bool), NoError> in
                    let maximum = max(displayDimensions.width, displayDimensions.height) * scale
                    guard let data, maximum.isFinite, maximum >= 1, maximum <= CGFloat(ImageDecodeLimits.maximumSide) else { return .single((nil, animated, tiny)) }
                    return Signal { subscriber in
                        let task = ImageDecodeClient.shared.decodeWithRetry(data, options: ImageDecodeOptions(maxPixelSize: Int(maximum), transform: false)) { result in
                            subscriber.putNext((result?.image, animated, tiny))
                            subscriber.putCompletion()
                        }
                        return ActionDisposable { task.cancel() }
                    }
                } |> deliverOn(graphicsThreadPool)

                let img = decoded |> mapToSignal { source, animated, tiny -> Signal<(CGImage?, Bool), NoError> in
                    guard let source else { return .single((nil, animated)) }
                    let corner = useForumRadius ? displayDimensions.width / 4 : (radius ?? displayDimensions.height / 2)
                    var image = renderClippedAvatarPhoto(source, size: displayDimensions, scale: scale, corner: corner, bubble: isMonoforum, blur: tiny ? 3 / scale : 0)
                    image = image.map(makeDisplayImage)
                    let filter = theme.contentFilter
                    if !filter.isIdentity {
                        image = image.map(filter.apply(to:))
                    }
                    guard let image, !tiny else { return .single((image, animated)) }
                    return cachePeerPhoto(image: image, peerId: peer.id, representation: representation, peerNameColor: nil, size: displayDimensions, scale: scale, isForum: isForum, isMonoforum: isMonoforum) |> map { (image, animated) }
                }
                guard genCap else { return img }
                let placeholder = deferred { () -> Signal<(CGImage?, Bool), NoError> in
                    let placeholderRadius = useForumRadius ? floor(max(15, displayDimensions.height) / 4) : (radius ?? -1)
                    return .single((cachedAvatarPlaceholder(displayDimensions: displayDimensions, foregroundColor: theme.colors.grayBackground, cornerRadius: placeholderRadius, bubble: isMonoforum, scale: scale), false))
                } |> deliverOnMainQueue
                return placeholder |> then(img)
            }
        }
    case let .topic(info, isGeneral):
        #if !SHARE
        let file: Signal<TelegramMediaFile, NoError> = info.icon.map { fileId in
            TelegramEngine(account: account).stickers.resolveInlineStickers(fileIds: [fileId]) |> map { $0[fileId] } |> filter { $0 != nil } |> map { $0! }
        } ?? .single(TelegramUtilsHooks.shared.topicFile!(info.title, info.iconColor, isGeneral))

        return file |> mapToSignal { file in
            let reference = FileMediaReference.standalone(media: file)
            let emptyColor: TransformImageEmptyColor? = isDefaultStatusesPack(file.emojiReference) ? .fill(theme.colors.accent) : nil
            let aspectSize = file.dimensions?.size.aspectFilled(displayDimensions) ?? displayDimensions
            let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: aspectSize, boundingSize: displayDimensions, emptyColor: emptyColor)
            let signal: Signal<ImageDataTransformation, NoError>
            switch file.mimeType {
            case "image/webp":
                signal = chatMessageSticker(postbox: account.postbox, file: reference, small: false, scale: System.backingScale, fetched: true)
            case "bundle/topic":
                signal = (file.resource as? ForumTopicIconResource).map { TelegramUtilsHooks.shared.topicImage!($0.title, $0.bgColors, $0.strokeColors) } ?? .complete()
            case "bundle/jpeg":
                signal = (file.resource as? LocalBundleResource).map { TelegramUtilsHooks.shared.generalTopicImage!($0, System.backingScale) } ?? .complete()
            default:
                signal = chatMessageAnimatedSticker(postbox: account.postbox, file: reference, small: false, scale: System.backingScale, size: aspectSize, fetched: true, thumbAtFrame: 0, isVideo: file.fileName == "webm-preview" || file.isVideoSticker)
            }
            return signal |> deliverOn(graphicsThreadPool) |> map { data in
                let context = data.execute(arguments, data.data)
                return (context?.displayImage(content: true), true)
            }
        }
        #else
        return .complete()
        #endif
    }
}

public func generateEmptyRoundAvatar(_ displayDimensions: NSSize, peer: Peer) -> Signal<CGImage?, NoError> {
    .single(avatarBackdropImage(size: displayDimensions, letters: peerDisplayLetters(peer), colors: avatarColors(peer.id), scale: System.backingScale))
}

private func generateAvatarPlaceholderImage(foregroundColor: NSColor, size: NSSize, cornerRadius: CGFloat, bubble: Bool, scale: CGFloat) -> CGImage {
    let radius = cornerRadius == -1 ? size.width / 2 : min(cornerRadius, size.width / 2)
    let context = clippedAvatarContext(size: size, scale: scale, bubble: bubble, cornerRadius: radius)
    context.withContext { ctx in ctx.setFillColor(foregroundColor.cgColor); ctx.fill(ctx.size.bounds) }
    return context.makeImage()!
}
