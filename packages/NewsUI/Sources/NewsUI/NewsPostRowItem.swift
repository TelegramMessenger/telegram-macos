import Cocoa
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMediaUtils
import MessageTextUtils
import AvatarUI
import PremiumStatusUI
import Localization
import LocalAnimations
import ColorPalette
import TelegramIconsTheme
import InlineStickerLayer
import RevealOptions

private func newsPostText(_ post: NewsPost, color: NSColor, mediaLabelColor: NSColor) -> NSAttributedString {
    let message = post.message
    let fontSize = theme.fontSize
    let attr = NSMutableAttributedString()
    guard !message.text.isEmpty else {
        let text = pullText(from: message, mediaViewType: .text).string as String
        _ = attr.append(string: text.replacingOccurrences(of: "\n", with: " "), color: mediaLabelColor, font: .normal(fontSize))
        return attr
    }
    _ = attr.append(string: message.text.replacingOccurrences(of: "\n", with: " "), color: color, font: .normal(fontSize))

    var entities: [MessageTextEntity] = []
    for attribute in message.attributes {
        if let attribute = attribute as? TextEntitiesMessageAttribute {
            entities = attribute.entities.filter { entity in
                switch entity.type {
                case .Spoiler, .CustomEmoji, .FormattedDate, .Strikethrough, .Underline:
                    return true
                default:
                    return false
                }
            }
        }
    }

    InlineStickerItem.apply(to: attr, associatedMedia: message.associatedMedia, entities: entities, isPremium: true, ignoreSpoiler: true)

    var formattedDates: [(NSRange, String, Int32, Bool)] = []
    for entity in entities {
        guard let range = attr.range.intersection(NSMakeRange(entity.range.lowerBound, entity.range.upperBound - entity.range.lowerBound)), range.length > 0 else {
            continue
        }
        switch entity.type {
        case .Strikethrough:
            attr.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
        case .Underline:
            attr.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
        case .Spoiler:
            attr.addAttribute(TextInputAttributes.spoiler, value: true as NSNumber, range: range)
        case let .FormattedDate(format, date):
            let text = formatDateTimeEntity(format: format ?? .full(timeFormat: .long, dateFormat: .long, dayOfWeek: false), date: date)
            let isRelative: Bool
            if case .relative = format {
                isRelative = true
            } else {
                isRelative = false
            }
            formattedDates.append((range, text, date, isRelative))
        default:
            break
        }
    }
    for (range, text, date, isRelative) in formattedDates.reversed() {
        var attributes = attr.attributes(at: range.location, effectiveRange: nil)
        attributes[TextInputAttributes.formattedDate] = TextViewFormattedDateData(text: text, date: date, isRelative: isRelative)
        if isRelative {
            attr.replaceCharacters(in: range, with: NSAttributedString(string: text, attributes: attributes))
        } else {
            attr.addAttributes(attributes, range: range)
        }
    }
    return attr
}

func newsTimeText(timestamp: Int32, now: Int32) -> String {
    let delta = max(0, now - timestamp)
    if delta == 0 {
        return strings().newsPostRowItemNow
    }
    if delta < 60 {
        return strings().newsPostRowItemSecondsOther(Int(delta))
    }
    if delta < 60 * 60 {
        return strings().newsPostRowItemMinutesOther(Int(delta / 60))
    }
    if delta < 24 * 60 * 60 {
        return strings().newsPostRowItemHoursOther(Int(delta / (60 * 60)))
    }
    if delta < 7 * 24 * 60 * 60 {
        return strings().newsPostRowItemDaysOther(Int(delta / (24 * 60 * 60)))
    }
    let formatter = DateFormatter()
    formatter.locale = appAppearance.locale
    formatter.setLocalizedDateFormatFromTemplate("MMMdd")
    return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(timestamp)))
}

enum NewsPostSwipeAction {
    case interesting
    case notInterested
}

struct NewsPostRowFeedback: Equatable {
    let swipes: Bool
    let fading: Bool
    let appearTime: Double?
}

struct NewsAlbumReadGeometry {
    private(set) var fullHeight: CGFloat = 0
    private(set) var visibleRanges: [Range<CGFloat>] = []
    var unmeasuredVisible = false

    var isVisible: Bool {
        return unmeasuredVisible || !visibleRanges.isEmpty
    }

    mutating func add(fullHeight: CGFloat, frame: CGRect?, viewport: CGRect) {
        defer { self.fullHeight += fullHeight }
        guard let frame else { return }
        let visible = frame.intersection(viewport)
        guard !visible.isEmpty, fullHeight > 0 else { return }
        let start = visible.minY - frame.minY
        let end = min(fullHeight, visible.maxY - frame.minY)
        if start < end {
            self.visibleRanges.append((self.fullHeight + start)..<(self.fullHeight + end))
        }
    }
}

final class NewsPostRowItem: TableRowItem {
    static let horizontalInset: CGFloat = 14
    static let verticalInset: CGFloat = 12
    static let avatarSize: CGFloat = 18
    static let thumbnailSize: CGFloat = 72

    let context: any AccountContextProtocol
    let post: NewsPost
    let nameLayout: TextViewLayout
    private(set) var timeLayout: TextViewLayout
    let textLayout: TextViewLayout
    let isActive: Bool
    let usesSelectedForeground: Bool
    let hidesSeparator: Bool
    let arguments: NewsArguments
    let feedback: NewsPostRowFeedback?
    let badgePeer: Peer
    private var contentHeight: CGFloat = 0
    private var measuredWidth: CGFloat?
    private var measuredReadLayout: NewsExpandedPostLayout?
    private(set) var expandedLayout: NewsExpandedPostLayout?
    var isExpanded: Bool { post.displayMode == .expanded }

    var selectionBackgroundColor: NSColor {
        return isExpanded ? theme.chatList.singleLayoutSelectedBackgroundColor : theme.chatList.selectedBackgroundColor
    }

    init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, post: NewsPost, isActive: Bool, hidesSeparator: Bool, feedback: NewsPostRowFeedback?, arguments: NewsArguments) {
        self.context = context
        self.post = post
        self.isActive = isActive
        self.hidesSeparator = hidesSeparator
        self.feedback = feedback
        self.arguments = arguments
        if let channel = post.peer as? TelegramChannel, channel.emojiStatus != nil {
            self.badgePeer = channel.withUpdatedEmojiStatus(nil)
        } else {
            self.badgePeer = post.peer
        }
        let usesSelectedForeground = isActive && post.displayMode == .compact
        self.usesSelectedForeground = usesSelectedForeground
        let textColor = usesSelectedForeground ? theme.colors.listSelectionText : theme.colors.text
        let grayColor = usesSelectedForeground ? theme.colors.listSelectionGrayText : theme.colors.grayText
        self.nameLayout = TextViewLayout(.initialize(string: post.peer.displayTitle, color: textColor, font: .medium(.text)), maximumNumberOfLines: 1)
        self.timeLayout = NewsPostRowItem.makeTimeLayout(post: post, now: context.timestamp, color: grayColor)
        self.textLayout = TextViewLayout(newsPostText(post, color: grayColor, mediaLabelColor: grayColor), maximumNumberOfLines: 3, spoilerColor: textColor)
        super.init(initialSize, stableId: stableId)
    }

    private static func makeTimeLayout(post: NewsPost, now: Int32, color: NSColor) -> TextViewLayout {
        return TextViewLayout(.initialize(string: newsTimeText(timestamp: post.timestamp, now: now), color: color, font: .normal(.text)), maximumNumberOfLines: 1)
    }

    func updateTime(now: Int32) {
        guard newsTimeText(timestamp: post.timestamp, now: now) != timeLayout.attributedString.string else {
            return
        }
        let color = usesSelectedForeground ? theme.colors.listSelectionGrayText : theme.colors.grayText
        timeLayout = NewsPostRowItem.makeTimeLayout(post: post, now: now, color: color)
        measuredWidth = nil
        _ = makeSize(width, oldWidth: width)
        (view as? NewsPostRowView)?.updateTime(self)
    }

    var hasThumbnail: Bool {
        return post.media != nil && post.mediaMessage != nil
    }

    var swipes: Bool {
        return feedback?.swipes == true
    }

    var isLeaving: Bool {
        guard let feedback = feedback else {
            return false
        }
        return !feedback.swipes
    }

    func perform(_ action: NewsPostSwipeAction) {
        guard swipes else {
            return
        }
        arguments.swipeAction(post, action)
    }

    var statusSize: NSSize? {
        return PremiumStatusControl.controlSize(badgePeer, false, left: false)
    }

    var link: String? {
        guard let username = post.peer.addressName, !username.isEmpty else {
            return nil
        }
        return "\(context.meUrlPrefix)\(username)/\(post.messageId.id)"
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        guard measuredWidth != width else { return true }
        measuredWidth = width
        measuredReadLayout = nil
        _ = super.makeSize(width, oldWidth: oldWidth)

        var contentWidth = width - NewsPostRowItem.horizontalInset * 2
        if hasThumbnail {
            contentWidth -= NewsPostRowItem.thumbnailSize + 12
        }

        timeLayout.measure(width: .greatestFiniteMagnitude)

        var nameWidth = contentWidth - NewsPostRowItem.avatarSize - 6 - timeLayout.layoutSize.width - 6
        if let statusSize = statusSize {
            nameWidth -= statusSize.width + 4
        }
        nameLayout.measure(width: max(nameWidth, 30))
        textLayout.measure(width: max(contentWidth, 30))

        let headerHeight = max(NewsPostRowItem.avatarSize, nameLayout.layoutSize.height)
        var height = headerHeight
        if !textLayout.attributedString.string.isEmpty {
            height += 4 + textLayout.layoutSize.height
        }
        if hasThumbnail {
            height = max(height, NewsPostRowItem.thumbnailSize)
        }
        if isExpanded {
            let layout = NewsExpandedPostLayout(context: context, post: post, width: width, cache: arguments.postContentCache)
            expandedLayout = layout
            contentHeight = layout.height - Self.verticalInset * 2
            nameLayout.measure(width: max(30, layout.columnWidth - timeLayout.layoutSize.width - 24 - (statusSize?.width ?? 0)))
        } else { contentHeight = height }
        return true
    }

    private var readMetricsLayout: NewsExpandedPostLayout {
        if let expandedLayout {
            return expandedLayout
        }
        if let measuredReadLayout {
            return measuredReadLayout
        }
        let layout = NewsExpandedPostLayout(context: context, post: post, width: width, cache: arguments.postContentCache)
        measuredReadLayout = layout
        return layout
    }

    var fullHeightForReadMetrics: CGFloat {
        return readMetricsLayout.fullHeight
    }

    func albumReadMetrics(viewport: CGRect) -> [MessageId: NewsAlbumReadGeometry] {
        let layout = readMetricsLayout
        let textId = post.message.id
        let textHeight = layout.body?.size.height ?? 0
        let fullTextHeight = textHeight + layout.previewFrame.height
        let row = view as? NewsPostRowView
        let offset = row?.expandedGallery?.offset ?? 0
        var geometry: [MessageId: NewsAlbumReadGeometry] = [:]

        if isExpanded {
            geometry[textId, default: NewsAlbumReadGeometry()].add(fullHeight: textHeight, frame: layout.bodyFrame, viewport: viewport)
            geometry[textId, default: NewsAlbumReadGeometry()].add(fullHeight: layout.previewFrame.height, frame: layout.previewFrame, viewport: viewport)
        } else if let textFrame = row?.compactReadFrames.text {
            geometry[textId, default: NewsAlbumReadGeometry()].add(fullHeight: fullTextHeight, frame: textFrame, viewport: viewport)
        }

        var compactThumbnail = row?.compactReadFrames.thumbnail
        for ((message, media), frame) in zip(post.galleryItems, layout.galleryItems) {
            let displayedFrame: CGRect?
            if isExpanded {
                displayedFrame = frame.offsetBy(dx: -offset, dy: layout.galleryFrame.minY)
            } else if message.id == post.mediaMessage?.id, post.media?.isEqual(to: media) == true {
                displayedFrame = compactThumbnail
                compactThumbnail = nil
            } else {
                displayedFrame = nil
            }
            geometry[message.id, default: NewsAlbumReadGeometry()].add(fullHeight: frame.height, frame: displayedFrame, viewport: viewport)
        }

        if !isExpanded, let mediaId = post.mediaMessage?.id, let compactThumbnail, viewport.intersects(compactThumbnail), geometry[mediaId]?.isVisible != true {
            geometry[mediaId] = NewsAlbumReadGeometry(unmeasuredVisible: true)
        }
        return geometry.filter { $0.value.isVisible }
    }

    func rangesForReadMetrics(top: CGFloat, bottom: CGFloat) -> [Range<CGFloat>] {
        let fullHeight = self.fullHeightForReadMetrics
        guard top < bottom, fullHeight > 0 else { return [] }
        if let layout = self.expandedLayout, layout.hasMore {
            var ranges: [Range<CGFloat>] = []
            let headEnd = min(bottom, layout.bodyFrame.maxY)
            if top < headEnd {
                ranges.append(top..<headEnd)
            }
            let tailStart = max(top, layout.previewFrame.minY)
            if tailStart < bottom {
                let delta = layout.fullTailStart - layout.previewFrame.minY
                let mappedStart = max(0, tailStart + delta)
                let mappedEnd = min(fullHeight, bottom + delta)
                if mappedStart < mappedEnd {
                    ranges.append(mappedStart..<mappedEnd)
                }
            }
            return ranges
        }
        let end = min(bottom, fullHeight)
        return top < end ? [top..<end] : []
    }

    override var height: CGFloat {
        return contentHeight + NewsPostRowItem.verticalInset * 2
    }

    override var instantlyResize: Bool {
        return true
    }

    override var backdorColor: NSColor {
        return .clear
    }

    override func viewClass() -> AnyClass {
        return NewsPostRowView.self
    }

    override var accessibilityLabel: String? {
        return TGUIKitAccessibility.spokenText(nameLayout.attributedString)
    }

    override var accessibilityValue: String? {
        return TGUIKitAccessibility.spokenText(textLayout.attributedString)
    }

    func open() {
        guard !isLeaving else {
            return
        }
        if isExpanded, expandedLayout?.hasMore == true { arguments.expandText(post) }
        else { arguments.open(post) }
    }

    private func contextItems() -> [ContextMenuItem] {
        let post = self.post
        let arguments = self.arguments
        var items: [ContextMenuItem] = []
        let modeImage = NSImage(named: isExpanded ? "NewsCompact" : "NewsExpanded")?.precomposed(theme.colors.text)
        items.append(ContextMenuItem(isExpanded ? strings().newsPostRowItemCollapse : strings().newsPostRowItemExpand, handler: { arguments.toggleDisplayMode(post) }, image: modeImage.map { NSImage(cgImage: $0, size: $0.backingSize) }))
        items.append(ContextMenuItem(strings().newsPostRowItemShowInChat, handler: { arguments.open(post) }))
        if !post.message.isCopyProtected() {
            items.append(ContextMenuItem(strings().messageContextForward, handler: {
                NewsHooks.shared.forward(self.context, post.albumMessages.isEmpty ? [post.messageId] : post.albumMessages.map { $0.id }) {
                    post.report(.forward(.copyLink), service: arguments.service)
                }
            }, itemImage: MenuAnimation.menu_forward.value))
            if let link = self.link.flatMap(URL.init(string:)) {
                items.append(ContextMenuItem(strings().newsPostRowItemShareOutsideTelegram, handler: { [weak self] in
                    guard let self, let view = self.view else { return }
                    NewsHooks.shared.shareExternally(link, view) {
                        post.report(.forward(.external), service: arguments.service)
                    }
                }))
            }
        }
        items.append(ContextSeparatorItem())

        if swipes {
            let likeImage = NSImage(named: "msg_emoji_like")?.precomposed(theme.colors.text)
            let dislikeImage = NSImage(named: "msg_emoji_dislike")?.precomposed(theme.colors.text)
            items.append(ContextMenuItem(strings().newsPostRowItemInteresting, handler: { [weak self] in
                self?.perform(.interesting)
            }, image: likeImage.map { NSImage(cgImage: $0, size: $0.backingSize) }))
            items.append(ContextMenuItem(strings().newsPostRowItemNotInterested, handler: { [weak self] in
                self?.perform(.notInterested)
            }, image: dislikeImage.map { NSImage(cgImage: $0, size: $0.backingSize) }))
            items.append(ContextSeparatorItem())
        }

        items.append(ContextMenuItem(strings().storyListContextOpenChannel, handler: {
            arguments.openPeer(post)
        }, itemImage: MenuAnimation.menu_channel.value))

        if let link = self.link {
            items.append(ContextMenuItem(strings().modalCopyLink, handler: {
                post.report(.forward(.copyLink), service: arguments.service)
                arguments.copyLink(link)
            }, itemImage: MenuAnimation.menu_copy_link.value))
        }

        if !post.isJoined {
            items.append(ContextSeparatorItem())
            items.append(ContextMenuItem(strings().newsPostRowItemAddToChats, handler: {
                arguments.addToChats(post.peer)
            }, itemImage: MenuAnimation.menu_message.value))
            if post.isInNews {
                items.append(ContextMenuItem(strings().newsPostRowItemRemoveFromNews, handler: {
                    arguments.updateNews(post.peer, false)
                }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))
            } else {
                items.append(ContextMenuItem(strings().newsPostRowItemAddToNews, handler: {
                    arguments.updateNews(post.peer, true)
                }, itemImage: MenuAnimation.menu_add.value))
            }
        }
        return items
    }

    func contextMenu() -> ContextMenu {
        let menu = ContextMenu()
        for item in contextItems() {
            menu.addItem(item)
        }
        return menu
    }

    override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        return .single(contextItems())
    }
}

final class NewsThumbnailView: Control {
    private let imageView = TransformImageView()
    private var mediaKey: String?
    private(set) var videoLabel: View?
    private(set) var drawsWholePicture = false
    private var borrowedPicture: CGImage?
    private var locksBorrowedPicture = false
    private var duration: Double?
    var identity: String? { mediaKey }
    func layoutBadge() { updateVideoLabel(duration: duration, size: bounds.size) }
    var picture: CGImage? { borrowedPicture ?? imageView.image }
    func borrow(_ picture: CGImage?, untilLanding: Bool = true) {
        borrowedPicture = picture
        locksBorrowedPicture = picture != nil && untilLanding
        layer?.contents = picture ?? imageView.image
    }

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(imageView)
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        layer?.contentsGravity = .resizeAspectFill
        imageView.imageUpdated = { [weak self] _ in
            guard let self, self.imageView.isHidden else { return }
            if !self.locksBorrowedPicture { self.borrowedPicture = nil }
            if self.borrowedPicture == nil { self.layer?.contents = self.imageView.image }
        }
    }

    private func updateVideoLabel(duration: Double?, size: NSSize) {
        guard let duration = duration else {
            videoLabel?.removeFromSuperview()
            videoLabel = nil
            return
        }
        let label: View
        let playView: ImageView
        let textView: TextView
        if let current = videoLabel, let image = current.subviews.first as? ImageView, let text = current.subviews.last as? TextView {
            label = current
            playView = image
            textView = text
        } else {
            label = View()
            label.isEventLess = true
            label.layer?.cornerRadius = 8
            playView = ImageView()
            playView.isAccessibilityDecorative = true
            textView = TextView()
            textView.userInteractionEnabled = false
            textView.isSelectable = false
            label.addSubview(playView)
            label.addSubview(textView)
            addSubview(label)
            videoLabel?.removeFromSuperview()
            videoLabel = label
        }
        label.backgroundColor = NSColor.black.withAlphaComponent(0.4)
        playView.image = theme.icons.chat_list_thumb_play
        playView.sizeToFit()
        let layout = TextViewLayout(.initialize(string: stringForDuration(Int32(duration)), color: .white, font: .medium(10)), maximumNumberOfLines: 1)
        layout.measure(width: size.width)
        textView.update(layout)
        let height: CGFloat = 16
        let width = 5 + playView.frame.width + 2 + textView.frame.width + 5
        label.frame = NSMakeRect(4, size.height - 4 - height, width, height)
        playView.setFrameOrigin(NSMakePoint(5, floorToScreenPixels(backingScaleFactor, (height - playView.frame.height) / 2)))
        textView.setFrameOrigin(NSMakePoint(playView.frame.maxX + 2, floorToScreenPixels(backingScaleFactor, (height - textView.frame.height) / 2)))
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return isEventLess ? nil : super.hitTest(point)
    }

    func update(context: any AccountContextProtocol, message: Message, media: Media, size: NSSize) {
        imageView.frame = size.bounds
        if let file = media as? TelegramMediaFile, file.isVideo {
            setAccessibilityLabel(file.isAnimated ? strings().chatListGIF : strings().voiceOverCommonVideo)
        } else {
            setAccessibilityLabel(strings().voiceOverCommonPhoto)
        }
        backgroundColor = theme.colors.grayBackground

        let isProtected = message.isCopyProtected() || message.paidContent != nil
        imageView.preventsCapture = isProtected
        imageView.isHidden = !isProtected
        if isProtected { layer?.contents = nil }

        var dimensions = NSMakeSize(100, 100)
        var signal: Signal<ImageDataTransformation, NoError>?
        var videoDuration: Double?
        if let image = media as? TelegramMediaImage, let largest = largestImageRepresentation(image.representations) {
            dimensions = largest.dimensions.size
            signal = mediaGridMessagePhoto(account: context.account, imageReference: .message(message: MessageReference(message), media: image), scale: backingScaleFactor, autoFetchFullSize: true)
        } else if let file = media as? TelegramMediaFile {
            if let value = file.dimensions {
                dimensions = value.size
            }
            if !file.isAnimated, let duration = file.duration, duration > 0 {
                videoDuration = duration
            }
            signal = mediaGridMessageVideo(account: context.account, fileReference: .message(message: MessageReference(message), media: file), scale: backingScaleFactor)
        }
        duration = videoDuration
        updateVideoLabel(duration: videoDuration, size: bounds.size.width > 0 ? bounds.size : size)

        let whole = NewsPictureGeometry.drawingSize(dimensions: dimensions, square: size)
        drawsWholePicture = whole != nil && !isProtected && !message.containsSecretMedia && !message.attributes.contains(where: { $0 is MediaSpoilerMessageAttribute })
        let drawing = drawsWholePicture ? whole! : size
        let arguments = TransformImageArguments(corners: ImageCorners(radius: 0), imageSize: dimensions.aspectFilled(drawing), boundingSize: drawing, intrinsicInsets: NSEdgeInsets())

        let key = "\(message.id.peerId.toInt64())_\(message.id.id)_\(media.id?.id ?? 0)"
        if mediaKey != key {
            mediaKey = key
            imageView.setSignal(signal: cachedMedia(media: media, arguments: arguments, scale: backingScaleFactor, positionFlags: nil), clearInstantly: true)
            if let signal = signal, !imageView.isFullyLoaded {
                imageView.setSignal(signal, cacheImage: { result in
                    cacheMedia(result, media: media, arguments: arguments, scale: System.backingScale, positionFlags: nil)
                }, isProtected: isProtected)
            }
        }
        imageView.set(arguments: arguments)
    }
}

private enum NewsRevealKey: Int32 {
    case interesting
    case notInterested
    case displayMode
}

private var newsRevealInterestingIcon: CGImage? { NSImage(named: "NewsInteresting")?.precomposed(theme.colors.revealAction_accent_foreground) }
private let newsRevealNotInterestedIcon = NSImage(named: "NewsNotInterested")?.precomposed(.white)

final class NewsPostRowView: TableRowView, HorizontalScrollConsuming {
    static let blockInsets = NSEdgeInsets(top: 3, left: 8, bottom: 3, right: 8)
    static let blockCornerRadius: CGFloat = 14
    private static let freshHold: Double = 3.4
    private static let freshDuration: Double = 5.6
    private static let lensScale: CGFloat = 1.3
    private lazy var reveal: RevealOptionsController = {
        let controller = RevealOptionsController(hostView: self, configuration: .news)
        controller.surfaceHost = self.containerView
        controller.offsetUpdated = { [weak self] offset in
            guard let self = self else {
                return
            }
            self.containerView.setFrameOrigin(NSMakePoint(offset, self.containerView.frame.minY))
        }
        controller.optionSelected = { [weak self] option, _ in
            self?.revealOptionSelected(option)
        }
        return controller
    }()
    private var isFadedOut = false
    private var expandedView: NewsExpandedPostView?
    private weak var floatingAvatar: NewsFloatingAvatarControl?
    private weak var flightAvatar: NewsFloatingAvatarControl?
    private var pendingMorph: MorphOrigin?
    private var generation = 0
    private var isMorphing = false
    private var needsExpandedUpdate = false
    private var avatarOrigin: NewsMorphVisual?
    private var flightTarget: CGRect?
    private var swipeOrigin: CGFloat = 0
    private var heightClip: CALayer?
    private var drawingHeight: CGFloat?
    private var heightGeneration = 0

    var presentedRowHeight: CGFloat {
        return heightClip.map { ($0.presentation()?.bounds.height ?? $0.bounds.height) - NewsMorphSurface.blurInset * 2 } ?? layer?.presentation()?.bounds.height ?? frame.height
    }

    func morphHeight(from: CGFloat, to: CGFloat) {
        guard from != to || heightClip != nil else { return }
        heightGeneration += 1
        let token = heightGeneration
        drawingHeight = max(frame.height, from, to)
        setFrameSize(CGSize(width: frame.width, height: drawingHeight!))
        let clip = heightClip ?? CALayer()
        clip.anchorPoint = .zero
        let padding = NewsMorphSurface.blurInset
        clip.position = CGPoint(x: -padding, y: -padding)
        clip.bounds = CGRect(x: 0, y: 0, width: frame.width + padding * 2, height: to + padding * 2)
        clip.backgroundColor = NSColor.black.cgColor
        layer?.mask = clip
        heightClip = clip
        clip.add(NewsMorphMotion.spring("bounds.size.height", from: from + padding * 2, to: to + padding * 2), forKey: "newsRowHeight")
        selectionLayer.frame = selectionFrame
        selectionLayer.add(NewsMorphMotion.spring("bounds.size.height", from: max(0, from - 6), to: max(0, to - 6)), forKey: "newsSelectionHeight")
        selectionLayer.add(NewsMorphMotion.spring("position", from: NSValue(point: CGPoint(x: 0, y: (from - to) * selectionLayer.anchorPoint.y)), to: NSValue(point: .zero), additive: true), forKey: "newsSelectionPosition")
        separatorView.setFrameOrigin(CGPoint(x: separatorView.frame.minX, y: to - .borderSize))
        separatorView.layer?.add(NewsMorphMotion.spring("position", from: NSValue(point: CGPoint(x: 0, y: from - to)), to: NSValue(point: .zero), additive: true), forKey: "newsRowSeparator")
        let completion = CABasicAnimation(keyPath: "zPosition")
        completion.fromValue = 0
        completion.toValue = 0
        completion.duration = NewsMorphMotion.duration
        completion.completion = { [weak self] finished in
            guard let self, finished, self.heightGeneration == token else { return }
            self.heightClip = nil
            self.layer?.mask = nil
            self.drawingHeight = nil
            self.setFrameSize(CGSize(width: self.frame.width, height: ceil(self.item?.height ?? to)))
            self.needsLayout = true
        }
        layer?.add(completion, forKey: "newsRowHeightCompletion")
        needsLayout = true
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(NSSize(width: size.width, height: max(size.height, drawingHeight ?? 0)))
    }


    private struct MorphOrigin {
        let avatar: NewsMorphVisual
        let name: NewsMorphVisual
        let time: NewsMorphVisual
        let badge: NewsMorphVisual?
        let text: NewsMorphVisual
        let thumbnail: NewsMorphVisual?
        let label: NewsMorphVisual?
        let expanded: NewsExpandedPostView?
    }

    private let containerView = Control()
    private let selectionLayer = SimpleLayer()
    private let freshView = View()
    private let highlightView = View()
    private let blockView = View()
    private let contentView = View()
    private var freshSegment: (first: Bool, last: Bool)?
    private let avatarView = AvatarControl(font: .avatar(8))
    private let nameView = TextView()
    private let timeView = TextView()
    private let textView = TextView()
    private let textSurface = NewsMorphSurface(frame: .zero)
    private let separatorView = View()
    private var statusControl: PremiumStatusControl?
    private var thumbnailView: NewsThumbnailView?
    private var inlineStickerItemViews: [InlineStickerItemLayer.Key: InlineStickerItemLayer] = [:]

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(containerView)
        layer?.masksToBounds = false
        containerView.layer?.masksToBounds = false
        blockView.layer?.masksToBounds = false
        contentView.layer?.masksToBounds = false

        selectionLayer.cornerRadius = NewsPostRowView.blockCornerRadius
        if #available(macOS 10.15, *) {
            selectionLayer.cornerCurve = .continuous
            for view in [freshView, highlightView, blockView] {
                view.layer?.cornerCurve = .continuous
            }
        }
        selectionLayer.opacity = 0
        containerView.layer?.addSublayer(selectionLayer)

        for view in [freshView, highlightView, blockView, contentView] {
            view.isEventLess = true
        }
        freshView.layer?.opacity = 0
        highlightView.layer?.cornerRadius = NewsPostRowView.blockCornerRadius
        blockView.layer?.masksToBounds = false
        containerView.addSubview(freshView)
        containerView.addSubview(highlightView)
        containerView.addSubview(blockView)
        blockView.addSubview(contentView)

        avatarView.setFrameSize(NSMakeSize(NewsPostRowItem.avatarSize, NewsPostRowItem.avatarSize))
        avatarView.userInteractionEnabled = false

        for view in [nameView, timeView, textView] {
            view.userInteractionEnabled = false
            view.isSelectable = false
        }

        contentView.addSubview(avatarView)
        contentView.addSubview(nameView)
        contentView.addSubview(timeView)
        contentView.addSubview(textSurface)
        textSurface.clippingView.addSubview(textView)
        containerView.addSubview(separatorView)

        containerView.set(handler: { [weak self] _ in
            self?.updateColors()
        }, for: .Normal)
        containerView.set(handler: { [weak self] _ in
            self?.updateColors()
        }, for: .Hover)
        containerView.set(handler: { [weak self] _ in
            self?.updateColors()
        }, for: .Highlight)
        containerView.set(handler: { [weak self] _ in
            guard let self = self else {
                return
            }
            if self.reveal.isActive {
                self.closeReveal()
                return
            }
            (self.item as? NewsPostRowItem)?.open()
        }, for: .Click)
        containerView.contextMenu = { [weak self] in
            return (self?.item as? NewsPostRowItem)?.contextMenu()
        }
    }

    var isRevealActive: Bool {
        return reveal.isActive
    }

    func handleRevealSwipe(_ direction: SwipeDirection, cancelled: Bool) -> Bool {
        return reveal.handle(swipe: direction, cancelled: cancelled)
    }

    func closeReveal(animated: Bool = true) {
        guard !reveal.isDragging, !reveal.isFilling else {
            return
        }
        reveal.setOpened(false, animated: animated)
    }

    func consumesHorizontalScroll(atWindowPoint windowPoint: NSPoint) -> Bool {
        guard item is NewsPostRowItem, !isMorphing else { return false }
        if hasHorizontalGallery(at: windowPoint) { return true }
        if reveal.isActive {
            return true
        }
        let point = convert(windowPoint, from: nil)
        guard NSPointInRect(point, bounds) else {
            return false
        }
        let zone = max(22, min(80, frame.width / 6))
        return point.x >= frame.width - zone || point.x <= zone
    }

    private func makeRevealOptions(_ item: NewsPostRowItem) -> [RevealOption] {
        guard item.swipes else {
            return []
        }
        let colors = theme.colors
        let interesting = RevealOption(key: NewsRevealKey.interesting.rawValue, title: strings().newsPostRowItemInteresting, icon: newsRevealInterestingIcon.map(RevealOptionIcon.image) ?? RevealOptionIcon.none, color: colors.revealAction_accent_background, iconColor: colors.revealAction_accent_foreground, textColor: colors.grayText)
        let notInterested = RevealOption(key: NewsRevealKey.notInterested.rawValue, title: strings().newsPostRowItemNotInterested, icon: newsRevealNotInterestedIcon.map(RevealOptionIcon.image) ?? RevealOptionIcon.none, color: colors.revealAction_destructive_background, iconColor: colors.revealAction_destructive_foreground, textColor: colors.grayText)
        return [interesting, notInterested]
    }

    private func revealOptionSelected(_ option: RevealOption) {
        let item = self.item as? NewsPostRowItem
        if option.key == NewsRevealKey.displayMode.rawValue {
            if let item { item.arguments.toggleDisplayMode(item.post) }
            return
        }
        reveal.setOpened(false, animated: true)
        switch NewsRevealKey(rawValue: option.key) {
        case .interesting:
            item?.perform(.interesting)
        case .notInterested:
            item?.perform(.notInterested)
        case .displayMode, nil:
            break
        }
    }

    private func updateFading(_ fading: Bool, animated: Bool) {
        guard fading != isFadedOut, let layer = containerView.layer else {
            return
        }
        isFadedOut = fading
        if fading {
            layer.opacity = 0
            if animated {
                layer.animateAlpha(from: 1, to: 0, duration: NewsFeedbackTiming.fadeOut, timingFunction: .easeOut)
            }
        } else {
            layer.opacity = 1
        }
    }

    private func playReturnAppear(appearTime: Double) {
        guard let layer = containerView.layer else {
            return
        }
        let now = CACurrentMediaTime()
        let beginTime = now + max(0, appearTime + NewsFeedbackTiming.appearDelay - now)
        layer.add(newsSpring("opacity", from: 0, to: 1, beginTime: beginTime, response: 0.45), forKey: "newsReturnOpacity")
        let rise = newsSpring("position", from: NSValue(point: NSMakePoint(0, 12)), to: NSValue(point: .zero), beginTime: beginTime, response: 0.45)
        rise.isAdditive = true
        layer.add(rise, forKey: "newsReturnRise")
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var backdorColor: NSColor {
        return .clear
    }

    private func updateInlineStickers(context: any AccountContextProtocol, textLayout: TextViewLayout) {
        var validIds: [InlineStickerItemLayer.Key] = []
        var index: Int = textView.hashValue
        var textColor = theme.colors.text
        if textLayout.attributedString.length > 0, let color = textLayout.attributedString.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor {
            textColor = color
        }
        for item in textLayout.embeddedItems {
            if let stickerItem = item.value as? InlineStickerItem, case let .attribute(emoji) = stickerItem.source {
                let id = InlineStickerItemLayer.Key(id: emoji.fileId, index: index, color: textColor)
                validIds.append(id)
                let rect = item.rect
                let view: InlineStickerItemLayer
                if let current = inlineStickerItemViews[id], current.frame.size == rect.size, current.textColor == id.color {
                    view = current
                } else {
                    inlineStickerItemViews[id]?.removeFromSuperlayer()
                    view = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: emoji, size: rect.size, textColor: textColor)
                    inlineStickerItemViews[id] = view
                    view.superview = textView
                    textView.addEmbeddedLayer(view)
                }
                index += 1
                view.frame = rect
            }
        }
        for (key, itemLayer) in inlineStickerItemViews where !validIds.contains(key) {
            itemLayer.removeFromSuperlayer()
            inlineStickerItemViews.removeValue(forKey: key)
        }
        updateAnimatableContent()
    }

    override func updateAnimatableContent() {
        let isKeyWindow = window?.isKeyWindow ?? false
        for (_, value) in inlineStickerItemViews {
            if let superview = value.superview {
                value.isPlayable = superview.visibleRect != .zero && isKeyWindow
            }
        }
    }

    func updateTime(_ item: NewsPostRowItem) {
        nameView.update(item.nameLayout)
        timeView.update(item.timeLayout)
        needsLayout = true
    }

    override func updateColors() {
        super.updateColors()
        let item = self.item as? NewsPostRowItem
        if item?.isActive == true {
            highlightView.backgroundColor = .clear
        } else {
            switch containerView.controlState {
            case .Highlight:
                highlightView.backgroundColor = theme.colors.grayHighlight
            case .Hover:
                highlightView.backgroundColor = theme.colors.grayHighlight.withAlphaComponent(0.5)
            default:
                highlightView.backgroundColor = .clear
            }
        }
        selectionLayer.backgroundColor = item?.selectionBackgroundColor.cgColor
        freshView.backgroundColor = theme.colors.accent.withAlphaComponent(0.06)
        updateRevealSurfaceStyle()
        separatorView.backgroundColor = theme.colors.border
        separatorView.isHidden = item?.hidesSeparator == true || freshSegment?.last == false
    }

    private func updateRevealSurfaceStyle() {
        reveal.surface = RevealOptionsSurface(color: theme.chatList.activeDraggingBackgroundColor, cornerRadius: NewsPostRowView.blockCornerRadius, frame: blockRect)
    }

    private var selectionFrame: CGRect {
        let insets = NewsPostRowView.blockInsets
        return CGRect(x: insets.left, y: insets.top, width: max(0, frame.width - insets.left - insets.right), height: max(0, (item?.height ?? frame.height) - insets.top - insets.bottom))
    }

    private var blockRect: NSRect {
        let insets = NewsPostRowView.blockInsets
        return NSMakeRect(insets.left, insets.top, max(0, frame.width - insets.left - insets.right), max(0, frame.height - insets.top - insets.bottom))
    }

    private func layoutBlock() {
        let insets = NewsPostRowView.blockInsets
        var clip = blockRect
        var corners: CACornerMask = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        if let segment = freshSegment {
            let top: CGFloat = segment.first ? insets.top : 0
            let bottom: CGFloat = segment.last ? frame.height - insets.bottom : frame.height
            clip = NSMakeRect(insets.left, top, clip.width, max(0, bottom - top))
            corners = []
            if segment.first {
                corners.formUnion([.layerMinXMinYCorner, .layerMaxXMinYCorner])
            }
            if segment.last {
                corners.formUnion([.layerMinXMaxYCorner, .layerMaxXMaxYCorner])
            }
        }
        for view in [blockView, freshView] {
            view.frame = clip
            view.layer?.cornerRadius = NewsPostRowView.blockCornerRadius
            view.layer?.maskedCorners = corners
        }
        contentView.frame = NSMakeRect(-clip.minX, -clip.minY, frame.width, frame.height)
    }

    func animateFresh(first: Bool, last: Bool, beginTime: CFTimeInterval, now: CFTimeInterval) {
        freshSegment = (first, last)
        layoutBlock()
        updateColors()
        guard let freshLayer = freshView.layer, let contentLayer = contentView.layer else {
            return
        }
        let total = NewsPostRowView.freshDuration
        let fadeIn = 0.35 / total
        let hold = (NewsPostRowView.freshHold + 0.35) / total
        let envelope = CAKeyframeAnimation(keyPath: "opacity")
        envelope.values = [0, 1, 1, 0]
        envelope.keyTimes = [0, NSNumber(value: fadeIn), NSNumber(value: hold), 1]
        envelope.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .linear), CAMediaTimingFunction(name: .easeInEaseOut)]
        envelope.duration = total
        envelope.beginTime = now
        envelope.fillMode = .backwards
        envelope.completion = { [weak self] _ in
            self?.endFresh()
        }
        freshLayer.add(envelope, forKey: "fresh")

        let from = newsCenteredTransform(CATransform3DMakeScale(NewsPostRowView.lensScale, NewsPostRowView.lensScale, 1), size: contentView.frame.size)
        contentLayer.add(newsSpring("transform", from: NSValue(caTransform3D: from), to: NSValue(caTransform3D: CATransform3DIdentity), beginTime: beginTime, response: 0.45), forKey: "lensTransform")
        contentLayer.add(newsSpring("opacity", from: 0, to: 1, beginTime: beginTime, response: 0.315), forKey: "lensOpacity")
    }

    private func endFresh() {
        guard freshSegment != nil else {
            return
        }
        freshSegment = nil
        freshView.layer?.removeAnimation(forKey: "fresh")
        contentView.layer?.removeAnimation(forKey: "lensTransform")
        contentView.layer?.removeAnimation(forKey: "lensOpacity")
        layoutBlock()
        updateColors()
    }

    private func updateSelection(animated: Bool) {
        let opacity: Float = (item as? NewsPostRowItem)?.isActive == true ? 1 : 0
        guard selectionLayer.opacity != opacity else {
            return
        }
        if animated {
            selectionLayer.animateAlpha(from: CGFloat(selectionLayer.presentation()?.opacity ?? selectionLayer.opacity), to: CGFloat(opacity), duration: 0.2)
        }
        selectionLayer.opacity = opacity
    }

    override func set(item: TableRowItem, animated: Bool = false) {
        let previous = self.item as? NewsPostRowItem
        let incoming = item as? NewsPostRowItem
        let isNewItem = self.item?.stableId != item.stableId
        containerView.setAccessibilityLabel(incoming?.accessibilityLabel)
        if !isNewItem, let previous, let incoming, previous.post.displayMode != incoming.post.displayMode, incoming.post.animatesPresentation, !NewsMorphMotion.reducesMotion {
            pendingMorph = captureMorph()
            swipeOrigin = reveal.revealOffset
            generation += 1
            isMorphing = true
            reveal.reset()
        }
        if !isNewItem, let previous, let incoming, previous.post.isTextExpanded != incoming.post.isTextExpanded {
            needsExpandedUpdate = true
            generation += 1
            isMorphing = incoming.post.animatesPresentation && !NewsMorphMotion.reducesMotion
        }
        if isNewItem {
            heightGeneration += 1
            heightClip = nil
            layer?.mask = nil
            drawingHeight = nil
            endFresh()
            reveal.reset()
            generation += 1
            pendingMorph = nil
            expandedView?.removeFromSuperview()
            expandedView = nil
            if flightAvatar?.landingRow === self {
                flightAvatar?.landingRow = nil
                flightAvatar?.isHidden = false
            }
            flightAvatar = nil
            floatingAvatar = nil
            avatarOrigin = nil
            flightTarget = nil
            isMorphing = false
            avatarView.isHidden = false
        }
        super.set(item: item, animated: animated)

        guard let item = item as? NewsPostRowItem else {
            return
        }

        let image = NSImage(named: item.isExpanded ? "NewsCompact" : "NewsExpanded")?.precomposed(theme.colors.revealAction_accent_foreground)
        let option = RevealOption(key: NewsRevealKey.displayMode.rawValue, title: item.isExpanded ? strings().newsPostRowItemCollapse : strings().newsPostRowItemExpand, icon: image.map(RevealOptionIcon.image) ?? .none, color: theme.colors.revealAction_accent_background, iconColor: theme.colors.revealAction_accent_foreground, textColor: theme.colors.grayText)
        reveal.setOptions(left: [option], right: makeRevealOptions(item))
        updateFading(item.feedback?.fading == true, animated: !isNewItem)
        if isNewItem, let appearTime = item.feedback?.appearTime, NewsFeedbackTiming.playsAppear(appearTime: appearTime, now: CACurrentMediaTime()) {
            playReturnAppear(appearTime: appearTime)
        }

        avatarView.setPeer(account: item.context.account, peer: item.post.peer)
        nameView.update(item.nameLayout)
        timeView.update(item.timeLayout)
        textView.update(item.textLayout)
        updateInlineStickers(context: item.context, textLayout: item.textLayout)

        let control = PremiumStatusControl.control(item.badgePeer, account: item.context.account, inlinePacksContext: item.context.inlinePacksContext, left: false, isSelected: item.usesSelectedForeground, cached: self.statusControl, animated: animated, autoupdate: false)
        if let control = control {
            self.statusControl = control
            if control.superview == nil {
                contentView.addSubview(control, positioned: .above, relativeTo: nameView)
            }
        } else if let view = self.statusControl {
            view.removeFromSuperview()
            self.statusControl = nil
        }

        if item.hasThumbnail, let media = item.post.media, let message = item.post.mediaMessage {
            let current: NewsThumbnailView
            if let view = self.thumbnailView {
                current = view
            } else {
                current = NewsThumbnailView(frame: NSMakeRect(0, 0, NewsPostRowItem.thumbnailSize, NewsPostRowItem.thumbnailSize))
                current.isEventLess = true
                contentView.addSubview(current)
                self.thumbnailView = current
            }
            current.update(context: item.context, message: message, media: media, size: NSMakeSize(NewsPostRowItem.thumbnailSize, NewsPostRowItem.thumbnailSize))
        } else if let view = self.thumbnailView {
            view.removeFromSuperview()
            self.thumbnailView = nil
        }

        updateColors()
        updateSelection(animated: animated)
        needsLayout = true
    }

    private func captureMorph() -> MorphOrigin {
        let avatar = avatarView.isHidden ? floatingAvatar.map { NewsMorphVisual($0, in: contentView) } ?? NewsMorphVisual(avatarView, in: contentView) : NewsMorphVisual(avatarView, in: contentView)
        var text = NewsMorphVisual(textSurface, in: contentView)
        if text.opacity < 0.001, let expandedView, let body = expandedView.layoutModel?.body {
            let scale = body.fontSize / max(1, theme.fontSize)
            text = NewsMorphVisual(frame: CGRect(origin: expandedView.textOrigin, size: CGSize(width: textSurface.bounds.width * scale, height: textSurface.bounds.height * scale)), opacity: 0, cornerRadius: 0)
        }
        return MorphOrigin(avatar: avatar, name: NewsMorphVisual(nameView, in: contentView), time: NewsMorphVisual(timeView, in: contentView), badge: statusControl.map { NewsMorphVisual($0, in: contentView) }, text: text, thumbnail: thumbnailView.flatMap { ($0.layer?.opacity ?? 0) > 0 || $0.layer?.animation(forKey: "newsMorphAlpha") != nil ? NewsMorphVisual($0, in: contentView) : nil }, label: thumbnailView?.videoLabel.map { NewsMorphVisual($0, in: contentView) }, expanded: expandedView)
    }

    func hasHorizontalGallery(at point: NSPoint) -> Bool {
        guard let view = expandedView, (view.gallery.documentView?.frame.width ?? 0) > view.gallery.bounds.width + 1, (item as? NewsPostRowItem)?.isExpanded == true else { return false }
        return view.gallery.bounds.contains(view.gallery.convert(point, from: nil))
    }

    var compactReadFrames: (text: CGRect, thumbnail: CGRect?) {
        return (convert(textSurface.frame, from: contentView), thumbnailView.map { convert($0.frame, from: contentView) })
    }

    var expandedGallery: (frame: CGRect, offset: CGFloat)? {
        guard let expandedView, let model = expandedView.layoutModel else { return nil }
        return (convert(model.galleryFrame, from: expandedView), expandedView.galleryOffset)
    }

    func receiveFloatingAvatar(_ view: NewsFloatingAvatarControl?, owner: Bool, animated: Bool) {
        floatingAvatar = view
        guard (item as? NewsPostRowItem)?.isExpanded == true else { return }
        guard let origin = avatarOrigin else { avatarView.isHidden = view != nil; return }
        let animated = animated || isMorphing
        if flightTarget != nil {
            guard let animation = avatarView.layer?.animation(forKey: "newsMorphBounds"), animation.beginTime == 0 else { return }
        }
        if !owner {
            flightTarget = avatarView.frame
            NewsMorphMotion.alpha(avatarView, from: origin.opacity, to: 0, animated: animated)
            return
        }
        guard let view else { return }
        let target = contentView.convert(view.bounds, from: view)
        if flightTarget == target, flightAvatar === view { return }
        if flightAvatar !== view, flightAvatar?.landingRow === self {
            flightAvatar?.landingRow = nil
            flightAvatar?.isHidden = false
        }
        flightAvatar = view
        flightTarget = target
        avatarView.isHidden = false
        if view.layer?.presentation() == nil || view.landingRow === self {
            view.landingRow = self
            view.isHidden = true
        }
        NewsMorphMotion.frame(avatarView, from: origin.frame, to: target, animated: animated)
        NewsMorphMotion.alpha(avatarView, from: origin.opacity, to: 1, animated: animated)
    }

    private func layoutPresentation(item: NewsPostRowItem) {
        if isMorphing, pendingMorph == nil, !needsExpandedUpdate { return }
        let origin = pendingMorph
        pendingMorph = nil
        let animates = item.post.animatesPresentation && !NewsMorphMotion.reducesMotion
        let morphs = origin != nil && animates
        if !isMorphing { textSurface.layer?.transform = CATransform3DIdentity }
        avatarView.isHidden = false
        avatarView.font = .avatar(item.isExpanded ? 16 : 8)
        avatarView.frame.size = CGSize(width: item.isExpanded ? 36 : 18, height: item.isExpanded ? 36 : 18)
        thumbnailView?.frame = CGRect(x: frame.width - 86, y: 12, width: 72, height: 72)
        layoutCompact()
        let compactText = textSurface.frame
        if item.isExpanded, let model = item.expandedLayout {
            let expanded: NewsExpandedPostView
            if let current = expandedView { expanded = current }
            else {
                expanded = NewsExpandedPostView(frame: CGRect(x: 0, y: 0, width: frame.width, height: model.height))
                contentView.addSubview(expanded, positioned: .below, relativeTo: textSurface)
                expandedView = expanded
            }
            expanded.frame = CGRect(x: 0, y: 0, width: frame.width, height: model.height)
            expanded.expand = { [weak item] in if let item { item.arguments.expandText(item.post) } }
            expanded.galleryScrolled = { [weak self, weak item] in
                item?.arguments.recordReadActivity()
                if let table = self?.item?.table { NewsMorphListPass.updateAvatars(table: table, animated: false) }
            }
            expanded.update(item: item, animated: !morphs && animates && needsExpandedUpdate)
            let avatar = CGRect(x: 14, y: 12, width: 36, height: 36)
            let name = CGRect(origin: CGPoint(x: 60, y: 12), size: nameView.frame.size)
            var timeX = name.maxX + 6
            NewsMorphMotion.frame(avatarView, from: origin?.avatar.frame, to: avatar, animated: morphs)
            NewsMorphMotion.frame(nameView, from: origin?.name.frame, to: name, animated: morphs)
            if let statusControl {
                let badge = CGRect(origin: CGPoint(x: name.maxX + 4, y: 12), size: statusControl.frame.size)
                NewsMorphMotion.frame(statusControl, from: origin?.badge?.frame, to: badge, animated: morphs)
                timeX = badge.maxX + 6
            }
            NewsMorphMotion.frame(timeView, from: origin?.time.frame, to: CGRect(origin: CGPoint(x: timeX, y: 12), size: timeView.frame.size), animated: morphs)
            separatorView.frame = CGRect(x: 60, y: frame.height - .borderSize, width: frame.width - 74, height: .borderSize)
            if let origin, morphs {
                avatarOrigin = origin.avatar
                flightTarget = nil
                let scale = (model.body?.fontSize ?? theme.fontSize) / max(1, theme.fontSize)
                NewsMorphMotion.text(textSurface, origin: origin.text, target: expanded.textOrigin, scale: scale, alpha: 0)
                NewsMorphMotion.blur(textSurface, entering: false)
                expanded.morphBlurViews.forEach { NewsMorphMotion.blur($0, entering: true) }
                NewsMorphMotion.alpha(expanded, from: origin.expanded === expanded ? expanded.layer?.presentation()?.opacity ?? expanded.layer?.opacity ?? 0 : 0, to: 1, animated: true)
                if let thumbnailView, let from = origin.thumbnail, let target = expanded.firstGalleryFrame, thumbnailView.drawsWholePicture, thumbnailView.picture != nil, thumbnailView.identity == expanded.firstMediaKey, expanded.galleryOffset < 1 {
                    let label = thumbnailView.videoLabel.map { NewsMorphVisual($0, in: thumbnailView).frame }
                    let target = contentView.convert(target, from: expanded)
                    NewsMorphMotion.frame(thumbnailView, from: from.frame, to: target, animated: true)
                    thumbnailView.layoutBadge()
                    if let label, let badge = thumbnailView.videoLabel { NewsMorphMotion.frame(badge, from: label, to: badge.frame, animated: true) }
                    thumbnailView.layer?.cornerRadius = 8
                    thumbnailView.layer?.add(NewsMorphMotion.spring("cornerRadius", from: from.cornerRadius, to: 8), forKey: "newsMorphRadius")
                    NewsMorphMotion.alpha(thumbnailView, from: from.opacity, to: 0, animated: true, hold: 0.55)
                    expanded.morphFirstPicture(from: from.frame, picture: thumbnailView.picture, cornerRadius: from.cornerRadius, labelFrame: label, in: contentView, animated: true)
                } else if let thumbnailView { NewsMorphMotion.alpha(thumbnailView, to: 0, animated: true) }
            } else {
                textSurface.layer?.opacity = 0
                expanded.layer?.opacity = 1
                thumbnailView?.layer?.opacity = 0
                if !isMorphing { avatarView.isHidden = floatingAvatar != nil }
            }
        } else {
            let targetText = compactText.origin
            let compactAvatar = CGRect(x: 14, y: 12, width: 18, height: 18)
            avatarView.frame = compactAvatar
            if let origin, morphs {
                floatingAvatar?.isHidden = true
                NewsMorphMotion.frame(avatarView, from: origin.avatar.frame, to: compactAvatar, animated: true)
                NewsMorphMotion.alpha(avatarView, from: origin.avatar.opacity, to: 1, animated: true)
                NewsMorphMotion.frame(nameView, from: origin.name.frame, to: nameView.frame, animated: true)
                NewsMorphMotion.frame(timeView, from: origin.time.frame, to: timeView.frame, animated: true)
                if let statusControl { NewsMorphMotion.frame(statusControl, from: origin.badge?.frame, to: statusControl.frame, animated: true) }
                NewsMorphMotion.text(textSurface, origin: origin.text, target: targetText, scale: 1, alpha: 1)
                NewsMorphMotion.blur(textSurface, entering: true)
                if let leaving = origin.expanded {
                    leaving.morphBlurViews.forEach { NewsMorphMotion.blur($0, entering: false) }
                    NewsMorphMotion.alpha(leaving, to: 0, animated: true)
                    if let thumbnailView {
                        let shares = thumbnailView.drawsWholePicture && thumbnailView.identity == leaving.firstMediaKey && leaving.galleryOffset < 1
                        let photo = leaving.firstGalleryFrame.map { contentView.convert($0, from: leaving) }
                        let start = origin.thumbnail.flatMap { $0.opacity > 0 ? $0.frame : nil } ?? (shares ? photo : nil)
                        if shares, start != nil { thumbnailView.borrow(leaving.firstPicture); leaving.hideFirstPicture() }
                        if let start {
                            NewsMorphMotion.frame(thumbnailView, from: start, to: CGRect(x: frame.width - 86, y: 12, width: 72, height: 72), animated: true)
                            thumbnailView.layoutBadge()
                            if let old = origin.label, let label = thumbnailView.videoLabel {
                                let local = old.frame.offsetBy(dx: -start.minX, dy: -start.minY)
                                NewsMorphMotion.frame(label, from: local, to: label.frame, animated: true)
                            }
                        }
                        NewsMorphMotion.alpha(thumbnailView, from: shares ? 1 : 0, to: 1, animated: true)
                    }
                }
            } else {
                textSurface.layer?.opacity = 1
                textSurface.layer?.transform = CATransform3DIdentity
                thumbnailView?.layer?.opacity = 1
                expandedView?.removeFromSuperview()
                expandedView = nil
            }
        }
        if swipeOrigin != 0, morphs {
            contentView.layer?.add(NewsMorphMotion.spring("position", from: NSValue(point: CGPoint(x: swipeOrigin, y: 0)), to: NSValue(point: .zero), additive: true), forKey: "newsSwipeReturn")
            swipeOrigin = 0
        }
        needsExpandedUpdate = false
        if isMorphing {
            let token = generation
            NewsMorphMotion.finish(on: self) { [weak self] in
                guard let self, self.generation == token else { return }
                self.isMorphing = false
                self.avatarOrigin = nil
                self.flightTarget = nil
                NewsMorphMotion.clearBlur(self.textSurface)
                self.expandedView?.morphBlurViews.forEach { NewsMorphMotion.clearBlur($0) }
                if (self.item as? NewsPostRowItem)?.isExpanded == true {
                    if let avatar = self.flightAvatar, avatar.landingRow === self {
                        if let host = avatar.superview { avatar.takeOver(from: NewsMorphVisual(self.avatarView, in: host).frame) }
                        avatar.landingRow = nil
                        avatar.isHidden = false
                    }
                    self.flightAvatar = nil
                    self.avatarView.isHidden = self.floatingAvatar != nil
                } else {
                    self.expandedView?.removeFromSuperview()
                    self.expandedView = nil
                    self.thumbnailView?.borrow(nil)
                }
            }
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return isMorphing ? nil : super.hitTest(point)
    }

    override func layout() {
        super.layout()

        guard item is NewsPostRowItem else {
            return
        }

        containerView.frame = NSMakeRect(reveal.revealOffset, 0, frame.width, frame.height)
        reveal.updateLayout(size: frame.size)
        updateRevealSurfaceStyle()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        selectionLayer.frame = selectionFrame
        CATransaction.commit()
        highlightView.frame = selectionFrame
        highlightView.isHidden = isMorphing
        layoutBlock()

        layoutPresentation(item: self.item as! NewsPostRowItem)
    }

    private func layoutCompact() {
        let inset = NewsPostRowItem.horizontalInset
        let top = NewsPostRowItem.verticalInset
        let avatarSize = NewsPostRowItem.avatarSize
        let headerHeight = max(avatarSize, nameView.frame.height)

        avatarView.setFrameOrigin(NSMakePoint(inset, top + floorToScreenPixels(backingScaleFactor, (headerHeight - avatarSize) / 2)))

        let nameX = avatarView.frame.maxX + 6
        nameView.setFrameOrigin(NSMakePoint(nameX, top + floorToScreenPixels(backingScaleFactor, (headerHeight - nameView.frame.height) / 2)))

        var timeX = nameView.frame.maxX + 6
        if let control = statusControl {
            control.setFrameOrigin(NSMakePoint(nameView.frame.maxX + 4, top + floorToScreenPixels(backingScaleFactor, (headerHeight - control.frame.height) / 2)))
            timeX = control.frame.maxX + 6
        }
        timeView.setFrameOrigin(NSMakePoint(timeX, top + floorToScreenPixels(backingScaleFactor, (headerHeight - timeView.frame.height) / 2)))

        textView.setFrameOrigin(.zero)
        textSurface.frame = CGRect(origin: CGPoint(x: inset, y: top + headerHeight + 4), size: textView.frame.size)
        textSurface.updateSurface(canvasHeight: textView.frame.height, animated: false)

        if let thumbnailView = thumbnailView {
            thumbnailView.setFrameOrigin(NSMakePoint(frame.width - inset - thumbnailView.frame.width, top))
            thumbnailView.layoutBadge()
        }

        separatorView.frame = NSMakeRect(inset, frame.height - .borderSize, frame.width - inset * 2, .borderSize)
    }
}
