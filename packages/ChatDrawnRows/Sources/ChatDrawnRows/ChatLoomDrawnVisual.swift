import PlatformServices
import ChatCore
import TelegramContext
import InAppSettings
import Foundation; import InputTextView
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils
import HostedRows
import InlineStickerLayer
import Colors; import FoundationUtils

public struct ChatLoomVisualBubble {
    public typealias SourceCell = (message: Message, media: Media, frame: CGRect, position: PlatformCorners, parameters: ChatMediaLayoutParameters)

    public struct Paid {
        public typealias Preview = (image: TelegramMediaImage, arguments: TransformImageArguments, rect: CGRect)
        public typealias Overlay = (text: ChatDrawnSelectableText, frame: CGRect, textOrigin: CGPoint, radius: CGFloat, unlock: Bool)
        public let previews: [Preview]
        public let overlay: Overlay?

        public init(previews: [Preview], overlay: Overlay?) {
            self.previews = previews
            self.overlay = overlay
        }
    }

    public enum Kind: String {
        case single
        case album
        case map
        case paid
    }

    public struct Countdown {
        public let frame: CGRect
        public let background: PlatformColor
        public let foreground: PlatformColor
        public let border: CGFloat
        public let fraction: CGFloat
        public let duration: TimeInterval

        public func pie(outer: CGFloat) -> (diameter: CGFloat, offset: CGFloat) {
            let radius = frame.width / 2 - outer
            return (radius, (frame.width - radius) / 2)
        }

        public init(
            frame: CGRect,
            background: PlatformColor,
            foreground: PlatformColor,
            border: CGFloat,
            fraction: CGFloat,
            duration: TimeInterval
        ) {
            self.frame = frame
            self.background = background
            self.foreground = foreground
            self.border = border
            self.fraction = fraction
            self.duration = duration
        }
    }

    public typealias DrawnText = ChatLoomDrawnTextSource

    public struct Plate {
        public let frame: CGRect
        public let radius: CGFloat
        public let ultra: Bool
        public let color: PlatformColor
    }

    public struct Status: Equatable {
        public let display: MediaResourceStatus
        public let authentic: MediaResourceStatus

        public init(_ display: MediaResourceStatus, _ authentic: MediaResourceStatus) {
            self.display = display
            self.authentic = authentic
        }

        public init(_ both: MediaResourceStatus) {
            self.init(both, both)
        }
    }

    public struct Player {
        public let source: String
        public let frame: CGRect
    }

    public struct Widget {
        public let source: String
        public let frame: CGRect
        public let key: Int
        public let corners: [CGFloat]
        public let notice: String?
        public let noticeOrigin: CGPoint
    }

    public struct Accessory {
        private static let shape = LoomShape.of(sorted: ["bf", "blur", "bx", "by", "c", "dh", "di", "digits", "dw", "dx", "dy", "h", "r", "ring", "rp", "rx", "ry", "w", "x", "y"])

        public let frame: CGRect
        public let radius: CGFloat
        public let blur: Bool
        public let color: PlatformColor
        public let text: TelegramTextLayout
        public let textOrigin: CGPoint
        public let download: ChatLoomTextBubble.Check?
        public let downloadFrame: CGRect?
        public let ring: CGRect?
        public let ringValue: CGFloat
        public let buffering: CGRect?
        public var digits: [Value] = []

        public func value(at frame: CGRect, downloadName: String?) -> Value {
            let number = ChatLoomDrawnRecord.number
            let icon = download?.frame ?? .zero
            let ringOrigin = ring?.origin ?? .zero
            let bufferingOrigin = buffering?.origin ?? .zero
            return .record(LoomRecord(shape: Self.shape, values: [
                .bool(buffering != nil), .bool(blur), number(bufferingOrigin.x), number(bufferingOrigin.y),
                ChatLoomDrawnRecord.color(color), number(icon.height), downloadName.map(Value.string) ?? .null, .list(digits),
                number(icon.width), number(icon.minX), number(icon.minY), number(frame.height), number(radius),
                .bool(ring != nil), number(ringValue), number(ringOrigin.x), number(ringOrigin.y),
                number(frame.width), number(frame.minX), number(frame.minY)
            ]))
        }
    }

    public struct Sensitive {
        public let frame: CGRect
        public let icon: ChatLoomTextBubble.Check
        public let text: TelegramTextLayout
        public let textOrigin: CGPoint
    }

    public struct Image {
        public let name: String
        public let media: Media
        public let arguments: TransformImageArguments
        public let positionFlags: PlatformCorners?
        public let signal: (CGFloat) -> Signal<ImageDataTransformation, NoError>
        public var cacheable: Bool = true
        public var rowScoped: Bool = false

        public init(
            name: String,
            media: Media,
            arguments: TransformImageArguments,
            positionFlags: PlatformCorners?,
            signal: @escaping (CGFloat) -> Signal<ImageDataTransformation, NoError>,
            cacheable: Bool = true,
            rowScoped: Bool = false
        ) {
            self.name = name
            self.media = media
            self.arguments = arguments
            self.positionFlags = positionFlags
            self.signal = signal
            self.cacheable = cacheable
            self.rowScoped = rowScoped
        }
    }

    public struct Progress: Equatable {
        public let state: String
        public let value: CGFloat
    }

    public struct Cell {
        public let frame: CGRect
        public let image: Image
        public let imageFrame: CGRect
        public let clip: [CGFloat]
        public let protected: Bool
        public let spoiler: Bool
        public var pin: ChatLoomTextBubble.Check?
        public let progress: Progress?
        public let diameter: CGFloat
        public let message: MessageId
        public var player: Player? = nil
        public var accessory: Accessory? = nil
        public var sensitive: Sensitive? = nil
        public var live: Player? = nil
        public var countdown: Countdown? = nil
        public var countdownOuter: CGFloat = 0
        public var progressIcon: LoomPixelImage? = nil
        public var usesAuthenticInteractionStatus = false
        public var visibleMediaFrame: CGRect? = nil

        public var progressFrame: CGRect {
            CGRect(origin: .zero, size: frame.size).roundedCenter(CGSize(width: diameter, height: diameter))
        }

        public var isStill: Bool {
            progress == nil && !protected && !spoiler && pin == nil && player == nil && accessory == nil && sensitive == nil && live == nil
                && countdown == nil && imageFrame == CGRect(origin: .zero, size: frame.size) && clip.allSatisfy { $0 == 0 }
        }
    }

    public struct Pill {
        public let frame: CGRect
        public let blur: Bool

        var value: Value {
            let number = ChatLoomDrawnRecord.number
            return .record(LoomRecord(shape: ChatLoomVisualBubble.pillShape, values: [
                .bool(blur), number(frame.height), number(frame.height / 2), number(frame.width), number(frame.minX), number(frame.minY)
            ]))
        }

        public init(frame: CGRect, blur: Bool) {
            self.frame = frame
            self.blur = blur
        }
    }

    public struct Region: Equatable {
        public enum Kind: String {
            case media
            case progress
            case status
            case caption
            case download
            case cancel
            case unlock
            case badge
        }

        public let kind: Kind
        public let frame: CGRect
        public let message: MessageId?
        public let index: Int
        public var usesAuthenticInteractionStatus = false
        public var visibleMediaFrame: CGRect? = nil

        public var morphFrame: CGRect {
            visibleMediaFrame ?? frame
        }

        public func hasSameTarget(as other: Self) -> Bool {
            kind == other.kind && frame == other.frame && message == other.message && index == other.index
        }

        public init(
            kind: Kind,
            frame: CGRect,
            message: MessageId?,
            index: Int,
            usesAuthenticInteractionStatus: Bool = false,
            visibleMediaFrame: CGRect? = nil
        ) {
            self.kind = kind
            self.frame = frame
            self.message = message
            self.index = index
            self.usesAuthenticInteractionStatus = usesAuthenticInteractionStatus
            self.visibleMediaFrame = visibleMediaFrame
        }
    }

    public static let progressBackground = PlatformColor.blackTransparent
    public static let singleProgressDiameter: CGFloat = 40
    public static let groupedProgressDiameter: CGFloat = 30
    public static let venueTextInset: CGFloat = 70
    public static let accessoryMinHeight: CGFloat = 80
    public static let livePrefix = "chatlive:"
    public static let liveTimerSize: CGFloat = 25
    public static let liveTimerOuter: CGFloat = 5
    public static let liveTimerBorder: CGFloat = 2
    public static let secretTimerOuter: CGFloat = 3

    public let kind: Kind
    public var backdrop: ChatLoomBubbleBackdrop?
    public var fillMode: String = ChatLoomTextBubble.stretchFill
    public var cells: [Cell] = []
    public var pill: Pill?
    public var widget: Widget?
    public var extras = ChatLoomTextBubble.Extras()
    public var regions: [Region] = []
    public var families: ChatLoomBubbleFamilies = [.visual]
    public var chrome: ChatLoomDrawnRowChrome?
    public var plates: [Plate] = []
    public var timers: [(countdown: Countdown, outer: CGFloat)] = []
    public var texts: [DrawnText] = []

    public static func isCandidate(_ row: HostedRowItem) -> Bool {
        ChatDrawnRowsHooks.shared.isLocationRow(row)
    }

    public static func progress(_ status: Status?, isVideo: Bool, grouped: Bool, sentGrouped: Bool) -> Progress? {
        guard let status else { return nil }
        let shown: MediaResourceStatus
        if grouped, case .Fetching = status.authentic {
            shown = status.authentic
        } else {
            shown = status.display
        }
        switch shown {
        case .Local:
            return isVideo ? Progress(state: "play", value: 0) : nil
        case .Remote:
            return Progress(state: "remote", value: 0)
        case let .Fetching(_, value), let .Paused(value):
            if sentGrouped, value == 1 { return Progress(state: "success", value: 1) }
            return Progress(state: "fetching", value: CGFloat(value))
        }
    }

    public static func cellFlags(_ position: PlatformCorners, isBubbled: Bool, hasBubble: Bool, hasCaption: Bool, hasComments: Bool,
                          invertMedia: Bool, hasUpsideSomething: Bool) -> PlatformCorners {
        guard isBubbled else { return [] }
        guard hasBubble else { return position }
        var flags = position
        if hasCaption || hasComments, !invertMedia { flags.subtract(.bottom) }
        if hasUpsideSomething || invertMedia { flags.subtract(.top) }
        return flags
    }

    public static func clip(_ corners: LoomImageOptions) -> [CGFloat] {
        [corners.topLeft, corners.topRight, corners.bottomLeft, corners.bottomRight]
    }

    private static let countdownShape = LoomShape.of(sorted: ["bg", "bw", "d", "f", "fg", "lw", "po", "pw", "w", "x", "y"])
    private static let partShape = LoomShape.of(sorted: ["f", "immediate", "k", "s", "x", "y"])
    private static let sensitiveShape = LoomShape.of(sorted: ["h", "ih", "iw", "ix", "iy", "n", "w", "x", "y"])
    private static let stillCellShape = LoomShape.of(sorted: ["h", "img", "k", "still", "w", "x", "y"])
    private static let cellShape = LoomShape.of(sorted: ["acc", "bl", "br", "h", "ih", "img", "iw", "ix", "iy", "k", "live", "pb", "pc", "pd", "pi", "pin", "player", "pp", "ps", "px", "py", "sens", "sp", "tl", "tm", "tr", "w", "x", "y"])
    private static let pillShape = LoomShape.of(sorted: ["blur", "h", "r", "w", "x", "y"])
    private static let plateShape = LoomShape.of(sorted: ["c", "h", "r", "ultra", "w", "x", "y"])
    private static let widgetShape = LoomShape.of(sorted: ["bl", "br", "h", "k", "notice", "nx", "ny", "s", "tl", "tr", "w", "x", "y"])
    private static let rowShape = LoomShape.of(sorted: ["bd", "boxes", "cells", "chrome", "kind", "marks", "mk", "mkt", "parts", "pill", "plates", "timers", "vm", "widget"])

    public static func identity(_ id: MessageId) -> String {
        "\(id.peerId.toInt64())_\(id.namespace)_\(id.id)"
    }

    public static func slot(_ stableId: UInt32, ordinal: Int) -> String {
        "\(stableId).\(ordinal)"
    }

    public static func volatile(_ part: String) -> String {
        ChatLoomVisualStore.volatileMark + part
    }

    public static func mediaName(scope: String, stableId: UInt32, ordinal: Int, message: MessageId, mediaKey: String, size: CGSize, corners: String, blur: Bool) -> String {
        ChatLoomVisualStore.prefix + [scope, slot(stableId, ordinal: ordinal), volatile(identity(message)), volatile(mediaKey),
                                      "\(Double(size.width))x\(Double(size.height))", corners, blur ? "b" : "f"].joined(separator: "/")
    }

    private static func cornersKey(_ corners: LoomImageOptions) -> String {
        clip(corners).map { "\(Double($0))" }.joined(separator: ",")
    }

    public static func supports(_ media: Media) -> Bool {
        if media is TelegramMediaImage {
            return true
        }
        if let file = media as? TelegramMediaFile {
            return file.isVideo && !file.isInstantVideo && !file.probablySticker
                && ChatDrawnRowsHooks.shared.isInteractiveVideoContent(file)
        }
        return false
    }

    private static func statusSignal(_ media: Media, parent: Message, parameters: ChatMediaLayoutParameters,
                                     context: any AccountContextProtocol) -> Signal<Status, NoError> {
        let account = context.account
        let unsent = ChatLoomDrawnRichActions.isPending(parent)
        let base: Signal<Status, NoError>
        if let image = media as? TelegramMediaImage {
            let resource = chatMessagePhotoStatus(account: account, photo: image, approximateSynchronousValue: true)
            if unsent {
                base = combineLatest(resource, account.pendingMessageManager.pendingMessageStatus(parent.id))
                    |> map { status, pending -> Status in
                        if let pending = pending.0, parent.forwardInfo == nil || status != .Local {
                            let progress = pending.progress.mediaProgress[image.imageId] ?? pending.progress.progress
                            return Status(.Fetching(isActive: true, progress: min(progress, progress * 85 / 100)))
                        }
                        return Status(status)
                    }
            } else {
                base = resource |> map { Status($0) }
            }
        } else if let file = media as? TelegramMediaFile {
            let streams = file.isStreamable && parent.id.peerId.namespace != Namespaces.Peer.SecretChat
            if unsent {
                base = combineLatest(chatMessageFileStatus(context: context, message: parent, file: file, approximateSynchronousValue: true),
                                     account.pendingMessageManager.pendingMessageStatus(parent.id))
                    |> map { status, pending -> Status in
                        if let pending = pending.0 {
                            let progress = pending.progress.mediaProgress[file.fileId] ?? pending.progress.progress
                            return Status(.Fetching(isActive: true, progress: progress))
                        }
                        return streams ? Status(.Local, status) : Status(status)
                    }
            } else if file.resource is LocalFileVideoMediaResource {
                base = .single(Status(.Local))
            } else {
                base = chatMessageFileStatus(context: context, message: parent, file: file, approximateSynchronousValue: true)
                    |> map { streams ? Status(.Local, $0) : Status($0) }
            }
        } else {
            return .complete()
        }
        return combineLatest(base, parameters.getUpdatingMediaProgress(parent.id))
            |> map { status, updating -> Status in
                if let updating { return Status(.Fetching(isActive: true, progress: updating)) }
                return status
            }
    }

    public static func fetches(_ media: Media, parent: Message, parameters: ChatMediaLayoutParameters,
                                context: any AccountContextProtocol) -> [() -> Disposable] {
        let automatic: Bool
        if LockdownContentPolicy.restrictsAutomaticMedia {
            automatic = media is TelegramMediaImage && LockdownContentPolicy.trusts(parent) && parameters.automaticDownloadFunc(parent)
        } else {
            automatic = parameters.automaticDownloadFunc(parent)
        }
        var result: [() -> Disposable] = []
        if let image = media as? TelegramMediaImage {
            if automatic, !image.isLocalResource {
                let reference = ImageMediaReference.message(message: MessageReference(parent), media: image)
                result.append { chatMessagePhotoInteractiveFetched(account: context.account, imageReference: reference).start() }
            }
        } else if let file = media as? TelegramMediaFile {
            if let cover = file.videoCover {
                let reference = ImageMediaReference.message(message: MessageReference(parent), media: cover)
                result.append { chatMessagePhotoInteractiveFetched(account: context.account, imageReference: reference).start() }
            }
            if automatic, !file.isLocalResource {
                result.append {
                    messageMediaFileInteractiveFetched(context: context, messageId: parent.id, messageReference: MessageReference(parent),
                                                       file: file, userInitiated: false).start()
                }
            }
            if !LockdownContentPolicy.restrictsAutomaticMedia, automatic || parameters.preload {
                result.append { Self.preload(file, parent: parent, context: context) }
            }
        }
        return result
    }

    private static func preload(_ file: TelegramMediaFile, parent: Message, context: any AccountContextProtocol) -> Disposable {
        let postbox = context.account.postbox
        if isHLSVideo(file: file) {
            let signal = HLSVideoContent.minimizedHLSQualityPreloadData(postbox: postbox, file: .message(message: MessageReference(parent), media: file),
                                                                        userLocation: .peer(parent.id.peerId), prefixSeconds: 10, autofetchPlaylist: true,
                                                                        initialQuality: FastSettings.videoQuality)
                |> mapToSignal { fileAndRange -> Signal<Never, NoError> in
                    guard let fileAndRange else { return .complete() }
                    return fetchedResourceRangeUntilOnDisk(mediaBox: postbox.mediaBox, resource: fileAndRange.0.media.resource, range: fileAndRange.1,
                                                           fetch: freeMediaFileResourceInteractiveFetched(postbox: postbox, userLocation: .peer(parent.id.peerId),
                                                                                                          fileReference: fileAndRange.0, resource: fileAndRange.0.media.resource,
                                                                                                          range: (fileAndRange.1, .default)))
                }
            return signal.start()
        }
        let reference = FileMediaReference.message(message: MessageReference(parent), media: file)
        return preloadVideoPrefix(postbox: postbox, userLocation: .peer(parent.id.peerId), userContentType: .init(file: file),
                                  resourceReference: reference.resourceReference(file.resource), duration: 3.0).start()
    }

    private static func liveFetches(_ video: TelegramMediaFile, parent: Message, parameters: ChatMediaLayoutParameters,
                                    context: any AccountContextProtocol) -> [() -> Disposable] {
        guard !LockdownContentPolicy.restrictsAutomaticMedia, parameters.automaticDownloadFunc(parent) else { return [] }
        return [{
            messageMediaFileInteractiveFetched(context: context, messageId: parent.id, messageReference: MessageReference(parent),
                                               file: video, userInitiated: false).start()
        }]
    }

    public static func allowsAutoplay(secret: Bool, timeout: Int32?) -> Bool {
        !secret && (timeout.map { $0 > 60 } ?? true)
    }

    public static func mediaCell(_ media: Media, parent: Message, frame: CGRect, flags: PlatformCorners?,
                                  parameters: ChatMediaLayoutParameters, grouped: Bool, groupWidth: CGFloat, isPaid: Bool, context: any AccountContextProtocol,
                                  key: Int, store: ChatLoomVisualStore, list: Bool = false, ordinal: Int = 0) -> Cell? {
        guard supports(media), ChatLoomDrawnRecord.validRect(frame) else { return nil }
        let account = context.account
        let image = media as? TelegramMediaImage
        let file = media as? TelegramMediaFile
        let secret = parent.containsSecretMedia
        let autoremove = parent.autoremoveAttribute
        let lite = file.map { $0.isAnimated ? TelegramUtilsHooks.shared.isLite(.gif) : TelegramUtilsHooks.shared.isLite(.video) } ?? false
        let isSensitive = ChatLoomDrawnWebpageMedia.isSensitive(parent, context: context)
        let isSpoiler = (parent.isMediaSpoilered || parameters.forceSpoiler || isSensitive) && !parameters.isRevealed
        guard !isSpoiler || parameters.payAmount == nil else { return nil }
        let isStory = parent.media.first is TelegramMediaStory
        let isHLS = file.map { isHLSVideo(file: $0) } ?? false

        let size = frame.size
        let blur = parent.groupingKey == nil && parameters.fillContent != true
        let corners = LoomImageOptions.chatMedia(flags, bubble: parameters.bubbleCorners(), inner: .cornerRadius)
        let dimensions: CGSize
        if let image {
            dimensions = image.representationForDisplayAtSize(PixelDimensions(size))?.dimensions.size ?? size
        } else if let cover = file?.videoCover {
            dimensions = cover.representationForDisplayAtSize(PixelDimensions(size))?.dimensions.size ?? size
        } else {
            dimensions = file?.dimensions?.size ?? size
        }
        let arguments = ChatLoomDrawnWebpageMedia.previewArguments(dimensions, in: size, corners: corners, blur: blur)
        let mediaKey = ChatLoomDrawnWebpage.mediaToken(image?.imageId ?? file?.fileId) ?? "m"
        let base = mediaName(scope: store.scope, stableId: parent.stableId, ordinal: ordinal, message: parent.id, mediaKey: mediaKey, size: size,
                             corners: cornersKey(corners), blur: blur)

        let spec: Image
        if isSpoiler {
            let preview: TelegramMediaImage
            if let image {
                preview = image
            } else if let file {
                preview = TelegramMediaImage(imageId: file.fileId, representations: file.previewRepresentations, immediateThumbnailData: file.immediateThumbnailData,
                                             reference: nil, partialReference: nil, flags: TelegramMediaImageFlags())
            } else {
                return nil
            }
            let reference = ImageMediaReference.message(message: MessageReference(parent), media: preview)
            let spoilerArguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: size, boundingSize: size)
            spec = Image(name: base + "/spoiler", media: preview, arguments: spoilerArguments, positionFlags: nil, signal: { scale in
                chatSecretPhoto(account: account, imageReference: reference, scale: scale)
            }, rowScoped: list)
        } else if let image {
            let reference = ImageMediaReference.message(message: MessageReference(parent), media: image)
            spec = Image(name: secret ? base + "/secret" : base, media: image, arguments: arguments, positionFlags: flags, signal: { scale in
                secret ? chatSecretPhoto(account: account, imageReference: reference, scale: scale)
                    : chatMessagePhoto(account: account, imageReference: reference, scale: scale)
            }, rowScoped: list)
        } else if let file {
            let reference = FileMediaReference.message(message: MessageReference(parent), media: file)
            spec = Image(name: secret ? base + "/secret" : base, media: file, arguments: arguments, positionFlags: flags, signal: { scale in
                secret ? chatSecretMessageVideo(account: account, fileReference: reference, scale: scale)
                    : chatMessageVideo(account: account, fileReference: reference, scale: scale)
            }, rowScoped: list)
        } else {
            return nil
        }

        let watchID = "\(identity(parent.id))/\(mediaKey)"
        let current = store.watch(watchID, key: key, updatesVideoProgress: file?.isVideo == true,
                                  status: statusSignal(media, parent: parent, parameters: parameters, context: context),
                                  fetches: fetches(media, parent: parent, parameters: parameters, context: context))
        store.register(spec, key: key)

        let unsent = parent.flags.contains(.Unsent)
        var autoplay = false
        var status = current
        if let file, let known = current {
            let automatic = LockdownContentPolicy.restrictsAutomaticMedia ? false : parameters.automaticDownloadFunc(parent)
            autoplay = allowsAutoplay(secret: secret, timeout: autoremove?.timeout) && !isStory && file.videoCover == nil && !unsent && parameters.autoplay
                && (file.isStreamable || known.authentic == .Local) && (automatic || known.authentic == .Local)
                && (!grouped || size.width == groupWidth)
            if autoplay {
                status = Status(known.display, .Local)
            }
        }
        let playerSource = ChatLoomVisualStore.playerPrefix + [store.scope, identity(parent.id), mediaKey].joined(separator: "/")
        var removeProgress = isStory || (isSensitive && isSpoiler) || isHLS || (autoplay && !isSpoiler && !lite)
        if lite, autoplay, store.isPlaying(playerSource) { removeProgress = true }
        if image != nil, !secret, case .Local? = status?.display { removeProgress = true }
        let sentGrouped = grouped && (parent.flags.contains(.Sending) || parent.flags.contains(.Unsent))
        let diameter = grouped ? groupedProgressDiameter : singleProgressDiameter
        var shown = removeProgress ? nil : progress(status, isVideo: file != nil, grouped: grouped, sentGrouped: sentGrouped)
        var icon: LoomPixelImage?
        if secret, case .Local? = status?.display, shown != nil || image != nil {
            shown = Progress(state: "icon", value: 0)
            icon = grouped ? theme.icons[.chatSecretThumbSmall] : theme.icons[.chatSecretThumb]
        }
        var countdown: Countdown?
        if let autoremove, autoremove.timeout <= 60, let begin = autoremove.countdownBeginTime {
            shown = nil
            icon = nil
            let now = CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970
            let remaining = TimeInterval(begin + autoremove.timeout) - (now + 1)
            countdown = Countdown(frame: size.bounds.roundedCenter(CGSize(width: diameter, height: diameter)),
                                  background: theme.colors.blackTransparent, foreground: .white, border: 0,
                                  fraction: CGFloat(max(0, min(1, remaining / Double(autoremove.timeout)))), duration: 1)
            store.tick(key)
        }

        var cell = Cell(frame: frame, image: spec, imageFrame: CGRect(origin: .zero, size: size), clip: isSpoiler ? clip(corners) : [0, 0, 0, 0],
                        protected: !isSpoiler && parameters.isProtected, spoiler: isSpoiler, pin: nil,
                        progress: shown, diameter: diameter, message: parent.id)
        cell.usesAuthenticInteractionStatus = autoplay && lite && !isHLS && !isSpoiler && !secret && !isPaid
        if let file, blur, !isSpoiler {
            cell.visibleMediaFrame = playerFrame(file: file, size: size, blur: blur)
        }
        cell.progressIcon = icon
        cell.countdown = countdown
        cell.countdownOuter = secretTimerOuter

        if let file, autoplay, !isSpoiler {
            let reference = FileMediaReference.message(message: MessageReference(parent), media: file)
            store.registerPlayer(ChatLoomVisualPlayerConfig(source: playerSource, file: file, reference: reference, postbox: account.postbox, corners: corners,
                                                            fill: !blur, protected: parameters.isProtected, lite: lite), key: key)
            cell.player = Player(source: playerSource, frame: playerFrame(file: file, size: size, blur: blur))
        }

        if let image, let video = image.video, !secret, !isSpoiler {
            let badge = theme.icons[.livePhotoBadge]
            cell.pin = ChatLoomTextBubble.Check(image: badge, frame: CGRect(origin: CGPoint(x: 8, y: 8), size: badge.backingSize))
            let liveStatus = store.watch("\(identity(parent.id))/live/\(video.fileId.namespace)_\(video.fileId.id)", key: key,
                                         status: chatMessageFileStatus(context: context, message: parent, file: video) |> map { Status($0) },
                                         fetches: liveFetches(video, parent: parent, parameters: parameters, context: context))
            if case .Local? = liveStatus?.authentic {
                let source = livePrefix + [store.scope, identity(parent.id), "\(video.fileId.namespace)_\(video.fileId.id)"].joined(separator: "/")
                let reference = FileMediaReference.message(message: MessageReference(parent), media: video)
                store.registerPlayer(ChatLoomVisualPlayerConfig(source: source, file: video, reference: reference, postbox: account.postbox, corners: corners,
                                                                fill: true, protected: parameters.isProtected, mode: .live), key: key)
                let fitted = blur ? dimensions.aspectFitted(size) : size
                let scale = System.backingScale
                cell.live = Player(source: source, frame: CGRect(x: floorToScreenPixels(scale, (size.width - fitted.width) / 2),
                                                                 y: floorToScreenPixels(scale, (size.height - fitted.height) / 2),
                                                                 width: fitted.width, height: fitted.height))
            }
        }

        if let file, file.isVideo, size.height > accessoryMinHeight, let status {
            let maxWidth = size.width - 10
            let isStreamable = !parent.flags.contains(.Unsent) && !parent.flags.contains(.Failed) && file.isStreamable && !isHLS
            let isCompact = parent.groupingKey != nil || file.isAnimated || size.width < 200 || isHLS
            if let player = cell.player {
                if let playerStatus = store.playerStatus(player.source) {
                    if case .playing = playerStatus.status { store.tick(key) }
                    var isBuffering = false
                    if case .buffering = playerStatus.status, current?.authentic != .Local { isBuffering = true }
                    cell.accessory = accessory(file: file, parent: parent, status: .Local, width: maxWidth, controls: isStreamable,
                                               compact: isCompact, player: playerStatus, buffering: isBuffering)
                }
            } else {
                cell.accessory = accessory(file: file, parent: parent, status: status.authentic, width: maxWidth, controls: isStreamable, compact: isCompact)
            }
        }

        if isSpoiler, isSensitive {
            cell.sensitive = sensitive(in: size)
        }
        return cell
    }

    public static func previewCell(_ preview: TelegramMediaImage, arguments: TransformImageArguments, parent: Message, frame: CGRect, index: Int,
                                    account: Account, key: Int, store: ChatLoomVisualStore) -> Cell? {
        guard ChatLoomDrawnRecord.validRect(frame) else { return nil }
        let reference = ImageMediaReference.standalone(media: preview)
        let name = ChatLoomVisualStore.prefix + [store.scope, identity(parent.id), "paid", "\(index)", "\(Double(frame.width))x\(Double(frame.height))",
                                                cornersKey(arguments.corners)].joined(separator: "/")
        let spec = Image(name: name, media: preview, arguments: arguments, positionFlags: nil, signal: { _ in
            chatMessagePhoto(account: account, imageReference: reference, scale: System.backingScale)
        }, cacheable: false)
        store.register(spec, key: key)
        return Cell(frame: frame, image: spec, imageFrame: CGRect(origin: .zero, size: frame.size), clip: clip(arguments.corners), protected: false,
                    spoiler: true, pin: nil, progress: nil, diameter: singleProgressDiameter, message: parent.id)
    }

    public static func makeCompact(_ item: some ChatDrawnVisualRow, key: Int, store: ChatLoomVisualStore, textOffset: CGFloat) -> Self? {
        guard let message = item.message else { return nil }
        let cells = item.visualCells
        let paid = item.paidLayout
        let backdrop = item.backdrop
        let chrome = item.visualChrome
        let geometry = item.geometry
        let grouped = cells.count > 1
        var result = Self(kind: grouped ? .album : .single, backdrop: backdrop)
        guard let outgoingFill = ChatLoomOutgoingFill.resolve(outgoing: backdrop != nil && !item.isIncoming, interaction: item.chatInteraction, presentation: item.presentation) else { return nil }
        result.fillMode = outgoingFill.mode
        if outgoingFill.isGradient { result.families.insert(.gradient) }
        if let item = item as? any ChatDrawnWidgetMediaRow {
            result.widget = Widget(source: item.drawnWidgetSourcePrefix + String(key), frame: geometry.media, key: key,
                                   corners: clip(item.drawnWidgetCorners), notice: item.drawnWidgetNetworkNotice, noticeOrigin: item.drawnWidgetNetworkNoticeOrigin)
        }
        store.touch(key)
        for (index, entry) in cells.enumerated() {
            let ordinal = cells[..<index].filter { $0.message.stableId == entry.message.stableId }.count
            guard let cell = mediaCell(entry.media, parent: entry.message, frame: entry.frame, flags: entry.position,
                                       parameters: entry.parameters, grouped: grouped && paid == nil, groupWidth: geometry.media.width,
                                       isPaid: paid != nil, context: item.context, key: key, store: store, list: !item.isBubbled, ordinal: ordinal),
                  result.append(cell) else { return nil }
        }
        result.pill = item.pill
        if !chrome.isEmpty {
            result.chrome = chrome
            result.extras.regions += chrome.regions
            result.families.formUnion(chrome.families)
        }
        item.addVisualMarkup(to: &result)
        if let paid {
            let content = geometry.media
            for (index, preview) in paid.previews.enumerated() {
                guard let cell = previewCell(preview.image, arguments: preview.arguments, parent: message, frame: preview.rect.offsetBy(dx: content.minX, dy: content.minY),
                                             index: index, account: item.context.account, key: key, store: store) else { return nil }
                result.cells.append(cell)
            }
            func add(_ suffix: String, _ text: ChatDrawnSelectableText, at origin: CGPoint) -> Bool {
                guard let used = ChatLoomTextBubble.textFamilies(text), ChatLoomDrawnRecord.validRect(CGRect(origin: origin, size: text.layoutSize)) else { return false }
                result.families.formUnion(used)
                result.extras.parts.append(.init(suffix: suffix, text: .init(text, drawingSize: text.layoutSize, origin: origin)))
                return true
            }
            if let overlay = paid.overlay {
                result.plates.append(Plate(frame: overlay.frame, radius: overlay.radius, ultra: overlay.unlock,
                                           color: overlay.unlock ? .clear : item.presentation.blurServiceColor))
                guard add(overlay.unlock ? "u" : "pb", overlay.text, at: overlay.textOrigin) else { return nil }
                result.regions.append(Region(kind: overlay.unlock ? .unlock : .badge, frame: overlay.frame, message: message.id, index: 0))
            }
        }
        if let author = item.visualAuthor { result.texts.append(author) }
        let stamp = chrome.stamp
        if !geometry.date.isEmpty {
            let dateOrigin = geometry.date.origin.offsetBy(dx: stamp.minX - geometry.stamp.minX, dy: 0)
            result.extras.parts.append(.init(suffix: "d", text: .init(item.date, drawingSize: geometry.date.size, origin: dateOrigin)))
        }
        result.extras.marks = item.statusMarks
        if let frame = geometry.caption?.offsetBy(dx: textOffset, dy: 0), let id = item.captionMessage?.id {
            result.regions.append(.init(kind: .caption, frame: frame, message: id, index: 0))
            if let caption = item.caption {
                result.extras.parts.append(.init(suffix: "t", text: .init(caption, drawingSize: frame.size, origin: frame.origin)))
                result.texts.append(.init(frame: frame, layout: caption, role: .caption, selectable: true))
            } else if let captionLayout = item.captionLayout {
                let parts = captionLayout.parts(origin: frame.origin, prefix: "")
                result.extras.parts += parts
                result.texts += parts.map {
                    .init(frame: CGRect(origin: $0.text.origin, size: $0.text.fold?.size ?? $0.text.drawingSize),
                          layout: $0.text.layout, role: .caption, selectable: true)
                }
            }
            if let captionLayout = item.captionLayout, !captionLayout.families.isEmpty {
                let runs = captionLayout.runs(origin: frame.origin, prefix: "", unfoldedPart: "t")
                result.extras.textRuns += runs
                result.extras.regions += runs.map { (region: $0.region, frame: $0.frame) }
                result.families.formUnion(captionLayout.families)
            }
        }
        if item.pill != nil {
            result.regions.append(.init(kind: .status, frame: geometry.stamp, message: message.id, index: 0))
        }
        if !geometry.date.isEmpty {
            result.texts.append(.init(frame: stamp, layout: item.date, role: .time, selectable: false))
        }
        if let rect = item.visualReactionsFrame {
            guard ChatLoomDrawnRecord.validRect(rect) else { return nil }
            result.extras.regions.append((.reactions, rect))
            result.families.insert(.reactions)
        }
        result.appendCellRegions()
        return result
    }

    public mutating func append(_ cell: Cell) -> Bool {
        let index = cells.count
        cells.append(cell)
        if let accessory = cell.accessory {
            guard addText("a\(index)", accessory.text, at: accessory.textOrigin, in: accessory.frame, of: cell, updatesImmediately: true) else { return false }
        }
        if let sensitive = cell.sensitive {
            guard addText("s\(index)", sensitive.text, at: sensitive.textOrigin, in: sensitive.frame, of: cell) else { return false }
        }
        return true
    }

    private mutating func addText(_ suffix: String, _ layout: TelegramTextLayout, at textOrigin: CGPoint, in frame: CGRect, of cell: Cell,
                                  updatesImmediately: Bool = false) -> Bool {
        guard ChatLoomTextBubble.textFamilies(layout) != nil else { return false }
        let origin = CGPoint(x: cell.frame.minX + frame.minX + textOrigin.x, y: cell.frame.minY + frame.minY + textOrigin.y)
        extras.parts.append(.init(suffix: suffix, text: .init(layout, drawingSize: layout.layoutSize, origin: origin), updatesImmediately: updatesImmediately))
        return true
    }

    public static func standalone(_ media: Media, parent: Message, size: CGSize, flags: PlatformCorners?, parameters: ChatMediaLayoutParameters,
                                  context: any AccountContextProtocol, key: Int, store: ChatLoomVisualStore) -> Self? {
        let frame = CGRect(origin: .zero, size: size)
        var result = Self(kind: .single)
        store.touch(key)
        let cell: Cell?
        if let map = media as? TelegramMediaMap, let parameters = parameters as? ChatMediaMapLayoutParameters {
            cell = mapCell(map: map, parameters: parameters, flags: flags, account: context.account, parent: parent, frame: frame, key: key, store: store)
        } else {
            cell = mediaCell(media, parent: parent, frame: frame, flags: flags, parameters: parameters, grouped: false,
                             groupWidth: size.width, isPaid: false, context: context, key: key, store: store, ordinal: 0)
        }
        guard let cell, result.append(cell) else { return nil }
        result.appendCellRegions()
        return result
    }

    public mutating func appendCellRegions() {
        for (index, cell) in cells.enumerated() {
            regions.append(Region(kind: .media, frame: cell.frame, message: cell.message, index: index,
                                  usesAuthenticInteractionStatus: cell.usesAuthenticInteractionStatus,
                                  visibleMediaFrame: cell.visibleMediaFrame?.offsetBy(dx: cell.frame.minX, dy: cell.frame.minY)))
            if cell.progress != nil {
                regions.append(Region(kind: .progress, frame: cell.progressFrame.offsetBy(dx: cell.frame.minX, dy: cell.frame.minY),
                                      message: cell.message, index: index, usesAuthenticInteractionStatus: cell.usesAuthenticInteractionStatus))
            }
            if let accessory = cell.accessory {
                let origin = CGPoint(x: cell.frame.minX + accessory.frame.minX, y: cell.frame.minY + accessory.frame.minY)
                if let download = accessory.downloadFrame {
                    regions.append(Region(kind: .download, frame: download.offsetBy(dx: origin.x, dy: origin.y),
                                                 message: cell.message, index: index))
                }
                if let ring = accessory.ring {
                    regions.append(Region(kind: .cancel, frame: ring.offsetBy(dx: origin.x, dy: origin.y), message: cell.message, index: index))
                }
            }
        }
    }

    public func countdownValue(_ countdown: Countdown, outer: CGFloat) -> Value {
        let pie = countdown.pie(outer: outer)
        return .record(LoomRecord(shape: Self.countdownShape, values: [
            ChatLoomDrawnRecord.color(countdown.background), ChatLoomDrawnRecord.number(countdown.border),
            .double(countdown.duration), ChatLoomDrawnRecord.number(countdown.fraction),
            ChatLoomDrawnRecord.color(countdown.foreground), ChatLoomDrawnRecord.number(pie.diameter),
            ChatLoomDrawnRecord.number(pie.offset), ChatLoomDrawnRecord.number(pie.diameter),
            ChatLoomDrawnRecord.number(countdown.frame.width), ChatLoomDrawnRecord.number(countdown.frame.minX),
            ChatLoomDrawnRecord.number(countdown.frame.minY)
        ]))
    }

    public func admit(key: Int, prefix: String, palette: Int, registry: LoomHostText, images: ChatLoomBubbleImages, shape: ChatLoomBubbleShape,
               store: ChatLoomVisualStore, remainingEntries: Int, remainingCost: Int,
               observeAdmission: ((Int) -> Void)?) -> ChatLoomTextBubble.Admission {
        var links: [String: ChatLoomTextBubble.Link] = [:]
        guard let batch = ChatLoomTextBubble.hostParts(extras.parts, prefix: prefix, palette: palette, families: families,
                                                        links: &links) else { return .unsupported }
        return ChatLoomAdmittedTexts.withAdmission(batch, in: registry, remainingEntries: remainingEntries,
                                                    remainingCost: remainingCost, observeAdmission: observeAdmission) { admitted in
            var pictures: [LoomPixelImage] = []
            if let backdrop {
                guard let pair = backdrop.images else { return .unsupported }
                pictures += [pair.fill, pair.mask]
            }
            let markStart = pictures.count
            pictures += extras.marks.map(\.image)
            let pinIndices = cells.map { cell in cell.pin.map { pictures.place($0.image) } }
            let downloadIndices = cells.map { cell in cell.accessory?.download.map { pictures.place($0.image) } }
            let sensitiveIndices = cells.map { cell in cell.sensitive.map { pictures.place($0.icon.image) } }
            let iconIndices = cells.map { cell in cell.progressIcon.map { pictures.place($0) } }
            guard let names = images.admit(pictures) else { return .imagesRejected }
            guard let attachedChrome = ChatLoomDrawnRowChrome.admitAttachment(chrome, key: key, prefix: prefix, palette: palette,
                                                                             images: images, body: admitted, links: &links) else { return .unsupported }

            guard let spans = admitted.makeSpans() else { return .generationRejected }
            let partValues = zip(extras.parts, spans).compactMap { part, span -> Value? in
                part.suffix.hasPrefix("~") ? nil : .record(LoomRecord(shape: Self.partShape, values: [
                    part.text.flags, .bool(part.updatesImmediately), .string(part.suffix), span,
                    ChatLoomDrawnRecord.number(part.text.origin.x), ChatLoomDrawnRecord.number(part.text.origin.y)
                ]))
            }
            let (markValues, boxValues) = extras.decorationValues(names: names, markStart: markStart)
            let cellValues = cells.enumerated().map { index, cell -> Value in
                let pinIndex = pinIndices[index]
                let progress = cell.progress
                let player: Value = cell.player.map { media -> Value in
                    ChatLoomDrawnRecord.media(media.source, frame: media.frame)
                } ?? .null
                let accessory: Value = cell.accessory.map { badge -> Value in
                    badge.value(at: badge.frame, downloadName: downloadIndices[index].map { names[$0] })
                } ?? .null
                let sensitive: Value = cell.sensitive.map { pill -> Value in
                    .record(LoomRecord(shape: Self.sensitiveShape, values: [
                        ChatLoomDrawnRecord.number(pill.frame.height), ChatLoomDrawnRecord.number(pill.icon.frame.height),
                        ChatLoomDrawnRecord.number(pill.icon.frame.width), ChatLoomDrawnRecord.number(pill.icon.frame.minX),
                        ChatLoomDrawnRecord.number(pill.icon.frame.minY), sensitiveIndices[index].map { .string(names[$0]) } ?? .string(""),
                        ChatLoomDrawnRecord.number(pill.frame.width), ChatLoomDrawnRecord.number(pill.frame.minX),
                        ChatLoomDrawnRecord.number(pill.frame.minY)
                    ]))
                } ?? .null
                let progressFrame = cell.progressFrame
                let pin: Value
                if let mark = cell.pin, let pinIndex {
                    pin = ChatLoomDrawnRecord.mark(names[pinIndex], frame: mark.frame)
                } else {
                    pin = .null
                }
                let cellKey = store.cellKey(cell.image.name)
                if cell.image.rowScoped, cell.isStill {
                    return .record(LoomRecord(shape: Self.stillCellShape, values: [
                        ChatLoomDrawnRecord.number(cell.frame.height), .string(cell.image.name), .string(cellKey),
                        .bool(true), ChatLoomDrawnRecord.number(cell.frame.width),
                        ChatLoomDrawnRecord.number(cell.frame.minX), ChatLoomDrawnRecord.number(cell.frame.minY)
                    ]))
                }
                return .record(LoomRecord(shape: Self.cellShape, values: [
                    accessory, ChatLoomDrawnRecord.number(cell.clip[2]), ChatLoomDrawnRecord.number(cell.clip[3]),
                    ChatLoomDrawnRecord.number(cell.frame.height), ChatLoomDrawnRecord.number(cell.imageFrame.height),
                    .string(cell.image.name), ChatLoomDrawnRecord.number(cell.imageFrame.width),
                    ChatLoomDrawnRecord.number(cell.imageFrame.minX), ChatLoomDrawnRecord.number(cell.imageFrame.minY),
                    .string(cellKey), cell.live.map { ChatLoomDrawnRecord.media($0.source, frame: $0.frame) } ?? .null,
                    ChatLoomDrawnRecord.color(Self.progressBackground), .bool(cell.protected),
                    ChatLoomDrawnRecord.number(cell.diameter), iconIndices[index].map { .string(names[$0]) } ?? .string(""),
                    pin, player, ChatLoomDrawnRecord.number(progress?.value ?? 0),
                    .string(progress?.state ?? ""), ChatLoomDrawnRecord.number(progressFrame.minX), ChatLoomDrawnRecord.number(progressFrame.minY),
                    sensitive, .bool(cell.spoiler), ChatLoomDrawnRecord.number(cell.clip[0]),
                    cell.countdown.map { countdownValue($0, outer: cell.countdownOuter) } ?? .null,
                    ChatLoomDrawnRecord.number(cell.clip[1]), ChatLoomDrawnRecord.number(cell.frame.width),
                    ChatLoomDrawnRecord.number(cell.frame.minX), ChatLoomDrawnRecord.number(cell.frame.minY)
                ]))
            }
            let pillValue = pill?.value ?? .null
            let backdropValue: Value = backdrop.map {
                ChatLoomDrawnRecord.backdrop($0, fill: names[0], mask: names[1], direct: shape == .direct, fillMode: fillMode)
            } ?? .null
            let plateValues = plates.map { plate -> Value in
                .record(LoomRecord(shape: Self.plateShape, values: [
                    ChatLoomDrawnRecord.color(plate.color), ChatLoomDrawnRecord.number(plate.frame.height),
                    ChatLoomDrawnRecord.number(plate.radius), .bool(plate.ultra),
                    ChatLoomDrawnRecord.number(plate.frame.width), ChatLoomDrawnRecord.number(plate.frame.minX),
                    ChatLoomDrawnRecord.number(plate.frame.minY)
                ]))
            }
            let timerValues = timers.map { countdownValue($0.countdown, outer: $0.outer) }
            let widgetValue: Value = widget.map { widget in
                let number = ChatLoomDrawnRecord.number
                return .record(LoomRecord(shape: Self.widgetShape, values: [
                    number(widget.corners[2]), number(widget.corners[3]), number(widget.frame.height), .int(widget.key),
                    widget.notice.map(Value.string) ?? .null, number(widget.noticeOrigin.x), number(widget.noticeOrigin.y), .string(widget.source),
                    number(widget.corners[0]), number(widget.corners[1]), number(widget.frame.width), number(widget.frame.minX), number(widget.frame.minY)
                ]))
            } ?? .null
            let value = Value.record(LoomRecord(shape: Self.rowShape, values: [
                backdropValue, .list(boxValues), .list(cellValues), attachedChrome.value, .string(kind.rawValue),
                .list(markValues), extras.rich.isEmpty ? .null : ChatLoomDrawnElement.values(extras.rich, names: [String]()[...], key: key),
                extras.rich.isEmpty ? .null : .list(spans), .list(partValues), pillValue, .list(plateValues),
                .list(timerValues), .bool(true), widgetValue
            ]))
            store.commit(key: key, regions: regions)
            var registered = admitted.registered(value, chrome: attachedChrome, links: links, regions: extras.regions, families: families)
            registered.textRuns = extras.textRuns
            registered.texts = drawnTexts
            registered.anchors = extras.anchors
            return .registered(registered)
        }
    }

    public init(kind: Kind, backdrop: ChatLoomBubbleBackdrop? = nil) {
        self.kind = kind
        self.backdrop = backdrop
    }
}

public final class ChatLoomVisualStore: LoomImageSource {
    public static let prefix = "chatvisual:"
    public static let volatileMark = "~"
    public static let pruneThreshold = 64
    public static let progressInterval: TimeInterval = 0.25
    public static let videoProgressInterval: TimeInterval = 0.25
    public static let playerInterval: TimeInterval = 0.5
    public static let playerPrefix = "chatvideo:"

    private final class Watch {
        var key: Int
        var status: ChatLoomVisualBubble.Status?
        var starting = true
        let statusDisposable = MetaDisposable()
        let fetchDisposables = DisposableSet()

        init(key: Int) {
            self.key = key
        }

        deinit {
            statusDisposable.dispose()
            fetchDisposables.dispose()
        }
    }

    private final class Load {
        let disposable = MetaDisposable()
        var generation = 0

        deinit {
            disposable.dispose()
        }
    }

    private final class Flight {
        let disposable = MetaDisposable()
        private var waiters: [Int: (LoomPixelImage) -> Void] = [:]
        private var next = 0
        private(set) var latest: LoomPixelImage?

        func add(_ waiter: @escaping (LoomPixelImage) -> Void) -> Int {
            next += 1
            waiters[next] = waiter
            return next
        }

        func remove(_ id: Int) -> Bool {
            waiters[id] = nil
            return waiters.isEmpty
        }

        func deliver(_ image: LoomPixelImage) {
            latest = image
            for waiter in waiters.values { waiter(image) }
        }

        deinit {
            disposable.dispose()
        }
    }

    private static var flights: [PhotoCacheKeyEntry: Flight] = [:]

    public let scope = UUID().uuidString
    public weak var displayView: LoomView?
    private weak var owner: ChatLoomDrawnRows?
    private var fallback: LoomImageSource?
    private var refresh: ((Set<Int>) -> Void)?
    private var specs: [String: ChatLoomVisualBubble.Image] = [:]
    private var namesByKey: [Int: Set<String>] = [:]
    private var watches: [String: Watch] = [:]
    private var pending: Set<Int> = []
    private var scheduled = false
    private var pruneScheduled = false
    private var throttled: Set<Int> = []
    private var pendingVideoProgress: Set<Int> = []
    private var playerThrottled: Set<Int> = []
    private var players: [String: ChatLoomVisualPlayerConfig] = [:]
    private var playerKeys: [String: Int] = [:]
    private var playerStatuses: [String: MediaPlayerStatus] = [:]
    private var playing: Set<String> = []
    private let layers = NSHashTable<ChatLoomVisualPlayerLayer>.weakObjects()
    private var ticking: Set<Int> = []
    private var ticker: Foundation.Timer?
    private var timerOrigins: [Int: (item: ObjectIdentifier, time: Double, start: Double)] = [:]
    public private(set) var regions: [Int: [ChatLoomVisualBubble.Region]] = [:]

    public init(owner: ChatLoomDrawnRows?) {
        self.owner = owner
    }

    public func attach(fallback: LoomImageSource?) -> LoomImageSource {
        if fallback !== self { self.fallback = fallback }
        return self
    }

    public func attach(refresh: @escaping (Set<Int>) -> Void) {
        self.refresh = refresh
    }

    public func inlineMedia(_ id: String, size: CGSize, tint: LoomColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }

    public func register(_ spec: ChatLoomVisualBubble.Image, key: Int) {
        if spec.rowScoped, let names = namesByKey[key], !names.contains(spec.name) {
            let identity = contentIdentity(spec.name)
            for stale in names where specs[stale]?.rowScoped == true && contentIdentity(stale) == identity {
                specs[stale] = nil
                namesByKey[key]?.remove(stale)
            }
        }
        specs[spec.name] = spec
        namesByKey[key, default: []].insert(spec.name)
    }

    fileprivate func commit(key: Int, regions: [ChatLoomVisualBubble.Region]) {
        self.regions[key] = regions
    }

    public func watch(_ id: String, key: Int, updatesVideoProgress: Bool = false,
               status: @autoclosure () -> Signal<ChatLoomVisualBubble.Status, NoError>,
               fetches: @autoclosure () -> [() -> Disposable]) -> ChatLoomVisualBubble.Status? {
        if let current = watches[id] {
            current.key = key
            return current.status
        }
        let watch = Watch(key: key)
        watches[id] = watch
        watch.statusDisposable.set((status() |> deliverOnMainQueue).start(next: { [weak self, weak watch] value in
            guard let self, let watch, watch.status != value else { return }
            let previous = watch.status
            watch.status = value
            if case .Local = value.authentic, let owner = self.owner { ChatDrawnRowsHooks.shared.resourceIsLocal(owner, id) }
            if !watch.starting { self.changed(watch.key, from: previous, to: value, updatesVideoProgress: updatesVideoProgress) }
        }))
        watch.starting = false
        for fetch in fetches() {
            watch.fetchDisposables.add(fetch())
        }
        return watch.status
    }

    public func status(_ id: String) -> ChatLoomVisualBubble.Status? {
        watches[id]?.status
    }

    public func registerPlayer(_ config: ChatLoomVisualPlayerConfig, key: Int) {
        players[config.source] = config
        playerKeys[config.source] = key
    }

    public func playerConfig(_ source: String) -> ChatLoomVisualPlayerConfig? {
        players[source]
    }

    public func playerStatus(_ source: String) -> MediaPlayerStatus? {
        playerStatuses[source]
    }

    public func playerChanged(_ source: String, status: MediaPlayerStatus) {
        let previous = playerStatuses[source]
        playerStatuses[source] = status
        guard let key = playerKeys[source] else { return }
        if previous == nil {
            schedule(key)
            return
        }
        guard !playerThrottled.contains(key) else { return }
        playerThrottled.insert(key)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.playerInterval) { [weak self] in
            guard let self, self.playerThrottled.remove(key) != nil else { return }
            self.schedule(key)
        }
    }

    public static func hostsLayer(_ source: String) -> Bool {
        source.hasPrefix(playerPrefix) || source.hasPrefix(ChatLoomVisualBubble.livePrefix)
    }

    public func hostedLayer(source: String) -> LoomHostedLayer? {
        guard let config = players[source] else { return nil }
        return ChatLoomVisualPlayerLayer(store: self, config: config)
    }

    public func track(_ layer: ChatLoomVisualPlayerLayer) {
        layers.add(layer)
    }

    public func pointerMoved() {
        guard layers.count != 0, TelegramUtilsHooks.shared.isLite(.gif) || TelegramUtilsHooks.shared.isLite(.video) else { return }
        for layer in layers.allObjects where layer.requiresHover { layer.refreshPlayback() }
    }

    public func playerPlaying(_ source: String, _ value: Bool, requiresHover: Bool) {
        let changed = value ? playing.insert(source).inserted : playing.remove(source) != nil
        guard let config = players[source], let key = playerKeys[source],
              config.lite != requiresHover || (changed && requiresHover) else { return }
        schedule(key)
    }

    public func isPlaying(_ source: String) -> Bool {
        playing.contains(source)
    }

    public func timerOrigin(_ key: Int, item: ObjectIdentifier, start: Double) -> (time: Double, start: Double) {
        if let current = timerOrigins[key], current.item == item {
            return (current.time, current.start)
        }
        let origin = (item: item, time: CFAbsoluteTimeGetCurrent(), start: start)
        timerOrigins[key] = origin
        return (origin.time, origin.start)
    }

    public func tick(_ key: Int) {
        ticking.insert(key)
        guard ticker == nil else { return }
        let ticker = Foundation.Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            self?.fireTicks()
        }
        RunLoop.main.add(ticker, forMode: .common)
        self.ticker = ticker
    }

    private func fireTicks() {
        let live = owner?.realizedKeys ?? []
        let keys = ticking.intersection(live)
        ticking.removeAll()
        if keys.isEmpty {
            ticker?.invalidate()
            ticker = nil
            return
        }
        refresh?(keys)
    }

    deinit {
        ticker?.invalidate()
    }

    public func touch(_: Int) {
        guard !pruneScheduled, watches.count + namesByKey.count > Self.pruneThreshold else { return }
        pruneScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.prune()
        }
    }

    private func prune() {
        pruneScheduled = false
        guard let owner else { return }
        let live = owner.realizedKeys
        watches = watches.filter { live.contains($0.value.key) }
        throttled.formIntersection(live)
        playerThrottled.formIntersection(live)
        for (source, rowKey) in playerKeys where !live.contains(rowKey) {
            playerKeys[source] = nil
            players[source] = nil
            playerStatuses[source] = nil
            playing.remove(source)
        }
        timerOrigins = timerOrigins.filter { live.contains($0.key) }
        for (stale, names) in namesByKey where !live.contains(stale) {
            for name in names { specs[name] = nil }
            namesByKey[stale] = nil
            regions[stale] = nil
        }
    }

    public static func phase(_ status: MediaResourceStatus?) -> Int {
        switch status {
        case nil: return 0
        case .Local?: return 1
        case .Remote?: return 2
        case .Fetching?: return 3
        case .Paused?: return 4
        }
    }

    private func changed(_ key: Int, from previous: ChatLoomVisualBubble.Status?, to next: ChatLoomVisualBubble.Status, updatesVideoProgress: Bool) {
        if Self.phase(previous?.display) != Self.phase(next.display) || Self.phase(previous?.authentic) != Self.phase(next.authentic) {
            schedule(key)
            return
        }
        if updatesVideoProgress, case .Fetching = next.authentic {
            let needsRefresh = pendingVideoProgress.isEmpty
            pendingVideoProgress.insert(key)
            if needsRefresh {
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.videoProgressInterval) { [weak self] in
                    guard let self else { return }
                    for key in self.pendingVideoProgress { self.schedule(key) }
                    self.pendingVideoProgress.removeAll(keepingCapacity: true)
                }
            }
            return
        }
        guard !throttled.contains(key) else { return }
        throttled.insert(key)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.progressInterval) { [weak self] in
            guard let self, self.throttled.remove(key) != nil else { return }
            self.schedule(key)
        }
    }

    private func schedule(_ key: Int) {
        pending.insert(key)
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.scheduled = false
            let keys = self.pending
            self.pending.removeAll()
            let live = self.owner?.realizedKeys ?? []
            let visible = keys.intersection(live)
            if !visible.isEmpty { self.refresh?(visible) }
        }
    }

    public func handles(_ name: String) -> Bool {
        name.hasPrefix(Self.prefix) || fallback?.handles(name) == true
    }

    public func contentIdentity(_ name: String) -> String {
        guard name.hasPrefix(Self.prefix) else { return fallback?.contentIdentity(name) ?? name }
        return name.split(separator: "/", omittingEmptySubsequences: false)
            .filter { !Self.isSizeComponent($0) && !$0.hasPrefix(Self.volatileMark) }
            .joined(separator: "/")
    }

    public func cellKey(_ name: String) -> String {
        contentIdentity(name.hasSuffix("/spoiler") ? String(name.dropLast("/spoiler".count)) : name)
    }

    private static func isSizeComponent(_ part: Substring) -> Bool {
        let sides = part.split(separator: "x", omittingEmptySubsequences: false)
        return sides.count == 2 && sides.allSatisfy { Double($0) != nil }
    }

    public func appliesTransforms(_ name: String) -> Bool {
        name.hasPrefix(Self.prefix) || fallback?.appliesTransforms(name) == true
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions,
                   update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(Self.prefix) else {
            guard let fallback else { return nil }
            return fallback.appliesTransforms(name)
                ? fallback.loadImage(name, size: size, scale: scale, options: options, update: update)
                : fallback.loadImage(name, size: size, scale: scale, update: update)
        }
        return loadImage(name, size: size, scale: scale, update: update)
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(Self.prefix) else { return fallback?.loadImage(name, size: size, scale: scale, update: update) }
        guard let spec = specs[name] else {
            update(nil, false)
            return nil
        }
        let media = spec.media
        let arguments = spec.arguments
        let positionFlags = spec.positionFlags?.rawValue
        let cacheable = spec.cacheable
        var cached: TransformImageResult?
        if cacheable {
            _ = cachedMedia(media: media, arguments: arguments, scale: scale, positionFlags: positionFlags).start(next: { cached = $0 })
        }
        var shown = false
        if let result = cached, let image = result.image {
            update(image, false)
            noteDisplayed(image)
            shown = true
            if result.highQuality { return LoomImageRequest {} }
        }
        let signal = spec.signal(scale) |> mapToSignal { data -> Signal<TransformImageResult?, NoError> in
            ChatLoomVisualStore.render(data, arguments: arguments)
        }
        guard cacheable else {
            let load = Load()
            load.generation += 1
            let generation = load.generation
            load.disposable.set((signal |> deliverOnMainQueue).start(next: { [weak load] result in
                guard let load, load.generation == generation, let result, let image = result.image else { return }
                update(image, shown)
                shown = true
            }))
            return LoomImageRequest {
                load.generation += 1
                load.disposable.dispose()
            }
        }
        let key = PhotoCacheKeyEntry.media(media, arguments, scale, positionFlags)
        let flight: Flight
        if let current = Self.flights[key] {
            flight = current
        } else {
            flight = Flight()
            Self.flights[key] = flight
            flight.disposable.set((signal |> deliverOnMainQueue).start(next: { [weak flight] result in
                guard let flight, let result, let image = result.image else { return }
                cacheMedia(result, media: media, arguments: arguments, scale: scale, positionFlags: positionFlags)
                flight.deliver(image)
            }, completed: { [weak flight] in
                guard let flight, Self.flights[key] === flight else { return }
                Self.flights[key] = nil
            }))
        }
        if let latest = flight.latest, latest !== cached?.image {
            update(latest, shown)
            noteDisplayed(latest)
            shown = true
        }
        let waiter = flight.add { [weak self] image in
            update(image, shown)
            shown = true
            self?.noteDisplayed(image)
        }
        return LoomImageRequest { [weak flight] in
            guard let flight, flight.remove(waiter) else { return }
            flight.disposable.dispose()
            if Self.flights[key] === flight { Self.flights[key] = nil }
        }
    }

    private func noteDisplayed(_ image: LoomPixelImage) {
        guard let view = displayView, view.window != nil else { return }
        LoomScopedImageCache.noteDisplayed(image, in: view)
    }

    public static func render(_ data: ImageDataTransformation, arguments: TransformImageArguments) -> Signal<TransformImageResult?, NoError> {
        ChatLoomBubbleImages.render(data, arguments: arguments) { draw in
            Queue.concurrentDefaultQueue().async(draw)
        }
    }
}

extension ChatLoomVisualBubble {
    public var drawnTexts: [ChatLoomDrawnText] {
        texts.filter { $0.role != .time } + (chrome?.texts ?? []).filter { $0.role != .time } + texts.filter { $0.role == .time }
    }
}

extension ChatLoomVisualBubble {
    public static func mapCell(map: TelegramMediaMap, parameters: ChatMediaMapLayoutParameters, flags: PlatformCorners?,
                        account: Account, parent: Message, frame: CGRect, key: Int, store: ChatLoomVisualStore) -> Cell? {
        guard let resource = parameters.resource as? MapSnapshotMediaResource, ChatLoomDrawnRecord.validRect(frame) else { return nil }
        let arguments = parameters.arguments
        let imageFrame = CGRect(origin: .zero, size: arguments.imageSize)
        guard ChatLoomDrawnRecord.validRect(imageFrame) else { return nil }
        let mask = flags.map { Self.clip(.chatMedia($0, bubble: parameters.bubbleCorners())) } ?? [0, 0, 0, 0]
        let name = ChatLoomVisualStore.prefix + [store.scope, slot(parent.stableId, ordinal: 0), volatile(identity(parent.id)), "map", "\(map.latitude)_\(map.longitude)",
                                                "\(Double(imageFrame.width))x\(Double(imageFrame.height))", cornersKey(arguments.corners)].joined(separator: "/")
        let spec = Image(name: name, media: map, arguments: arguments, positionFlags: flags, signal: { _ in
            chatMapSnapshotImage(account: account, resource: resource)
        })
        store.register(spec, key: key)
        let icon = theme.icons[.chatMapPin]
        let pin = ChatLoomTextBubble.Check(image: icon, frame: imageFrame.roundedCenter(icon.backingSize))
        return Cell(frame: frame, image: spec, imageFrame: imageFrame, clip: mask, protected: false, spoiler: false, pin: pin, progress: nil,
                    diameter: singleProgressDiameter, message: parent.id)
    }
}
