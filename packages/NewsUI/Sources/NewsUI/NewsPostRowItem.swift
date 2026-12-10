import Cocoa
import MessageDateFormatting
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMediaUtils
import MessageTextUtils
import PremiumStatusViews
import Localization
import ColorPalette
import TelegramIconsTheme
import InlineStickerLayer
import LoomUI
import LoomCore

private let newsCompactTextLimit = 1000

private func newsCompactCut(_ text: String) -> (text: String, length: Int) {
    let string = text as NSString
    guard string.length > newsCompactTextLimit else { return (text, string.length) }
    let end = string.rangeOfComposedCharacterSequence(at: newsCompactTextLimit).location
    return (string.substring(to: end) + "…", end)
}

private func newsPostText(_ post: NewsPost, color: NSColor, mediaLabelColor: NSColor) -> NSAttributedString {
    let message = post.message
    let fontSize = theme.fontSize
    let attr = NSMutableAttributedString()
    guard !message.text.isEmpty else {
        if !NewsPostFile.items(post).isEmpty {
            return attr
        }
        let text = pullText(from: message, mediaViewType: .text).string as String
        _ = attr.append(string: text.replacingOccurrences(of: "\n", with: " "), color: mediaLabelColor, font: .normal(fontSize))
        return attr
    }
    let cut = newsCompactCut(message.text.replacingOccurrences(of: "\n", with: " "))
    _ = attr.append(string: cut.text, color: color, font: .normal(fontSize))

    var entities: [MessageTextEntity] = []
    for attribute in message.attributes {
        if let attribute = attribute as? TextEntitiesMessageAttribute {
            entities = attribute.entities.filter { entity in
                guard entity.range.upperBound <= cut.length else { return false }
                switch entity.type {
                case .Spoiler, .CustomEmoji, .FormattedDate, .Strikethrough, .Underline:
                    return true
                default:
                    return false
                }
            }
        }
    }

    if !entities.isEmpty {
        InlineStickerItem.apply(to: attr, associatedMedia: message.associatedMedia, entities: entities, isPremium: true, ignoreSpoiler: true)
    }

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
    return NewsPostDates.string(timestamp)
}

enum NewsPostDates {
    private static let lock = NSLock()
    private static var formatter: (locale: Locale, formatter: DateFormatter)?

    static func string(_ timestamp: Int32) -> String {
        let locale = appAppearance.locale
        lock.lock()
        let cached = formatter.flatMap { $0.locale == locale ? $0.formatter : nil }
        lock.unlock()
        let current: DateFormatter
        if let cached {
            current = cached
        } else {
            current = DateFormatter()
            current.locale = locale
            current.setLocalizedDateFormatFromTemplate("MMMdd")
            lock.lock()
            formatter = (locale, current)
            lock.unlock()
        }
        return current.string(from: Date(timeIntervalSince1970: TimeInterval(timestamp)))
    }
}

enum NewsPostSwipeAction {
    case interesting
    case notInterested
}

struct NewsPostRowFeedback: Equatable {
    let swipes: Bool
    let fading: Bool
    let appearTime: Double?
    var liked = false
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

private final class NewsReadMetricsLayout {
    let layout: NewsExpandedPostLayout

    init(_ layout: NewsExpandedPostLayout) {
        self.layout = layout
    }
}

final class NewsPostRowItem: NewsRow {
    static let blockInsets = NSEdgeInsets(top: 3, left: 8, bottom: 3, right: 8)
    static let blockCornerRadius: CGFloat = 14
    static let freshDuration: Double = 5.6
    static let landingDuration: Double = 1.4
    static let horizontalInset: CGFloat = 14
    static let verticalInset: CGFloat = 12
    static let avatarSize: CGFloat = 18
    static let thumbnailSize: CGFloat = 72

    let context: any AccountContextProtocol
    let post: NewsPost
    let nameText: NSAttributedString
    private var timeTextValue: NSAttributedString
    private let timeTextLock = NSLock()
    var timeText: NSAttributedString {
        timeTextLock.lock()
        defer { timeTextLock.unlock() }
        return timeTextValue
    }
    private var compactBodyStorage: NewsCompactBodyContent?
    var compactBody: NewsCompactBodyContent {
        payloadLock.lock()
        if let cached = compactBodyStorage {
            payloadLock.unlock()
            return cached
        }
        payloadLock.unlock()
        let grayColor = usesSelectedForeground ? theme.colors.listSelectionGrayText : theme.colors.grayText
        let built = NewsCompactBodyContent(text: newsPostText(post, color: grayColor, mediaLabelColor: grayColor))
        payloadLock.lock()
        if let cached = compactBodyStorage {
            payloadLock.unlock()
            return cached
        }
        compactBodyStorage = built
        payloadLock.unlock()
        return built
    }
    let isActive: Bool
    let usesSelectedForeground: Bool
    let hidesSeparator: Bool
    let arguments: NewsArguments
    let feedback: NewsPostRowFeedback?
    let badgePeer: Peer
    var galleryOffset: CGFloat = 0
    private var contentHeight: CGFloat = 0
    private var measuredWidth: CGFloat?
    private var measuredReadLayout: NewsReadMetricsLayout?
    private let payloadLock = NSLock()
    private var payload: NewsPostRowPayload?
    private(set) var headerHeight: CGFloat = NewsPostRowItem.avatarSize
    private(set) var compactTextSize: CGSize = .zero
    private(set) var galleryBand: (top: CGFloat, height: CGFloat) = (0, 0)

    var currentPayload: NewsPostRowPayload? {
        payloadLock.lock()
        defer { payloadLock.unlock() }
        return payload
    }

    var hasPayload: Bool {
        currentPayload != nil
    }

    var payloadWidth: CGFloat? {
        payloadLock.lock()
        defer { payloadLock.unlock() }
        return measuredWidth
    }

    var expandedLayout: NewsExpandedPostLayout? { currentPayload?.expandedLayout }
    var isExpanded: Bool { post.displayMode == .expanded }
    var isReader: Bool { isExpanded && post.locksDisplayMode }

    var selectionBackgroundColor: NSColor {
        return isExpanded ? theme.chatList.singleLayoutSelectedBackgroundColor : theme.chatList.selectedBackgroundColor
    }

    private struct Texts {
        let name: NSAttributedString
        let time: NSAttributedString
        let body: NewsCompactBodyContent?
    }

    private init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, post: NewsPost, isActive: Bool, hidesSeparator: Bool, feedback: NewsPostRowFeedback?, arguments: NewsArguments, badgePeer: Peer, texts: Texts) {
        self.context = context
        self.post = post
        self.isActive = isActive
        self.hidesSeparator = hidesSeparator
        self.feedback = feedback
        self.arguments = arguments
        self.badgePeer = badgePeer
        self.usesSelectedForeground = NewsPostRowItem.usesSelectedForeground(isActive: isActive, post: post)
        self.nameText = texts.name
        self.timeTextValue = texts.time
        self.compactBodyStorage = texts.body
        super.init(initialSize, stableId: stableId)
    }

    convenience init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, post: NewsPost, isActive: Bool, hidesSeparator: Bool, feedback: NewsPostRowFeedback?, arguments: NewsArguments) {
        let badgePeer: Peer
        if let channel = post.peer as? TelegramChannel, channel.emojiStatus != nil {
            badgePeer = channel.withUpdatedEmojiStatus(nil)
        } else {
            badgePeer = post.peer
        }
        let selected = NewsPostRowItem.usesSelectedForeground(isActive: isActive, post: post)
        let textColor = selected ? theme.colors.listSelectionText : theme.colors.text
        let grayColor = selected ? theme.colors.listSelectionGrayText : theme.colors.grayText
        let body: NewsCompactBodyContent? = post.displayMode == .expanded ? nil : NewsCompactBodyContent(text: newsPostText(post, color: grayColor, mediaLabelColor: grayColor))
        let texts = Texts(name: .initialize(string: post.peer.displayTitle, color: textColor, font: .medium(.text)),
                          time: .initialize(string: newsTimeText(timestamp: post.timestamp, now: context.timestamp), color: grayColor, font: .normal(.text)),
                          body: body)
        self.init(initialSize, stableId: stableId, context: context, post: post, isActive: isActive, hidesSeparator: hidesSeparator, feedback: feedback, arguments: arguments, badgePeer: badgePeer, texts: texts)
    }

    private static func usesSelectedForeground(isActive: Bool, post: NewsPost) -> Bool {
        isActive && post.displayMode == .compact
    }

    func sibling(displaying mode: NewsDisplayMode) -> NewsPostRowItem {
        var post = self.post
        post.displayMode = mode
        guard NewsPostRowItem.usesSelectedForeground(isActive: isActive, post: post) == usesSelectedForeground else {
            return NewsPostRowItem(initialSize, stableId: stableId, context: context, post: post, isActive: isActive, hidesSeparator: hidesSeparator, feedback: feedback, arguments: arguments)
        }
        payloadLock.lock()
        let existingBody = compactBodyStorage
        payloadLock.unlock()
        return NewsPostRowItem(initialSize, stableId: stableId, context: context, post: post, isActive: isActive, hidesSeparator: hidesSeparator, feedback: feedback, arguments: arguments, badgePeer: badgePeer, texts: Texts(name: nameText, time: timeText, body: existingBody))
    }

    @discardableResult
    func updateTime(now: Int32) -> Bool {
        let time = newsTimeText(timestamp: post.timestamp, now: now)
        guard time != timeText.string else {
            return false
        }
        let color = usesSelectedForeground ? theme.colors.listSelectionGrayText : theme.colors.grayText
        let updated = NSAttributedString.initialize(string: time, color: color, font: .normal(.text))
        timeTextLock.lock()
        timeTextValue = updated
        timeTextLock.unlock()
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
        if NewsFeedTrace.enabled, Thread.isMainThread {
            NewsFeedTrace.log("row measure main \(post.identity) from \(measuredWidth.map { "\($0)" } ?? "none") to \(width) reader \(isReader) expanded \(isExpanded)")
        }
        attachPayload(makePayload(width: width))
        return true
    }

    func makePayload(width: CGFloat) -> NewsPostRowPayload {
        let sizeStarted = CACurrentMediaTime()
        let time = timeText
        var expandedLayout: NewsExpandedPostLayout?
        let contentHeight: CGFloat
        let nameHeight: CGFloat
        let compactTextSize: CGSize
        if isExpanded {
            let layoutStarted = CACurrentMediaTime()
            let layout = NewsExpandedPostLayout(context: context, post: post, width: width, cache: arguments.postContentCache)
            let layoutEnded = CACurrentMediaTime()
            if NewsFeedTrace.enabled, layoutEnded - sizeStarted > NewsPostContentCache.slowContent {
                NewsFeedTrace.log("row slow \(post.identity) main \(Thread.isMainThread) compact \(String(format: "%.1f", (layoutStarted - sizeStarted) * 1000)) ms expanded \(String(format: "%.1f", (layoutEnded - layoutStarted) * 1000)) ms width \(width)")
            }
            expandedLayout = layout
            contentHeight = layout.height - Self.verticalInset * 2
            let expandedTime = TextSystem.shapeAttributedText(.initialize(string: time.string, font: .normal(NewsExpandedPostLayout.nameFontSize)), maxWidth: .greatestFiniteMagnitude, alignment: .natural, lineLimit: 1)
            let expandedNameWidth = max(30, layout.columnWidth - (expandedTime?.size.width ?? 0) - 24 - (statusSize?.width ?? 0))
            let expandedName = NSAttributedString.initialize(string: nameText.string, color: theme.colors.text, font: .semibold(NewsExpandedPostLayout.nameFontSize))
            let nameLayout = TextSystem.shapeAttributedText(expandedName, maxWidth: expandedNameWidth, alignment: .natural, lineLimit: 1)
            nameHeight = nameLayout?.size.height ?? 0
            compactTextSize = .zero
        } else {
            var contentWidth = width - NewsPostRowItem.horizontalInset * 2
            if hasThumbnail {
                contentWidth -= NewsPostRowItem.thumbnailSize + 12
            }
            let timeLayout = TextSystem.shapeAttributedText(time, maxWidth: .greatestFiniteMagnitude, alignment: .natural, lineLimit: 1)
            let timeWidth = timeLayout?.size.width ?? 0
            var nameWidth = contentWidth - NewsPostRowItem.avatarSize - 6 - timeWidth - 6
            if let statusSize = statusSize {
                nameWidth -= statusSize.width + 4
            }
            let nameLayout = TextSystem.shapeAttributedText(nameText, maxWidth: max(nameWidth, 30), alignment: .natural, lineLimit: 1)
            let body = compactBody
            let compactBodyLayout = NewsCompactBodyLayout(content: body, width: max(contentWidth, 30))
            nameHeight = nameLayout?.size.height ?? 0
            compactTextSize = compactBodyLayout.size
            var height = max(NewsPostRowItem.avatarSize, nameHeight)
            if body.text.length > 0 {
                height += 4 + compactBodyLayout.size.height
            }
            if !NewsPostFile.items(post).isEmpty {
                height += 4 + NewsPostFile.lineHeight
            }
            if hasThumbnail {
                height = max(height, NewsPostRowItem.thumbnailSize)
            }
            contentHeight = height
        }
        let partsStarted = CACurrentMediaTime()
        let measure = NewsPostRowMeasure(width: width, contentHeight: contentHeight, headerHeight: max(NewsPostRowItem.avatarSize, nameHeight),
                                         nameHeight: nameHeight, compactTextSize: compactTextSize, expandedLayout: expandedLayout)
        let parts = makeRecordParts(measure)
        let payload = NewsPostRowPayload(measure: measure, parts: parts)
        if NewsFeedTrace.enabled {
            NewsFeedTrace.log("parts \(post.identity) main \(Thread.isMainThread) \(String(format: "%.3f", (CACurrentMediaTime() - partsStarted) * 1000)) ms size \(String(format: "%.3f", (partsStarted - sizeStarted) * 1000)) ms")
        }
        return payload
    }

    func attachPayload(_ payload: NewsPostRowPayload) {
        let measure = payload.measure
        payloadLock.lock()
        self.payload = payload
        measuredWidth = measure.width
        contentHeight = measure.contentHeight
        headerHeight = measure.headerHeight
        compactTextSize = measure.compactTextSize
        galleryBand = measure.expandedLayout.map { ($0.galleryFrame.minY, $0.gallerySize.height) } ?? (0, 0)
        measuredReadLayout = nil
        payloadLock.unlock()
        _ = super.makeSize(measure.width)
    }

    func ensurePayload() -> NewsPostRowPayload {
        if let payload = currentPayload {
            return payload
        }
        let started = CACurrentMediaTime()
        let made = makePayload(width: payloadWidth ?? width)
        attachPayload(made)
        NewsFeedTrace.log(String(format: "payload main %@ %.2f ms record", post.identity, (CACurrentMediaTime() - started) * 1000))
        return made
    }

    func releasePayload() {
        payloadLock.lock()
        let released = payload
        payload = nil
        measuredReadLayout = nil
        payloadLock.unlock()
        guard let released else { return }
        #if DEBUG || LOOM_BENCH
        if NewsPostRowPayload.checksRoundTrip {
            checkRoundTrip(released)
        }
        #endif
    }

    private var readMetricsLayout: NewsExpandedPostLayout {
        if let expandedLayout {
            return expandedLayout
        }
        if let measuredReadLayout {
            return measuredReadLayout.layout
        }
        let layout = NewsExpandedPostLayout(context: context, post: post, width: width, cache: arguments.postContentCache)
        measuredReadLayout = NewsReadMetricsLayout(layout)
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
        payloadLock.lock()
        let existing = compactBodyStorage
        payloadLock.unlock()
        if let existing {
            return TGUIKitAccessibility.spokenText(existing.text)
        }
        let message = post.message
        if !message.text.isEmpty {
            let cut = newsCompactCut(message.text.replacingOccurrences(of: "\n", with: " "))
            let needsRichSpoken = message.attributes.contains { attribute in
                guard let entities = attribute as? TextEntitiesMessageAttribute else { return false }
                return entities.entities.contains { entity in
                    guard entity.range.upperBound <= cut.length else { return false }
                    switch entity.type {
                    case .CustomEmoji, .FormattedDate:
                        return true
                    default:
                        return false
                    }
                }
            }
            if !needsRichSpoken {
                return cut.text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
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
        if !post.locksDisplayMode {
            items.append(item(isExpanded ? L.news.postRowItemCollapse : L.news.postRowItemExpand, "displayMode", image: isExpanded ? "icon.newsMenuCompact" : "icon.newsMenuExpanded"))
        }
        if !isReader {
            items.append(item(L.news.postRowItemShowInChat, "open"))
        }
        if !post.message.isCopyProtected() {
            items.append(item(L.message.contextForward, "forward", icon: "menu_forward"))
            if !isReader, link.flatMap(URL.init(string:)) != nil {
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
        if post.presentationScope == 0 {
            items.append(item(L.news.postRowItemHideFromForYou, "hideFromForYou", icon: "menu_eye_slash"))
        }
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

    func toggleReaction(_ id: String) {
        guard let reaction = NewsPostReactionChip.reaction(id) else { return }
        toggleReaction(reaction)
    }

    func toggleReaction(_ reaction: MessageReaction.Reaction) {
        guard isReader, reaction != .stars else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
        let values = NewsPostReactionsLayout.updated(post.message, toggling: reaction, limit: context.isPremium ? 3 : 1)
        _ = updateMessageReactionsInteractively(account: context.account, messageIds: [post.message.id], reactions: values, isLarge: false, storeAsRecentlyUsed: true).startStandalone()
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
        case "comments":
            AppActions.perform(.newsOpenComments, context, post.message.id)
        case _ where action.hasPrefix("react:"):
            toggleReaction(String(action.dropFirst("react:".count)))
        case "openChannel":
            arguments.openPeer(post)
        case "hideFromForYou":
            arguments.hideFromForYou(post)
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
