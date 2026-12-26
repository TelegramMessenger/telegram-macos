import LoomUI; import LoomCore
import Postbox
import TelegramCore

import SwiftSignalKit
import PlatformServices; import Colors; import FoundationUtils
import InputView
import TelegramTheme
import TelegramContext
import TelegramUtils
import ChatModeTypes
import ChatHistoryModel
import TelegramMedia

import Foundation; import InputTextView

public struct GPreviewValue {
    public let image: LoomImage?
    public let rotation: GalleryTurn?

    public static func image(_ image: LoomImage?, _ rotation: GalleryTurn?) -> Self {
        Self(image: image, rotation: rotation)
    }

    public var hasValue: Bool { image != nil }
    public var size: NSSize? { image?.size }

    func recognitionCacheId(for mediaId: MediaId?) -> MediaId? {
        rotation == nil ? mediaId : nil
    }
}

public func <(lhs: GalleryEntry, rhs: GalleryEntry) -> Bool {
    switch lhs {
    case let .message(left):
        guard case let .message(right) = rhs else { return false }
        return left < right
    case let .photo(left, _, _, _, _, _, _, _, _):
        guard case let .photo(right, _, _, _, _, _, _, _, _) = rhs else { return false }
        return left < right
    case let .media(_, left, _):
        guard case let .media(_, right, _) = rhs else { return false }
        return left < right
    case let .instantMedia(left, _):
        guard case let .instantMedia(right, _) = rhs else { return false }
        return left.index < right.index
    }
}

public func ==(lhs: GalleryEntry, rhs: GalleryEntry) -> Bool {
    switch lhs {
    case let .message(left):
        guard case let .message(right) = rhs else { return false }
        return left.stableId == right.stableId
    case let .photo(lhsIndex, lhsId, lhsPhoto, lhsReference, lhsPeer, _, lhsDate, lhsCaption, lhsPublicPhoto):
        guard case let .photo(rhsIndex, rhsId, rhsPhoto, rhsReference, rhsPeer, _, rhsDate, rhsCaption, rhsPublicPhoto) = rhs else {
            return false
        }
        return lhsIndex == rhsIndex && lhsId == rhsId && lhsPhoto.isEqual(to: rhsPhoto) && lhsReference == rhsReference
            && lhsPeer.isEqual(rhsPeer) && lhsDate == rhsDate && lhsCaption == rhsCaption && lhsPublicPhoto == rhsPublicPhoto
    case let .instantMedia(left, _):
        guard case let .instantMedia(right, _) = rhs else { return false }
        return left == right
    case let .media(left, lhsIndex, _):
        guard case let .media(right, rhsIndex, _) = rhs else { return false }
        return left.isEqual(to: right) && lhsIndex == rhsIndex
    }
}
public enum GalleryEntry: Comparable {
    case message(ChatHistoryEntry)
    case photo(index: Int, stableId: AnyHashable, photo: TelegramMediaImage, reference: TelegramMediaImageReference?, peer: Peer, message: Message?, date: TimeInterval, caption: String?, publicPhoto: TelegramMediaImage?)
    case media(Media, Int, Message)
    case instantMedia(GalleryInstantMedia, Message?)

    public var stableId: AnyHashable {
        switch self {
        case let .message(entry): return entry.stableId
        case let .photo(_, stableId, _, _, _, _, _, _, _): return stableId
        case let .instantMedia(media, _): return media.pageId ?? AnyHashable(media.index)
        case let .media(_, index, message): return ChatHistoryEntryId.mediaId(index, message)
        }
    }

    public var canShare: Bool {
        canShare(cachedData: nil)
    }

    public func canShare(cachedData: CachedPeerData?) -> Bool {
        guard let message else { return false }
        return !message.isScheduledMessage && !message.containsSecretMedia && !message.isCopyProtected(cachedData: cachedData)
    }

    public var interfaceState: (PeerId, TimeInterval)? {
        switch self {
        case let .message(entry): return Self.authorAndTimestamp(entry.message!)
        case let .media(_, _, message): return (message.id.peerId, TimeInterval(message.timestamp))
        case let .instantMedia(_, message): return message.flatMap(Self.authorAndTimestamp)
        case let .photo(_, _, _, _, peer, _, date, _, _): return (peer.id, date)
        }
    }

    private static func authorAndTimestamp(_ message: Message) -> (PeerId, TimeInterval)? {
        message.effectiveAuthor.map { ($0.id, TimeInterval(message.timestamp)) }
    }

    public var file: TelegramMediaFile? {
        guard case let .message(entry) = self else { return media as? TelegramMediaFile }
        let message = entry.message!
        let resolved = message.anyMedia ?? message.effectiveMedia.first
        if let webpage = resolved as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content {
            return content.file
        }
        return resolved as? TelegramMediaFile
    }

    public var webpage: TelegramMediaWebpage? {
        if case let .message(entry) = self {
            let message = entry.message!
            return (message.media.first ?? message.effectiveMedia.first) as? TelegramMediaWebpage
        }
        guard case let .instantMedia(media, _) = self else { return nil }
        return media.media as? TelegramMediaWebpage
    }

    func reference<T: Media>(for media: T) -> MediaReference<T> {
        switch self {
        case let .message(entry):
            return .message(message: MessageReference(entry.message!), media: media)
        case let .instantMedia(instant, message):
            if let message, instant.webpage.webpageId.namespace != Namespaces.Media.CloudWebpage {
                return .message(message: MessageReference(message), media: media)
            }
            return .webPage(webPage: WebpageReference(instant.webpage), media: media)
        case .photo:
            return .standalone(media: media)
        case let .media(_, _, message):
            return .message(message: MessageReference(message), media: media)
        }
    }

    public var peer: Peer? {
        guard case let .photo(_, _, _, _, peer, _, _, _, _) = self else { return nil }
        return peer
    }

    var resourceUserLocation: MediaResourceUserLocation {
        (peer?.id ?? message?.id.peerId).map(MediaResourceUserLocation.peer) ?? .other
    }

    public func peerPhotoResource() -> MediaResourceReference {
        guard case let .photo(_, _, image, _, peer, message, _, _, _) = self,
              let resource = image.representationForDisplayAtSize(PixelDimensions(1280, 1280))?.resource else {
            preconditionFailure()
        }
        if let message { return .media(media: .message(message: MessageReference(message), media: image), resource: resource) }
        if let reference = PeerReference(peer) { return .avatar(peer: reference, resource: resource) }
        return .standalone(resource: resource)
    }

    public var identifier: String {
        switch self {
        case let .message(entry): return "\(entry.message?.stableId ?? 0)"
        case let .photo(_, stableId, _, _, _, _, _, _, _): return "\(stableId)"
        case .instantMedia: return "\(stableId)"
        case let .media(media, _, _): return "media_\(media.id?.id ?? 0)"
        }
    }

    public var chatEntry: ChatHistoryEntry? {
        guard case let .message(entry) = self else { return nil }
        return entry
    }

    public var message: Message? {
        switch self {
        case let .message(entry): return entry.message
        case let .instantMedia(_, message): return message
        case let .media(_, _, message): return message
        default: return nil
        }
    }

    public var media: Media? {
        switch self {
        case let .message(entry): return entry.message?.anyMedia
        case let .instantMedia(media, _): return media.media
        case let .media(media, _, _): return media
        default: return nil
        }
    }

    public var isProtected: Bool {
        isProtected(cachedData: nil)
    }

    func isProtected(cachedData: CachedPeerData?) -> Bool {
        message?.containsSecretMedia == true || message?.isCopyProtected(cachedData: cachedData) == true || message?.id.peerId.isSecretChat == true || paidMedia
    }

    public var paidMedia: Bool { message?.media.first is TelegramMediaPaidContent }
    public var mediaId: MediaId? { media?.id }

    public var photo: TelegramMediaImage? {
        guard case let .photo(_, _, photo, _, _, _, _, _, _) = self else { return nil }
        return photo
    }

    public var publicPhoto: TelegramMediaImage? {
        guard case let .photo(_, _, _, _, _, _, _, _, publicPhoto) = self else { return nil }
        return publicPhoto
    }
}

public class MGalleryItem {
    public let image = Promise<GPreviewValue>()
    weak var magnifyPage: GMagnifyView?
    private weak var displayedView: LoomHost?
    public let view = Promise<LoomHost>()
    public let size = Promise<NSSize>()
    public let magnify = Promise<CGFloat>(1)
    public let rotate = ValuePromise<GalleryTurn?>(nil, ignoreRepeated: true)
    private let appearSignal = ValuePromise(false, ignoreRepeated: true)
    public var appearValue: Signal<Bool, NoError> { appearSignal.get() }
    public let disposable = MetaDisposable()
    public let fetching = MetaDisposable()
    private let viewDisposable = MetaDisposable()
    public let path = Promise<String>()
    public let entry: GalleryEntry
    public let context: any AccountContextProtocol
    var cachedPeerData: CachedPeerData?
    var hasRequested = false

    public var accessibilityIsVideo: Bool {
        self is MGalleryVideoItem || self is MGalleryExternalVideoItem
    }

    public var accessibilityText: String {
        let kind = accessibilityIsVideo ? L.voiceOver.commonVideo : (self is MGalleryGIFItem ? L.chat.listGIF : L.voiceOver.commonPhoto)
        if let caption = entry.message?.text.trimmingCharacters(in: .whitespacesAndNewlines), !caption.isEmpty {
            return kind + ", " + caption
        }
        return kind
    }

    private var _pagerSize: NSSize
    private var captionSeized = false
    public var pagerSize: NSSize {
        var pagerSize = _pagerSize
        if !captionSeized, caption != nil || photoCaption != nil {
            caption?.measure(width: pagerSize.width - 300)
            photoCaption?.measure(width: pagerSize.width - 300)
            captionSeized = true
        }
        if let height = caption?.size.height ?? photoCaption?.size.height {
            pagerSize.height -= min(200, height + 120)
        }
        return pagerSize
    }
    let caption: GalleryMessageCaption?
    let photoCaption: GalleryPhotoCaption?

    public struct PublicPhoto {
        public let image: TelegramMediaImage
        public let peer: TelegramUser
        public init(image: TelegramMediaImage, peer: TelegramUser) {
            self.image = image
            self.peer = peer
        }
    }
    public var publicPhoto: PublicPhoto?
    public var disableAnimations = false
    public var modifiedSize: NSSize? = nil
    public var stableId: AnyHashable { entry.stableId }
    public var identifier: String { entry.identifier + "\(type(of: self))" }
    public var sizeValue: NSSize { pagerSize }
    public var minMagnify: CGFloat { 0.25 }
    public var maxMagnify: CGFloat { 8.0 }
    public var backgroundColor: LoomColor { PlatformColor.black.cgColor }
    public var notFittedSize: NSSize { sizeValue }
    public var status: Signal<MediaResourceStatus, NoError> { .single(.Local) }
    public var realStatus: Signal<MediaResourceStatus, NoError> { status }
    public func toggleFullScreen() {}
    public func togglePlayerOrPause() {}
    public func singleView() -> LoomHost { LoomLayerSlot(flipped: false, interactive: true).view }
    public func request(immediately: Bool = true) {}
    public func fetch() {}
    public func releaseResources() {}
    public func appear(for view: PlatformHost?) { appearSignal.set(true) }
    public func disappear(for view: PlatformHost?) { appearSignal.set(false) }

    func rotatedSize(_ size: NSSize) -> NSSize {
        let swapped = NSMakeSize(size.height, size.width)
        let fillsContainer = size.width >= pagerSize.width - 1 || size.height >= pagerSize.height - 1
        return fillsContainer ? swapped.aspectFitted(pagerSize) : swapped.fitted(pagerSize)
    }

    func rotatedContentSize(for orientation: GalleryTurn?) -> NSSize {
        orientation?.isQuarterTurn == true ? rotatedSize(sizeValue) : sizeValue
    }

    public init(_ context: any AccountContextProtocol, _ entry: GalleryEntry, _ pagerSize: NSSize) {
        self.entry = entry
        self.context = context
        self._pagerSize = pagerSize
        if let message = entry.message, !message.text.isEmpty, !(message.anyMedia is TelegramMediaWebpage) {
            var text = message.text
            var entities = message.entities
            if case let .complete(toLang: toLang)? = entry.chatEntry?.additionalData.translate,
               let attribute = message.translationAttribute(toLang: toLang) {
                text = attribute.text
                entities = attribute.entities
            }
            if let adAttribute = message.adAttribute {
                context.engine.messages.markAdAction(opaqueId: adAttribute.opaqueId, media: true, fullscreen: false)
            }
            let close: () -> Void = { [weak viewer] in viewer?.close() }
            let colors = LoomCaptionSpans.Colors(text: PlatformColor(0xffffff), link: theme.colors.link, code: theme.colors.monospacedCode,
                                                 quote: { TextViewBlockQuoteData(id: Int.random(in: 0 ..< .max), colors: .init(main: theme.colors.accent.cgColor), space: 4, collapsable: $0) },
                                                 underlineLinks: false)
            let source = LoomCaptionSpans(text: text, entities: entities, fontSize: .text, colors: colors, associatedMedia: message.associatedMedia) {
                AppActions.perform(.galleryCaptionLink, context, (message, $0, $1, close)) ?? nil
            }
            let interactions = TextViewInteractions(processURL: { link in
                GalleryHooks.shared.executeLink(link, { if $0 { viewer?.close() } })
            })
            self.caption = GalleryMessageCaption(source.sections, context: context, interactions: interactions)
            self.photoCaption = nil
        } else {
            self.caption = nil
            if case let .photo(_, _, _, _, _, _, _, caption?, _) = entry, !caption.isEmpty {
                self.photoCaption = GalleryPhotoCaption(.init(GalleryPhotoCaption.trimmed(caption), font: .normal(.text), color: .white))
            } else {
                self.photoCaption = nil
            }
        }

        var first = true
        let image = combineLatest(self.image.get(), view.get()) |> map { [weak self] value, view in
            guard let self else { return }
            self.displayedView = view
            guard let view = view as? LoomPlatformView else { return }
            Platform.current.compositor.begin(animated: self.disableAnimations ? false : nil)
            defer { Platform.current.compositor.commit() }
            view.layer?.contents = value.image?.cgImage
            if !first && !self.disableAnimations { view.layer?.animateContents() }
            self.disableAnimations = false
            view.layer?.backgroundColor = self.backgroundColor
            if let magnify = self.magnifyPage, view.superview === magnify.view {
                if self is MGalleryPhotoItem {
                    if value.hasValue {
                        let size = self.rotatedContentSize(for: value.rotation)
                        if size != magnify.contentSize { magnify.contentSize = size }
                    }
                } else {
                    var size = magnify.contentSize
                    if self is MGalleryPeerPhotoItem {
                        size = (value.rotation == nil ? value.size?.aspectFitted(self.sizeValue) : value.size) ?? size
                    }
                    magnify.contentSize = size
                }
            }
            first = false
        }
        viewDisposable.set(image.start())
    }

    var lockdownAllowsRequest: Bool {
        entry.file.map { lockdownFileRule($0, scope: .extended) == .allow } ?? true
    }

    final func orientedPreview(_ image: LoomPixelImage?, orientation: GalleryTurn?, size: NSSize?, preserveNilOrientation: Bool) -> GPreviewValue {
        if let orientation, let source = image, let transformed = LoomImageTransform.undoOrientation(rawValue: orientation.rawValue, of: source) {
            return .image(LoomImage(transformed, size: size ?? transformed.size), orientation)
        }
        if let image {
            return .image(LoomImage(image, size: size ?? image.size), orientation)
        }
        return .image(nil, preserveNilOrientation ? orientation : nil)
    }

    final func galleryVideoSize(_ dimensions: CGSize?) -> CGSize {
        guard var size = dimensions else { return pagerSize }
        if size.width == 0 || size.height == 0 { size = CGSize(width: 300, height: 300) }
        let addition = max(300 - size.width, 300 - size.height)
        if addition > 0 {
            size.width += addition * (size.width / size.height)
            size.height += addition
        }
        return size.fitted(pagerSize)
    }

    final func resourceFileStatus(_ file: TelegramMediaFile) -> Signal<MediaResourceStatus, NoError> {
        if let message = entry.message {
            return chatMessageFileStatus(context: context, message: message, file: file)
        }
        return context.account.postbox.mediaBox.resourceStatus(file.resource)
    }

    final func renderVideoPreview(_ signal: Signal<ImageDataTransformation, NoError>, size: CGSize) -> Signal<LoomPixelImage?, NoError> {
        let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: size, boundingSize: size)
        return signal |> mapToThrottled { data -> Signal<LoomPixelImage?, NoError> in
            Signal<ImageDataTransformation, NoError> { subscriber in
                let prepared = {
                    subscriber.putNext(data)
                    subscriber.putCompletion()
                }
                if let prepare = data.prepare { prepare(arguments, data.data, prepared) } else { prepared() }
                return EmptyDisposable
            } |> deliverOn(graphicsThreadPool) |> map { $0.execute(arguments, $0.data)?.makeImage() }
        }
    }

    func bindResourcePath(_ resource: TelegramMediaResource, extension pathExtension: String) {
        path.set(context.account.postbox.mediaBox.resourceData(resource, pathExtension: pathExtension)
            |> filter { $0.complete }
            |> map { $0.storagePath })
    }

    func publishBackingPreview(_ result: Signal<LoomPixelImage?, NoError>) {
        let preview = result |> map { cgImage in
            GPreviewValue.image(cgImage.map { LoomImage($0, size: $0.backingSize) }, nil)
        }
        image.set(preview |> deliverOnMainQueue)
    }

    func releaseDisplayedImage() {
        image.set(.single(.image(nil, nil)))
        (displayedView as? LoomPlatformView)?.layer?.contents = nil
    }

    func releaseRequestedImage() {
        guard hasRequested else { return }
        hasRequested = false
        releaseDisplayedImage()
    }

    deinit {
        [disposable, viewDisposable, fetching].forEach { $0.dispose() }
    }
}

public enum GalleryTurn: UInt32 {
    case down = 3, right = 6, left = 8

    var isQuarterTurn: Bool { self == .right || self == .left }

    var viewRotationDegrees: CGFloat {
        switch self {
        case .right: return -90
        case .down: return 180
        case .left: return 90
        }
    }
}
