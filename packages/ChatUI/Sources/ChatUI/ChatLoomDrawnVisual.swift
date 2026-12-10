import AVFoundation
import Cocoa
import TelegramContext
import ChatHistoryModel
import InAppSettings
import InlineStickerLayer
import LoomCore
import LoomUI
import MessageUtils
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMedia
import TelegramMediaResources
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import HostedRows
import TGUIKit

struct ChatLoomVisualBubble {
    enum Kind: String {
        case single
        case album
        case map
        case paid
    }

    struct Countdown {
        let frame: CGRect
        let background: NSColor
        let foreground: NSColor
        let border: CGFloat
        let fraction: CGFloat
        let duration: TimeInterval

        func pie(outer: CGFloat) -> (diameter: CGFloat, offset: CGFloat) {
            let radius = frame.width / 2 - outer
            return (radius, (frame.width - radius) / 2)
        }
    }

    struct DrawnText {
        enum Role: String {
            case caption
            case name
            case forward
            case badge
            case time
        }

        let frame: CGRect
        let layout: ChatDrawnSelectableText
        let role: Role
        let selectable: Bool
    }

    struct Plate {
        let frame: CGRect
        let radius: CGFloat
        let ultra: Bool
        let color: NSColor
    }

    struct Status: Equatable {
        let display: MediaResourceStatus
        let authentic: MediaResourceStatus

        init(_ display: MediaResourceStatus, _ authentic: MediaResourceStatus) {
            self.display = display
            self.authentic = authentic
        }

        init(_ both: MediaResourceStatus) {
            self.init(both, both)
        }
    }

    struct Player {
        let source: String
        let frame: CGRect
    }

    struct Widget {
        let source: String
        let frame: CGRect
        let key: Int
        let corners: [CGFloat]
        let notice: String?
        let noticeOrigin: CGPoint
    }

    struct Accessory {
        private static let shape = LoomShape.of(sorted: ["bf", "blur", "bx", "by", "c", "dh", "di", "digits", "dw", "dx", "dy", "h", "r", "ring", "rp", "rx", "ry", "w", "x", "y"])

        let frame: CGRect
        let radius: CGFloat
        let blur: Bool
        let color: NSColor
        let text: TextViewLayout
        let textOrigin: CGPoint
        let download: ChatLoomTextBubble.Check?
        let downloadFrame: CGRect?
        let ring: CGRect?
        let ringValue: CGFloat
        let buffering: CGRect?
        var digits: [Value] = []

        func value(at frame: CGRect, downloadName: String?) -> Value {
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

    struct Sensitive {
        let frame: CGRect
        let icon: ChatLoomTextBubble.Check
        let text: TextViewLayout
        let textOrigin: CGPoint
    }

    struct Image {
        let name: String
        let media: Media
        let arguments: TransformImageArguments
        let positionFlags: LayoutPositionFlags?
        let signal: (CGFloat) -> Signal<ImageDataTransformation, NoError>
        var cacheable: Bool = true
        var rowScoped: Bool = false
    }

    struct Progress: Equatable {
        let state: String
        let value: CGFloat
    }

    struct Cell {
        let frame: CGRect
        let image: Image
        let imageFrame: CGRect
        let clip: [CGFloat]
        let protected: Bool
        let spoiler: Bool
        var pin: ChatLoomTextBubble.Check?
        let progress: Progress?
        let diameter: CGFloat
        let message: MessageId
        var player: Player? = nil
        var accessory: Accessory? = nil
        var sensitive: Sensitive? = nil
        var live: Player? = nil
        var countdown: Countdown? = nil
        var countdownOuter: CGFloat = 0
        var progressIcon: CGImage? = nil
        var usesAuthenticInteractionStatus = false

        var progressFrame: CGRect {
            CGRect(x: round((frame.width - diameter) / 2), y: round((frame.height - diameter) / 2), width: diameter, height: diameter)
        }

        var isStill: Bool {
            progress == nil && !protected && !spoiler && pin == nil && player == nil && accessory == nil && sensitive == nil && live == nil
                && countdown == nil && imageFrame == CGRect(origin: .zero, size: frame.size) && clip.allSatisfy { $0 == 0 }
        }
    }

    struct Pill {
        let frame: CGRect
        let blur: Bool
        let color: NSColor
    }

    struct Region: Equatable {
        enum Kind: String {
            case media
            case progress
            case status
            case caption
            case download
            case cancel
            case unlock
            case badge
        }

        let kind: Kind
        let frame: CGRect
        let message: MessageId?
        let index: Int
        var usesAuthenticInteractionStatus = false

        func hasSameTarget(as other: Self) -> Bool {
            kind == other.kind && frame == other.frame && message == other.message && index == other.index
        }
    }

    static let progressBackground = NSColor.blackTransparent
    static let singleProgressDiameter: CGFloat = 40
    static let groupedProgressDiameter: CGFloat = 30
    static let venueTextInset: CGFloat = 70
    static let accessoryOrigin = CGPoint(x: 8, y: 8)
    static let accessoryMinHeight: CGFloat = 80
    static let sensitiveHeight: CGFloat = 30
    static let usesChrome = true
    static let livePrefix = "chatlive:"
    static let liveTimerSize: CGFloat = 25
    static let liveTimerOuter: CGFloat = 5
    static let liveTimerBorder: CGFloat = 2
    static let secretTimerOuter: CGFloat = 3

    let kind: Kind
    var backdrop: ChatLoomBubbleBackdrop?
    let bubbleFrame: CGRect
    var fillMode: String = ChatLoomTextBubble.stretchFill
    var cells: [Cell] = []
    var pill: Pill?
    var widget: Widget?
    var extras = ChatLoomTextBubble.Extras()
    var regions: [Region] = []
    var families: ChatLoomBubbleFamilies = [.visual]
    var chrome: ChatLoomDrawnRowChrome?
    var plates: [Plate] = []
    var timers: [(countdown: Countdown, outer: CGFloat)] = []
    var texts: [DrawnText] = []

    static func isCandidate(_ row: HostedRowItem) -> Bool {
        return row is ChatCompactLocationItem
    }

    static func progress(_ status: MediaResourceStatus?, sentGrouped: Bool = false) -> Progress? {
        progress(status.map { Status($0) }, isVideo: false, grouped: false, sentGrouped: sentGrouped)
    }

    static func progress(_ status: Status?, isVideo: Bool, grouped: Bool, sentGrouped: Bool) -> Progress? {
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

    static func cellFlags(_ position: LayoutPositionFlags, isBubbled: Bool, hasBubble: Bool, hasCaption: Bool, hasComments: Bool,
                          invertMedia: Bool, hasUpsideSomething: Bool) -> LayoutPositionFlags {
        var flags: LayoutPositionFlags = isBubbled ? position : []
        if hasBubble {
            if hasCaption || hasComments, !invertMedia {
                flags.remove(.bottom)
            }
            if hasUpsideSomething || invertMedia {
                flags.remove(.top)
            }
        }
        return flags
    }

    static func clip(_ corners: ImageCorners) -> [CGFloat] {
        [corners.topLeft.corner, corners.topRight.corner, corners.bottomLeft.corner, corners.bottomRight.corner]
    }

    @inline(__always)
    static func valid(_ rect: CGRect) -> Bool {
        ChatLoomDrawnRecord.validRect(rect)
    }

    private static let countdownShape = LoomShape.of(sorted: ["bg", "bw", "d", "f", "fg", "lw", "po", "pw", "w", "x", "y"])
    private static let partShape = LoomShape.of(sorted: ["f", "immediate", "k", "s", "x", "y"])
    private static let sensitiveShape = LoomShape.of(sorted: ["h", "ih", "iw", "ix", "iy", "n", "w", "x", "y"])
    private static let stillCellShape = LoomShape.of(sorted: ["h", "img", "k", "still", "w", "x", "y"])
    private static let cellShape = LoomShape.of(sorted: ["acc", "bl", "br", "h", "ih", "img", "iw", "ix", "iy", "k", "live", "pb", "pc", "pd", "pi", "pin", "player", "pp", "protectedImage", "ps", "px", "py", "sens", "sp", "tl", "tm", "tr", "w", "x", "y"])
    private static let pillShape = LoomShape.of(sorted: ["blur", "c", "h", "r", "w", "x", "y"])
    private static let plateShape = LoomShape.of(sorted: ["c", "h", "r", "ultra", "w", "x", "y"])
    private static let widgetShape = LoomShape.of(sorted: ["bl", "br", "h", "k", "notice", "nx", "ny", "s", "tl", "tr", "w", "x", "y"])
    private static let rowShape = LoomShape.of(sorted: ["bd", "boxes", "cells", "chrome", "kind", "marks", "mk", "mkt", "parts", "pill", "plates", "timers", "vm", "widget"])

    static func identity(_ id: MessageId) -> String {
        "\(id.peerId.toInt64())_\(id.namespace)_\(id.id)"
    }

    static func slot(_ stableId: UInt32, ordinal: Int) -> String {
        "\(stableId).\(ordinal)"
    }

    static func volatile(_ part: String) -> String {
        ChatLoomVisualStore.volatileMark + part
    }

    static func mediaName(scope: String, stableId: UInt32, ordinal: Int, message: MessageId, mediaKey: String, size: CGSize, corners: String, blur: Bool) -> String {
        ChatLoomVisualStore.prefix + [scope, slot(stableId, ordinal: ordinal), volatile(identity(message)), volatile(mediaKey),
                                      "\(Double(size.width))x\(Double(size.height))", corners, blur ? "b" : "f"].joined(separator: "/")
    }

    private static func cornersKey(_ corners: ImageCorners) -> String {
        clip(corners).map { "\(Double($0))" }.joined(separator: ",")
    }

    static func supports(_ media: Media) -> Bool {
        if media is TelegramMediaImage {
            return true
        }
        if let file = media as? TelegramMediaFile {
            return file.isVideo && !file.isInstantVideo && !file.probablySticker
                && ChatLayoutUtils.contentNode(for: file) == ChatInteractiveContentView.self
        }
        return false
    }

    private static func statusSignal(_ media: Media, parent: Message, parameters: ChatMediaLayoutParameters,
                                     context: any AccountContextProtocol) -> Signal<Status, NoError> {
        let account = context.account
        let unsent = parent.flags.contains(.Unsent) && !parent.flags.contains(.Failed)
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

    static func fetches(_ media: Media, parent: Message, parameters: ChatMediaLayoutParameters,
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
        let automatic: Bool
        if LockdownContentPolicy.restrictsAutomaticMedia {
            automatic = LockdownContentPolicy.trusts(parent) && parameters.automaticDownloadFunc(parent)
        } else {
            automatic = parameters.automaticDownloadFunc(parent)
        }
        guard automatic, !LockdownContentPolicy.restrictsAutomaticMedia else { return [] }
        return [{
            messageMediaFileInteractiveFetched(context: context, messageId: parent.id, messageReference: MessageReference(parent),
                                               file: video, userInitiated: false).start()
        }]
    }

    static func allowsAutoplay(secret: Bool, timeout: Int32?) -> Bool {
        !secret && (timeout.map { $0 > 60 } ?? true)
    }

    static func mediaCell(_ media: Media, parent: Message, frame: CGRect, flags: LayoutPositionFlags?,
                                  parameters: ChatMediaLayoutParameters, grouped: Bool, groupWidth: CGFloat, isPaid: Bool, context: any AccountContextProtocol,
                                  key: Int, store: ChatLoomVisualStore, list: Bool = false, ordinal: Int = 0) -> Cell? {
        guard supports(media), valid(frame) else { return nil }
        let account = context.account
        let image = media as? TelegramMediaImage
        let file = media as? TelegramMediaFile
        let secret = parent.containsSecretMedia
        let autoremove = parent.autoremoveAttribute
        let lite = file.map { $0.isAnimated ? TelegramUtilsHooks.shared.isLite(.gif) : TelegramUtilsHooks.shared.isLite(.video) } ?? false
        let isSensitive = parent.isSensitiveContent(platform: "ios", contentSettings: context.contentSettings) && !context.contentConfig.sensitiveContentEnabled
        let isSpoiler = (parent.isMediaSpoilered || parameters.forceSpoiler || isSensitive) && !parameters.isRevealed
        guard !isSpoiler || parameters.payAmount == nil else { return nil }
        let isStory = parent.media.first is TelegramMediaStory
        let isHLS = file.map { isHLSVideo(file: $0) } ?? false

        let size = frame.size
        let blur = parent.groupingKey == nil && parameters.fillContent != true
        let corners = ImageCorners.chatMedia(flags, bubble: parameters.bubbleCorners(), inner: .cornerRadius)
        let dimensions: CGSize
        if let image {
            dimensions = image.representationForDisplayAtSize(PixelDimensions(size))?.dimensions.size ?? size
        } else if let cover = file?.videoCover {
            dimensions = cover.representationForDisplayAtSize(PixelDimensions(size))?.dimensions.size ?? size
        } else {
            dimensions = file?.dimensions?.size ?? size
        }
        let arguments = TransformImageArguments(corners: corners, imageSize: blur ? dimensions.aspectFitted(size) : dimensions.aspectFilled(size),
                                                boundingSize: size, intrinsicInsets: NSEdgeInsets(), resizeMode: blur ? .blurBackground : .none)
        let mediaKey = image.map { "\($0.imageId.namespace)_\($0.imageId.id)" } ?? file.map { "\($0.fileId.namespace)_\($0.fileId.id)" } ?? "m"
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
            let spoilerArguments = TransformImageArguments(corners: ImageCorners(), imageSize: size, boundingSize: size, intrinsicInsets: NSEdgeInsets())
            spec = Image(name: base + "/spoiler", media: preview, arguments: spoilerArguments, positionFlags: nil, signal: { scale in
                chatSecretPhoto(account: account, imageReference: reference, scale: scale)
            }, rowScoped: list)
        } else if secret, let image {
            let reference = ImageMediaReference.message(message: MessageReference(parent), media: image)
            spec = Image(name: base + "/secret", media: image, arguments: arguments, positionFlags: flags, signal: { scale in
                chatSecretPhoto(account: account, imageReference: reference, scale: scale)
            }, rowScoped: list)
        } else if secret, let file {
            let reference = FileMediaReference.message(message: MessageReference(parent), media: file)
            spec = Image(name: base + "/secret", media: file, arguments: arguments, positionFlags: flags, signal: { scale in
                chatSecretMessageVideo(account: account, fileReference: reference, scale: scale)
            }, rowScoped: list)
        } else if let image {
            let reference = ImageMediaReference.message(message: MessageReference(parent), media: image)
            spec = Image(name: base, media: image, arguments: arguments, positionFlags: flags, signal: { scale in
                chatMessagePhoto(account: account, imageReference: reference, scale: scale)
            }, rowScoped: list)
        } else if let file {
            let reference = FileMediaReference.message(message: MessageReference(parent), media: file)
            spec = Image(name: base, media: file, arguments: arguments, positionFlags: flags, signal: { scale in
                chatMessageVideo(account: account, fileReference: reference, scale: scale)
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
        var icon: CGImage?
        if secret, case .Local? = status?.display, shown != nil || image != nil {
            shown = Progress(state: "icon", value: 0)
            icon = grouped ? theme.icons.chatSecretThumbSmall : theme.icons.chatSecretThumb
        }
        var countdown: Countdown?
        if let autoremove, autoremove.timeout <= 60, let begin = autoremove.countdownBeginTime {
            shown = nil
            icon = nil
            let now = CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970
            let remaining = TimeInterval(begin + autoremove.timeout) - (now + 1)
            let side = diameter
            countdown = Countdown(frame: CGRect(x: round((size.width - side) / 2), y: round((size.height - side) / 2), width: side, height: side),
                                  background: theme.colors.blackTransparent, foreground: .white, border: 0,
                                  fraction: CGFloat(max(0, min(1, remaining / Double(autoremove.timeout)))), duration: 1)
            store.tick(key)
        }

        var cell = Cell(frame: frame, image: spec, imageFrame: CGRect(origin: .zero, size: size), clip: isSpoiler ? clip(corners) : [0, 0, 0, 0],
                        protected: !isSpoiler && parameters.isProtected, spoiler: isSpoiler, pin: nil,
                        progress: shown, diameter: diameter, message: parent.id)
        cell.usesAuthenticInteractionStatus = autoplay && lite && !isHLS && !isSpoiler && !secret && !isPaid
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
            let badge = theme.icons.livePhotoBadge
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
                    let text = accessoryText(file: file, status: .Local, player: playerStatus, maxWidth: maxWidth, parent: parent)
                    cell.accessory = accessory(text: text, maxWidth: maxWidth, status: .Local, isStreamable: isStreamable, isCompact: isCompact,
                                               isBuffering: isBuffering, scale: System.backingScale)
                }
            } else {
                let text = accessoryText(file: file, status: status.authentic, player: nil, maxWidth: maxWidth, parent: parent)
                cell.accessory = accessory(text: text, maxWidth: maxWidth, status: status.authentic, isStreamable: isStreamable, isCompact: isCompact,
                                           isBuffering: false, scale: System.backingScale)
            }
        }

        if isSpoiler, isSensitive {
            cell.sensitive = sensitive(in: size)
        }
        return cell
    }

    static func previewCell(_ preview: TelegramMediaImage, arguments: TransformImageArguments, parent: Message, frame: CGRect, index: Int,
                                    account: Account, key: Int, store: ChatLoomVisualStore) -> Cell? {
        guard valid(frame) else { return nil }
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

    static func makeCompact(_ item: ChatHistoryMessageRow, key: Int, store: ChatLoomVisualStore, textOffset: CGFloat) -> Self? {
        guard let message = item.message, let layout = item.visualLayout else { return nil }
        let geometry = layout.geometry
        let grouped = layout.cells.count > 1
        var result = Self(kind: grouped ? .album : .single, backdrop: layout.backdrop, bubbleFrame: geometry.bubble)
        guard let outgoingFill = ChatLoomOutgoingFill.resolve(outgoing: layout.backdrop != nil && !item.isIncoming, interaction: item.chatInteraction, presentation: item.presentation) else { return nil }
        result.backdrop = outgoingFill.apply(result.backdrop)
        result.fillMode = outgoingFill.mode
        if outgoingFill.isGradient { result.families.insert(.gradient) }
        if let item = item as? ChatCompactWidgetMediaItem {
            result.widget = Widget(source: ChatCompactWidgetMediaItem.sourcePrefix + String(key), frame: geometry.media, key: key,
                                   corners: clip(item.widgetCorners), notice: item.networkNotice, noticeOrigin: item.networkNoticeOrigin)
        }
        store.touch(key)
        for (index, entry) in layout.cells.enumerated() {
            let ordinal = layout.cells[..<index].filter { $0.message.stableId == entry.message.stableId }.count
            guard let cell = mediaCell(entry.media, parent: entry.message, frame: entry.frame, flags: entry.position,
                                       parameters: entry.parameters, grouped: grouped && layout.paid == nil, groupWidth: geometry.media.width,
                                       isPaid: layout.paid != nil, context: item.context, key: key, store: store, list: !item.isBubbled, ordinal: ordinal) else { return nil }
            result.cells.append(cell)
            if let accessory = cell.accessory {
                let origin = CGPoint(x: cell.frame.minX + accessory.frame.minX + accessory.textOrigin.x,
                                     y: cell.frame.minY + accessory.frame.minY + accessory.textOrigin.y)
                guard ChatLoomTextBubble.textFamilies(accessory.text) != nil else { return nil }
                result.extras.parts.append(.init(suffix: "a\(index)", text: .init(accessory.text, drawingSize: accessory.text.layoutSize, origin: origin),
                                                 updatesImmediately: true))
            }
            if let sensitive = cell.sensitive {
                let origin = CGPoint(x: cell.frame.minX + sensitive.frame.minX + sensitive.textOrigin.x,
                                     y: cell.frame.minY + sensitive.frame.minY + sensitive.textOrigin.y)
                guard ChatLoomTextBubble.textFamilies(sensitive.text) != nil else { return nil }
                result.extras.parts.append(.init(suffix: "s\(index)", text: .init(sensitive.text, drawingSize: sensitive.text.layoutSize, origin: origin)))
            }
        }
        result.pill = layout.pill
        if let chrome = layout.chrome ?? (item as? ChatCompactMediaChromeRow)?.drawnMediaChrome, !chrome.isEmpty {
            result.chrome = chrome
            result.extras.regions += chrome.regions
            result.families.formUnion(chrome.families)
        }
        if let media = item as? ChatCompactMediaItem, let markup = media.markup {
            var families = result.families
            var extras = result.extras
            if ChatCompactChrome.addMarkup(markup, origin: media.markupOrigin, outer: media.listChrome == nil ? 12 : .cornerRadius, families: &families,
                                           extras: &extras, pressable: true) {
                result.families = families
                result.extras = extras
            }
        }
        if let paid = layout.paid {
            let content = geometry.media
            for (index, preview) in paid.previews.enumerated() {
                guard let cell = previewCell(preview.image, arguments: preview.arguments, parent: message, frame: preview.rect.offsetBy(dx: content.minX, dy: content.minY),
                                             index: index, account: item.context.account, key: key, store: store) else { return nil }
                result.cells.append(cell)
            }
            func add(_ suffix: String, _ text: TextViewLayout, at origin: CGPoint) -> Bool {
                guard let used = ChatLoomTextBubble.textFamilies(text), valid(CGRect(origin: origin, size: text.layoutSize)) else { return false }
                result.families.formUnion(used)
                result.extras.parts.append(.init(suffix: suffix, text: .init(text, drawingSize: text.layoutSize, origin: origin)))
                return true
            }
            if let text = paid.unlock {
                let size = CGSize(width: text.layoutSize.width + 20, height: 30)
                let frame = CGRect(x: content.minX + round((content.width - size.width) / 2), y: content.minY + round((content.height - size.height) / 2),
                                   width: size.width, height: size.height)
                result.plates.append(Plate(frame: frame, radius: 15, ultra: true, color: .clear))
                guard add("u", text, at: CGPoint(x: frame.minX + 10, y: frame.minY + round((size.height - text.layoutSize.height) / 2))) else { return nil }
                result.regions.append(Region(kind: .unlock, frame: frame, message: message.id, index: 0))
            }
            if let text = paid.badge {
                let size = CGSize(width: text.layoutSize.width + 12, height: text.layoutSize.height + 4)
                let frame = CGRect(x: content.maxX - size.width - 5, y: content.minY + 5, width: size.width, height: size.height)
                result.plates.append(Plate(frame: frame, radius: size.height / 2, ultra: false, color: item.presentation.blurServiceColor))
                guard add("pb", text, at: CGPoint(x: frame.minX + round((size.width - text.layoutSize.width) / 2),
                                                  y: frame.minY + round((size.height - text.layoutSize.height) / 2))) else { return nil }
                result.regions.append(Region(kind: .badge, frame: frame, message: message.id, index: 0))
            }
        }
        if let author = layout.author {
            result.texts.append(.init(frame: author.frame, layout: author.author, role: .name, selectable: false))
        }
        let stamp = layout.chrome?.stamp ?? geometry.stamp
        if !geometry.date.isEmpty {
            let dateOrigin = geometry.date.origin.offsetBy(dx: stamp.minX - geometry.stamp.minX, dy: 0)
            result.extras.parts.append(.init(suffix: "d", text: .init(layout.date, drawingSize: geometry.date.size, origin: dateOrigin)))
        }
        result.extras.marks = layout.marks
        if let frame = geometry.caption?.offsetBy(dx: textOffset, dy: 0), let id = layout.captionMessageId {
            result.regions.append(.init(kind: .caption, frame: frame, message: id, index: 0))
            if let caption = layout.caption {
                result.extras.parts.append(.init(suffix: "t", text: .init(caption, drawingSize: frame.size, origin: frame.origin)))
                result.texts.append(.init(frame: frame, layout: caption, role: .caption, selectable: true))
            } else if let captionLayout = layout.captionLayout {
                let parts = captionLayout.parts(origin: frame.origin)
                result.extras.parts += parts
                result.texts += parts.map {
                    .init(frame: CGRect(origin: $0.text.origin, size: $0.text.fold?.size ?? $0.text.drawingSize),
                          layout: $0.text.layout, role: .caption, selectable: true)
                }
            }
            if let captionLayout = layout.captionLayout, !captionLayout.families.isEmpty {
                let runs = captionLayout.runs(origin: frame.origin)
                result.extras.textRuns += runs
                result.extras.regions += runs.map { (region: $0.region, frame: $0.frame) }
                result.families.formUnion(captionLayout.families)
            }
        }
        if layout.pill != nil {
            result.regions.append(.init(kind: .status, frame: geometry.stamp, message: message.id, index: 0))
        }
        if !geometry.date.isEmpty {
            result.texts.append(.init(frame: stamp, layout: layout.date, role: .time, selectable: false))
        }
        if let rect = (item as? ChatCompactMediaHostedRow)?.reactionsFrame, (item as? ChatReactionsRow)?.reactionsLayout != nil {
            guard valid(rect) else { return nil }
            result.extras.reactions = rect
            result.extras.regions.append((.reactions, rect))
            result.families.insert(.reactions)
        }
        result.appendCellRegions()
        return result
    }

    mutating func appendCellRegions() {
        for (index, cell) in cells.enumerated() {
            regions.append(Region(kind: .media, frame: cell.frame, message: cell.message, index: index,
                                  usesAuthenticInteractionStatus: cell.usesAuthenticInteractionStatus))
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

    func countdownValue(_ countdown: Countdown, outer: CGFloat) -> Value {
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

    func admit(key: Int, prefix: String, palette: Int, registry: LoomHostText, images: ChatLoomBubbleImages, shape: ChatLoomBubbleShape,
               store: ChatLoomVisualStore, remainingEntries: Int, remainingCost: Int,
               observeAdmission: ((Int) -> Void)?) -> ChatLoomTextBubble.Admission {
        let textUse = families.intersection([.links, .entities, .richText])
        var links: [String: ChatLoomTextBubble.Link] = [:]
        let batch = extras.parts.compactMap { part -> (id: String, layout: LoomHostTextLayout)? in
            let id = "\(prefix).\(part.suffix)"
            let table: (ranges: [(range: NSRange, target: String)], values: [String: ChatLoomTextBubble.Link])
            if textUse.contains(.links) {
                table = ChatLoomTextBubble.links(part.text.layout, prefix: id)
            } else {
                table = ([], [:])
            }
            guard let layout = ChatLoomTextBubble.hostLayout(part.text.layout, drawingSize: part.text.drawingSize, paletteIdentity: palette,
                                                             families: textUse, links: table.ranges, fold: part.text.fold) else { return nil }
            links.merge(table.values) { current, _ in current }
            return (id: id, layout: layout)
        }
        guard batch.count == extras.parts.count else { return .unsupported }
        let admitted: ChatLoomAdmittedTexts
        switch ChatLoomAdmittedTexts.admit(batch, in: registry, remainingEntries: remainingEntries, remainingCost: remainingCost,
                                           observeAdmission: observeAdmission) {
        case let .success(result): admitted = result
        case let .failure(failure): return failure.admission
        }
        var committed = false
        defer {
            if !committed { admitted.unregister(from: registry) }
        }
        let cost = admitted.cost

        var pictures: [CGImage] = []
        if let backdrop { pictures += [backdrop.fill, backdrop.mask] }
        let markStart = pictures.count
        pictures += extras.marks.map(\.image)
        let barIndices = extras.boxes.map { box in box.bar.map { bar -> Int in pictures.append(bar.image); return pictures.count - 1 } }
        let pinIndices = cells.map { cell in cell.pin.map { pin -> Int in pictures.append(pin.image); return pictures.count - 1 } }
        let downloadIndices = cells.map { cell in cell.accessory?.download.map { download -> Int in pictures.append(download.image); return pictures.count - 1 } }
        let sensitiveIndices = cells.map { cell in cell.sensitive.map { sensitive -> Int in pictures.append(sensitive.icon.image); return pictures.count - 1 } }
        let iconIndices = cells.map { cell in cell.progressIcon.map { icon -> Int in pictures.append(icon); return pictures.count - 1 } }
        guard let names = images.admit(pictures) else { return .imagesRejected }
        var chromeValue: Value = .null
        var chromeRegistrations: [ChatLoomTextBubble.Registration] = []
        var chromeCost = 0
        if let chrome {
            guard let admittedChrome = chrome.admit(key: key, prefix: "\(prefix).c", palette: palette, registry: registry, images: images,
                                                    remainingEntries: remainingEntries - batch.count, remainingCost: remainingCost - cost) else { return .unsupported }
            chromeValue = admittedChrome.value
            chromeRegistrations = admittedChrome.registrations
            chromeCost = admittedChrome.cost
            links.merge(admittedChrome.links) { current, _ in current }
        }

        guard let spans = admitted.makeSpans() else { return .generationRejected }
        let partValues = zip(extras.parts, spans).compactMap { part, span -> Value? in
            part.suffix.hasPrefix("~") ? nil : .record(LoomRecord(shape: Self.partShape, values: [
                part.text.flags, .bool(part.updatesImmediately), .string(part.suffix), span,
                ChatLoomDrawnRecord.number(part.text.origin.x), ChatLoomDrawnRecord.number(part.text.origin.y)
            ]))
        }
        let markValues = extras.marks.enumerated().map { index, mark -> Value in
            ChatLoomDrawnRecord.mark(names[markStart + index], frame: mark.frame)
        }
        let boxValues = zip(extras.boxes, barIndices).map { box, barIndex -> Value in
            ChatLoomDrawnRecord.box(frame: box.frame, color: box.color, radius: box.radius,
                                    barName: barIndex.map { .string(names[$0]) } ?? .null, barFrame: box.bar?.frame ?? .zero)
        }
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
            let protectedImage: Value = cell.protected ? ChatLoomVisualStore.protectedImageSource(cell.image.name) : .null
            return .record(LoomRecord(shape: Self.cellShape, values: [
                accessory, ChatLoomDrawnRecord.number(cell.clip[2]), ChatLoomDrawnRecord.number(cell.clip[3]),
                ChatLoomDrawnRecord.number(cell.frame.height), ChatLoomDrawnRecord.number(cell.imageFrame.height),
                .string(cell.image.name), ChatLoomDrawnRecord.number(cell.imageFrame.width),
                ChatLoomDrawnRecord.number(cell.imageFrame.minX), ChatLoomDrawnRecord.number(cell.imageFrame.minY),
                .string(cellKey), cell.live.map { ChatLoomDrawnRecord.media($0.source, frame: $0.frame) } ?? .null,
                ChatLoomDrawnRecord.color(Self.progressBackground), .bool(cell.protected),
                ChatLoomDrawnRecord.number(cell.diameter), iconIndices[index].map { .string(names[$0]) } ?? .string(""),
                pin, player, ChatLoomDrawnRecord.number(progress?.value ?? 0),
                protectedImage,
                .string(progress?.state ?? ""), ChatLoomDrawnRecord.number(progressFrame.minX), ChatLoomDrawnRecord.number(progressFrame.minY),
                sensitive, .bool(cell.spoiler), ChatLoomDrawnRecord.number(cell.clip[0]),
                cell.countdown.map { countdownValue($0, outer: cell.countdownOuter) } ?? .null,
                ChatLoomDrawnRecord.number(cell.clip[1]), ChatLoomDrawnRecord.number(cell.frame.width),
                ChatLoomDrawnRecord.number(cell.frame.minX), ChatLoomDrawnRecord.number(cell.frame.minY)
            ]))
        }
        let pillValue: Value = pill.map { pill in
            .record(LoomRecord(shape: Self.pillShape, values: [
                .bool(pill.blur), ChatLoomDrawnRecord.color(pill.color), ChatLoomDrawnRecord.number(pill.frame.height),
                ChatLoomDrawnRecord.number(pill.frame.height / 2), ChatLoomDrawnRecord.number(pill.frame.width),
                ChatLoomDrawnRecord.number(pill.frame.minX), ChatLoomDrawnRecord.number(pill.frame.minY)
            ]))
        } ?? .null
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
            backdropValue, .list(boxValues), .list(cellValues), chromeValue, .string(kind.rawValue),
            .list(markValues), extras.rich.isEmpty ? .null : ChatLoomDrawnElement.values(extras.rich, names: [String]()[...], key: key),
            extras.rich.isEmpty ? .null : .list(spans), .list(partValues), pillValue, .list(plateValues),
            .list(timerValues), .bool(true), widgetValue
        ]))
        let registrations = admitted.registrations(appending: chromeRegistrations)
        store.commit(key: key, regions: regions, texts: texts)
        committed = true
        var registered = ChatLoomTextBubble.Registered(verificationSnapshot: nil, value: value, registrations: registrations, cost: cost + chromeCost,
                                                       links: links, regions: extras.regions, families: families, textRuns: extras.textRuns)
        registered.texts = drawnTexts
        registered.anchors = extras.anchors
        return .registered(registered)
    }
}

@available(macOS 10.15, *)
private final class ChatLoomProtectedImageLayer: LoomHostedLayer {
    private static let conversionQueue = DispatchQueue(label: "org.telegram.chat-protected-image", qos: .userInitiated)

    private let displayLayer = CaptureProtectedContentLayer()
    private weak var store: ChatLoomVisualStore?
    private let imageName: String
    private var request: LoomImageRequest?
    private var conversion: DispatchWorkItem?
    private var size: CGSize = .zero
    private var scale: CGFloat = 0
    private var requestGeneration = 0
    private var frameGeneration = 0

    var layer: CALayer { displayLayer }

    init(store: ChatLoomVisualStore, imageName: String) {
        self.store = store
        self.imageName = imageName
        displayLayer.preventsCapture = true
        displayLayer.videoGravity = .resize
    }

    deinit {
        conversion?.cancel()
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard self.size != size || self.scale != scale else { return }
        self.size = size
        self.scale = scale
        requestGeneration += 1
        let generation = requestGeneration
        request?.cancel()
        request = nil
        conversion?.cancel()
        conversion = nil
        guard size.width > 0, size.height > 0 else { return }

        request = store?.loadImage(imageName, size: size, scale: scale) { [weak self] image, _ in
            guard let self, let image, self.requestGeneration == generation else { return }
            self.enqueue(image, requestGeneration: generation)
        }
    }

    private func enqueue(_ image: CGImage, requestGeneration: Int) {
        frameGeneration += 1
        let frameGeneration = self.frameGeneration
        conversion?.cancel()
        let work = DispatchWorkItem { [weak self] in
            let sample = image.cmSampleBuffer
            LoomImagePipeline.onMain { [weak self] in
                guard let self, self.requestGeneration == requestGeneration, self.frameGeneration == frameGeneration else { return }
                self.conversion = nil
                guard let sample else { return }
                if #available(macOS 14.0, *) {
                    let renderer = self.displayLayer.sampleBufferRenderer
                    renderer.flush()
                    renderer.enqueue(sample)
                } else {
                    self.displayLayer.flush()
                    self.displayLayer.enqueue(sample)
                }
            }
        }
        conversion = work
        Self.conversionQueue.async(execute: work)
    }
}

final class ChatLoomVisualStore: LoomImageSource {
    static let prefix = "chatvisual:"
    static let volatileMark = "~"
    static let pruneThreshold = 64
    static let progressInterval: TimeInterval = 0.25
    static let videoProgressInterval: TimeInterval = 0.25
    static let playerInterval: TimeInterval = 0.5
    static let playerPrefix = "chatvideo:"
    static let protectedImagePrefix = "chatprotectedimage:"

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
        private var waiters: [Int: (CGImage) -> Void] = [:]
        private var next = 0
        private(set) var latest: CGImage?

        func add(_ waiter: @escaping (CGImage) -> Void) -> Int {
            next += 1
            waiters[next] = waiter
            return next
        }

        func remove(_ id: Int) -> Bool {
            waiters[id] = nil
            return waiters.isEmpty
        }

        func deliver(_ image: CGImage) {
            latest = image
            for waiter in waiters.values { waiter(image) }
        }

        deinit {
            disposable.dispose()
        }
    }

    private static var flights: [PhotoCacheKeyEntry: Flight] = [:]

    let scope = UUID().uuidString
    weak var displayView: NSView?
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
    private(set) var regions: [Int: [ChatLoomVisualBubble.Region]] = [:]
    private(set) var texts: [Int: [ChatLoomVisualBubble.DrawnText]] = [:]

    init(owner: ChatLoomDrawnRows?) {
        self.owner = owner
    }

    func attach(fallback: LoomImageSource?) -> LoomImageSource {
        if fallback !== self { self.fallback = fallback }
        return self
    }

    func attach(refresh: @escaping (Set<Int>) -> Void) {
        self.refresh = refresh
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }

    func spec(_ name: String) -> ChatLoomVisualBubble.Image? {
        specs[name]
    }

    func region(at point: CGPoint, key: Int) -> ChatLoomVisualBubble.Region? {
        regions[key]?.last(where: { $0.frame.contains(point) })
    }

    func register(_ spec: ChatLoomVisualBubble.Image, key: Int) {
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

    func commit(key: Int, regions: [ChatLoomVisualBubble.Region], texts: [ChatLoomVisualBubble.DrawnText] = []) {
        self.regions[key] = regions
        self.texts[key] = texts
    }

    func watch(_ id: String, key: Int, updatesVideoProgress: Bool = false,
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
            if case .Local = value.authentic { self.owner?.actionsState.resourceIsLocal(id) }
            if !watch.starting { self.changed(watch.key, from: previous, to: value, updatesVideoProgress: updatesVideoProgress) }
        }))
        watch.starting = false
        for fetch in fetches() {
            watch.fetchDisposables.add(fetch())
        }
        return watch.status
    }

    func status(_ id: String) -> ChatLoomVisualBubble.Status? {
        watches[id]?.status
    }

    func registerPlayer(_ config: ChatLoomVisualPlayerConfig, key: Int) {
        players[config.source] = config
        playerKeys[config.source] = key
    }

    func playerConfig(_ source: String) -> ChatLoomVisualPlayerConfig? {
        players[source]
    }

    func playerStatus(_ source: String) -> MediaPlayerStatus? {
        playerStatuses[source]
    }

    func playerChanged(_ source: String, status: MediaPlayerStatus) {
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

    static func protectedImageSource(_ name: String) -> Value {
        if #available(macOS 10.15, *) {
            return .string(protectedImagePrefix + name)
        }
        return .null
    }

    static func hostsLayer(_ source: String) -> Bool {
        source.hasPrefix(playerPrefix) || source.hasPrefix(ChatLoomVisualBubble.livePrefix) || source.hasPrefix(protectedImagePrefix)
    }

    func hostedLayer(source: String) -> LoomHostedLayer? {
        if #available(macOS 10.15, *), source.hasPrefix(Self.protectedImagePrefix) {
            let imageName = String(source.dropFirst(Self.protectedImagePrefix.count))
            guard specs[imageName] != nil else { return nil }
            return ChatLoomProtectedImageLayer(store: self, imageName: imageName)
        }
        guard let config = players[source] else { return nil }
        return ChatLoomVisualPlayerLayer(store: self, config: config)
    }

    func track(_ layer: ChatLoomVisualPlayerLayer) {
        layers.add(layer)
    }

    var playerLayers: [ChatLoomVisualPlayerLayer] {
        layers.allObjects
    }

    func pointerMoved() {
        guard layers.count != 0, TelegramUtilsHooks.shared.isLite(.gif) || TelegramUtilsHooks.shared.isLite(.video) else { return }
        for layer in layers.allObjects where layer.requiresHover { layer.refreshPlayback() }
    }

    func playerPlaying(_ source: String, _ value: Bool, requiresHover: Bool) {
        let changed = value ? playing.insert(source).inserted : playing.remove(source) != nil
        guard let config = players[source], let key = playerKeys[source],
              config.lite != requiresHover || (changed && requiresHover) else { return }
        schedule(key)
    }

    func isPlaying(_ source: String) -> Bool {
        playing.contains(source)
    }

    func timerOrigin(_ key: Int, item: ObjectIdentifier, start: Double) -> (time: Double, start: Double) {
        if let current = timerOrigins[key], current.item == item {
            return (current.time, current.start)
        }
        let origin = (item: item, time: CFAbsoluteTimeGetCurrent(), start: start)
        timerOrigins[key] = origin
        return (origin.time, origin.start)
    }

    func tick(_ key: Int) {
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

    func touch(_ key: Int) {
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
            texts[stale] = nil
        }
    }

    static func phase(_ status: MediaResourceStatus?) -> Int {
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

    func handles(_ name: String) -> Bool {
        name.hasPrefix(Self.prefix) || fallback?.handles(name) == true
    }

    func contentIdentity(_ name: String) -> String {
        guard name.hasPrefix(Self.prefix) else { return fallback?.contentIdentity(name) ?? name }
        return name.split(separator: "/", omittingEmptySubsequences: false)
            .filter { !Self.isSizeComponent($0) && !$0.hasPrefix(Self.volatileMark) }
            .joined(separator: "/")
    }

    func cellKey(_ name: String) -> String {
        contentIdentity(name.hasSuffix("/spoiler") ? String(name.dropLast("/spoiler".count)) : name)
    }

    private static func isSizeComponent(_ part: Substring) -> Bool {
        let sides = part.split(separator: "x", omittingEmptySubsequences: false)
        return sides.count == 2 && sides.allSatisfy { Double($0) != nil }
    }

    func appliesTransforms(_ name: String) -> Bool {
        name.hasPrefix(Self.prefix) || fallback?.appliesTransforms(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions,
                   update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(Self.prefix) else {
            guard let fallback else { return nil }
            return fallback.appliesTransforms(name)
                ? fallback.loadImage(name, size: size, scale: scale, options: options, update: update)
                : fallback.loadImage(name, size: size, scale: scale, update: update)
        }
        return loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(Self.prefix) else { return fallback?.loadImage(name, size: size, scale: scale, update: update) }
        guard let spec = specs[name] else {
            update(nil, false)
            return nil
        }
        let media = spec.media
        let arguments = spec.arguments
        let positionFlags = spec.positionFlags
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

    private func noteDisplayed(_ image: CGImage) {
        guard let view = displayView, view.window != nil else { return }
        ScopedImageCache.noteDisplayed(image, in: view)
    }

    static func render(_ data: ImageDataTransformation, arguments: TransformImageArguments) -> Signal<TransformImageResult?, NoError> {
        Signal { subscriber in
            let cancelled = Atomic(value: false)
            let draw = {
                Queue.concurrentDefaultQueue().async {
                    guard !cancelled.with({ $0 }) else { return }
                    var result: TransformImageResult?
                    if let context = data.execute(arguments, data.data) {
                        context.isContent = true
                        result = TransformImageResult(context.generateDisplayImage(), context.isHighQuality)
                    }
                    subscriber.putNext(result)
                    subscriber.putCompletion()
                }
            }
            if let prepare = data.prepare {
                prepare(arguments, data.data, draw)
            } else {
                draw()
            }
            return ActionDisposable {
                _ = cancelled.swap(true)
            }
        }
    }
}

extension ChatLoomVisualBubble {
    var drawnTexts: [ChatLoomDrawnText] {
        func role(_ role: DrawnText.Role) -> ChatLoomDrawnText.Role {
            switch role {
            case .caption: return .caption
            case .name: return .name
            case .forward: return .forward
            case .badge: return .badge
            case .time: return .time
            }
        }
        let own = texts.filter { $0.role != .time }.map { ChatLoomDrawnText(frame: $0.frame, layout: $0.layout, role: role($0.role), selectable: $0.selectable) }
        let chromeTexts = (chrome?.texts ?? []).filter { $0.role != .time }.map { ChatLoomDrawnText(frame: $0.frame, layout: $0.layout, role: .init($0.role), selectable: $0.selectable) }
        let time = texts.filter { $0.role == .time }.map { ChatLoomDrawnText(frame: $0.frame, layout: $0.layout, role: .time, selectable: false) }
        return own + chromeTexts + time
    }
}

extension ChatLoomVisualBubble {
    static func mapCell(map: TelegramMediaMap, parameters: ChatMediaMapLayoutParameters, flags: LayoutPositionFlags?,
                        account: Account, parent: Message, frame: CGRect, key: Int, store: ChatLoomVisualStore) -> Cell? {
        guard let resource = parameters.resource as? MapSnapshotMediaResource, valid(frame) else { return nil }
        let arguments = parameters.arguments
        let imageFrame = CGRect(origin: .zero, size: arguments.imageSize)
        guard valid(imageFrame) else { return nil }
        let mask = flags.map { Self.clip(.chatMedia($0, bubble: parameters.bubbleCorners())) } ?? [0, 0, 0, 0]
        let name = ChatLoomVisualStore.prefix + [store.scope, slot(parent.stableId, ordinal: 0), volatile(identity(parent.id)), "map", "\(map.latitude)_\(map.longitude)",
                                                "\(Double(imageFrame.width))x\(Double(imageFrame.height))", cornersKey(arguments.corners)].joined(separator: "/")
        let spec = Image(name: name, media: map, arguments: arguments, positionFlags: flags, signal: { _ in
            chatMapSnapshotImage(account: account, resource: resource)
        })
        store.register(spec, key: key)
        let icon = theme.icons.chatMapPin
        let iconSize = icon.backingSize
        let pin = ChatLoomTextBubble.Check(image: icon, frame: CGRect(x: round((imageFrame.width - iconSize.width) / 2),
                                                                      y: round((imageFrame.height - iconSize.height) / 2),
                                                                      width: iconSize.width, height: iconSize.height))
        return Cell(frame: frame, image: spec, imageFrame: imageFrame, clip: mask, protected: false, spoiler: false, pin: pin, progress: nil,
                    diameter: singleProgressDiameter, message: parent.id)
    }
}
