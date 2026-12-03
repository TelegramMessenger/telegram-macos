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
import PremiumStatusUI
import Localization
import ColorPalette
import TelegramIconsTheme
import InlineStickerLayer
import LoomUI
import LoomCore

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
        return L.news.postRowItemNow
    }
    if delta < 60 {
        return L.news.postRowItemSeconds(Int(delta))
    }
    if delta < 60 * 60 {
        return L.news.postRowItemMinutes(Int(delta / 60))
    }
    if delta < 24 * 60 * 60 {
        return L.news.postRowItemHours(Int(delta / (60 * 60)))
    }
    if delta < 7 * 24 * 60 * 60 {
        return L.news.postRowItemDays(Int(delta / (24 * 60 * 60)))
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

final class NewsPostRowItem: NewsRow {
    static let blockInsets = NSEdgeInsets(top: 3, left: 8, bottom: 3, right: 8)
    static let blockCornerRadius: CGFloat = 14
    static let freshDuration: Double = 5.6
    static let horizontalInset: CGFloat = 14
    static let verticalInset: CGFloat = 12
    static let avatarSize: CGFloat = 18
    static let thumbnailSize: CGFloat = 72

    let context: any AccountContextProtocol
    let post: NewsPost
    let nameText: NSAttributedString
    private(set) var timeText: NSAttributedString
    private(set) var nameLayout: LoomHostTextLayout?
    private(set) var timeLayout: LoomHostTextLayout?
    let compactBody: NewsCompactBodyContent
    private(set) var compactBodyLayout: NewsCompactBodyLayout?
    let isActive: Bool
    let usesSelectedForeground: Bool
    let hidesSeparator: Bool
    let arguments: NewsArguments
    let feedback: NewsPostRowFeedback?
    let badgePeer: Peer
    var galleryOffset: CGFloat = 0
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
        self.nameText = .initialize(string: post.peer.displayTitle, color: textColor, font: .medium(.text))
        self.timeText = .initialize(string: newsTimeText(timestamp: post.timestamp, now: context.timestamp), color: grayColor, font: .normal(.text))
        self.compactBody = NewsCompactBodyContent(text: newsPostText(post, color: grayColor, mediaLabelColor: grayColor))
        super.init(initialSize, stableId: stableId)
    }

    @discardableResult
    func updateTime(now: Int32) -> Bool {
        let time = newsTimeText(timestamp: post.timestamp, now: now)
        guard time != timeText.string else {
            return false
        }
        let color = usesSelectedForeground ? theme.colors.listSelectionGrayText : theme.colors.grayText
        timeText = .initialize(string: time, color: color, font: .normal(.text))
        measuredWidth = nil
        _ = makeSize(width)
        return true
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

    override func makeSize(_ width: CGFloat = .greatestFiniteMagnitude) -> Bool {
        guard measuredWidth != width else { return true }
        measuredWidth = width
        measuredReadLayout = nil
        _ = super.makeSize(width)

        var contentWidth = width - NewsPostRowItem.horizontalInset * 2
        if hasThumbnail {
            contentWidth -= NewsPostRowItem.thumbnailSize + 12
        }

        timeLayout = TextSystem.shapeAttributedText(timeText, maxWidth: .greatestFiniteMagnitude, alignment: .natural, lineLimit: 1)

        let timeWidth = timeLayout?.size.width ?? 0
        var nameWidth = contentWidth - NewsPostRowItem.avatarSize - 6 - timeWidth - 6
        if let statusSize = statusSize {
            nameWidth -= statusSize.width + 4
        }
        nameLayout = TextSystem.shapeAttributedText(nameText, maxWidth: max(nameWidth, 30), alignment: .natural, lineLimit: 1)
        let bodyWidth = max(contentWidth, 30)
        if compactBodyLayout?.width != bodyWidth {
            compactBodyLayout = NewsCompactBodyLayout(content: compactBody, width: bodyWidth)
        }

        let headerHeight = max(NewsPostRowItem.avatarSize, nameLayout?.size.height ?? 0)
        var height = headerHeight
        if compactBody.text.length > 0, let compactBodyLayout {
            height += 4 + compactBodyLayout.size.height
        }
        if hasThumbnail {
            height = max(height, NewsPostRowItem.thumbnailSize)
        }
        if isExpanded {
            let layout = NewsExpandedPostLayout(context: context, post: post, width: width, cache: arguments.postContentCache)
            expandedLayout = layout
            contentHeight = layout.height - Self.verticalInset * 2
            let expandedNameWidth = max(30, layout.columnWidth - timeWidth - 24 - (statusSize?.width ?? 0))
            nameLayout = TextSystem.shapeAttributedText(nameText, maxWidth: expandedNameWidth, alignment: .natural, lineLimit: 1)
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
        let offset = galleryOffset
        var geometry: [MessageId: NewsAlbumReadGeometry] = [:]

        if isExpanded {
            geometry[textId, default: NewsAlbumReadGeometry()].add(fullHeight: textHeight, frame: layout.bodyFrame, viewport: viewport)
            geometry[textId, default: NewsAlbumReadGeometry()].add(fullHeight: layout.previewFrame.height, frame: layout.previewFrame, viewport: viewport)
        } else {
            let textFrame = compactLayoutFrames.text
            geometry[textId, default: NewsAlbumReadGeometry()].add(fullHeight: fullTextHeight, frame: textFrame, viewport: viewport)
        }

        var compactThumbnail = compactLayoutFrames.thumbnail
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

    override var accessibilityLabel: String? {
        return TGUIKitAccessibility.spokenText(nameText)
    }

    override var accessibilityValue: String? {
        return TGUIKitAccessibility.spokenText(compactBody.text)
    }

    func open() {
        guard !isLeaving else {
            return
        }
        if isExpanded, expandedLayout?.hasMore == true { arguments.expandText(post) }
        else { arguments.open(post) }
    }

    func openGallery(_ index: Int, source: @escaping (Int) -> NSView?) {
        let media = post.galleryItems
        guard media.indices.contains(index) else { return }
        let (message, selectedMedia) = media[index]
        let eventTime = Int32(clamping: Int64(Date().timeIntervalSince1970))
        let post = self.post
        let service = arguments.service
        AppActions.perform(.newsOpenGallery, context, (media.map { $0.1 }, message, index, source, { durationMs in
            if let kind = EngineFeedMediaKind(media: selectedMedia) {
                post.report(.openMedia(kind), service: service, messageId: message.id, durationMs: durationMs, eventTime: eventTime)
            }
        }))
    }

    func menuValue(key: Int) -> Value {
        func item(_ title: String, _ action: String, icon: String? = nil, image: String? = nil, destructive: Bool = false) -> Value {
            var fields: [String: Value] = ["title": .string(title), "id": .list([.string(action), .int(key)])]
            if let icon { fields["icon"] = .string(icon) }
            if let image { fields["image"] = .string(image) }
            if destructive { fields["destructive"] = .bool(true) }
            return .record(LoomRecord(fields))
        }
        let separator: Value = .record(["separator": .bool(true)])
        var items: [Value] = []
        items.append(item(isExpanded ? L.news.postRowItemCollapse : L.news.postRowItemExpand, "displayMode", image: isExpanded ? "icon.newsMenuCompact" : "icon.newsMenuExpanded"))
        items.append(item(L.news.postRowItemShowInChat, "open"))
        if !post.message.isCopyProtected() {
            items.append(item(L.message.contextForward, "forward", icon: "menu_forward"))
            if link.flatMap(URL.init(string:)) != nil {
                items.append(item(L.news.postRowItemShareOutsideTelegram, "shareExternally"))
            }
        }
        items.append(separator)
        if swipes {
            items.append(item(L.news.postRowItemInteresting, "interesting", image: "icon.newsMenuInteresting"))
            items.append(item(L.news.postRowItemNotInterested, "notInterested", image: "icon.newsMenuNotInterested"))
            items.append(separator)
        }
        items.append(item(L.storyList.contextOpenChannel, "openChannel", icon: "menu_channel"))
        if link != nil {
            items.append(item(L.modal.copyLink, "copyLink", icon: "menu_copy_link"))
        }
        if !post.isJoined {
            items.append(separator)
            items.append(item(L.news.postRowItemAddToChats, "addToChats", icon: "menu_message"))
            if post.isInNews {
                items.append(item(L.news.postRowItemRemoveFromNews, "removeFromNews", icon: "menu_delete", destructive: true))
            } else {
                items.append(item(L.news.postRowItemAddToNews, "addToNews", icon: "menu_add"))
            }
        }
        return .list(items)
    }

    func performMenu(_ action: String, anchor: NSView?) {
        let post = self.post
        let arguments = self.arguments
        switch action {
        case "displayMode":
            arguments.toggleDisplayMode(post)
        case "open":
            arguments.open(post)
        case "forward":
            guard !post.message.isCopyProtected() else { return }
            AppActions.perform(.newsForward, context, (post.albumMessages.isEmpty ? [post.messageId] : post.albumMessages.map { $0.id }, {
                post.report(.forward(.copyLink), service: arguments.service)
            }))
        case "shareExternally":
            guard !post.message.isCopyProtected(), let url = link.flatMap(URL.init(string:)), let anchor else { return }
            AppActions.perform(.newsShareExternally, context, (url, anchor, {
                post.report(.forward(.external), service: arguments.service)
            }))
        case "interesting":
            perform(.interesting)
        case "notInterested":
            perform(.notInterested)
        case "openChannel":
            arguments.openPeer(post)
        case "copyLink":
            guard let link else { return }
            post.report(.forward(.copyLink), service: arguments.service)
            arguments.copyLink(link)
        case "addToChats":
            arguments.addToChats(post.peer)
        case "removeFromNews":
            arguments.updateNews(post.peer, false)
        case "addToNews":
            arguments.updateNews(post.peer, true)
        default:
            break
        }
    }
}
