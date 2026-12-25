import Foundation
import ChatModeTypes
import PlatformServices; import FoundationUtils
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramUtils
import TelegramMedia
import InlineStickerLayer
import LoomUI; import NewsRules
import LoomCore
import InputDataUI
import NewsRules

private let newsCompactTextLimit = 1000

private func newsCompactCut(_ text: String) -> (text: String, length: Int) {
    let string = text as NSString
    guard string.length > newsCompactTextLimit else { return (text, string.length) }
    let end = string.rangeOfComposedCharacterSequence(at: newsCompactTextLimit).location
    return (string.substring(to: end) + "…", end)
}

private let newsSearchMatchOptions: NSString.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

func newsSearchSnippetStart(_ text: String, query: String) -> Int {
    let match = (text as NSString).range(of: query, options: newsSearchMatchOptions).location
    return match == NSNotFound || match <= 24 ? 0 : newsSnippetStart(in: text, before: match)
}

private func newsSearchMatches(_ text: String, query: String) -> [NSRange] {
    let string = text as NSString
    var matches: [NSRange] = []
    var searchRange = NSRange(location: 0, length: string.length)
    while searchRange.length > 0 {
        let found = string.range(of: query, options: newsSearchMatchOptions, range: searchRange)
        guard found.location != NSNotFound, found.length > 0 else { break }
        matches.append(found)
        let next = found.location + found.length
        searchRange = NSRange(location: next, length: string.length - next)
    }
    return matches
}

struct NewsCompactText: Equatable {
    let text: String
    let entities: [MessageTextEntity]
    let matches: [NSRange]

    static let empty = NewsCompactText(text: "", entities: [], matches: [])

    var length: Int { (text as NSString).length }

    var value: Value {
        .record(["text": .string(text), "entities": LoomInputRichText.displayRecords(entities),
                 "matches": .list(matches.map { .record(["offset": .int($0.location), "length": .int($0.length)]) })])
    }

    var spoken: String {
        let spoilers = entities.compactMap { entity -> Range<Int>? in
            if case .Spoiler = entity.type { return entity.range }
            return nil
        }
        let emoji = entities.compactMap { entity -> Range<Int>? in
            guard case .CustomEmoji = entity.type, !spoilers.contains(where: { $0.overlaps(entity.range) }) else { return nil }
            return entity.range
        }
        guard !emoji.isEmpty else { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        let result = NSMutableString(string: text)
        for range in emoji.sorted(by: { $0.lowerBound > $1.lowerBound }) where range.upperBound <= result.length {
            result.replaceCharacters(in: NSRange(location: range.lowerBound, length: range.count), with: "")
        }
        var spoken = result as String
        spoken = spoken.replacingOccurrences(of: "[ \u{2009}\u{200A}\u{202F}]{2,}", with: " ", options: .regularExpression)
        spoken = spoken.replacingOccurrences(of: " *\n *", with: "\n", options: .regularExpression)
        return spoken.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private func newsShift(_ range: Range<Int>, replacing replaced: Range<Int>, delta: Int) -> Range<Int>? {
    if range.lowerBound >= replaced.upperBound { return (range.lowerBound + delta) ..< (range.upperBound + delta) }
    if range.upperBound <= replaced.lowerBound { return range }
    if range.lowerBound <= replaced.lowerBound, range.upperBound >= replaced.upperBound {
        let upper = range.upperBound + delta
        return upper > range.lowerBound ? range.lowerBound ..< upper : nil
    }
    return nil
}

private func newsPostText(_ post: NewsPost) -> NewsCompactText {
    let message = NewsPostContentCache.translated(post.message, to: post.translateTo)
    guard !message.text.isEmpty else {
        if !NewsPostFile.items(post).isEmpty {
            return .empty
        }
        let text = pullText(from: message, mediaViewType: .text).string as String
        return NewsCompactText(text: text.replacingOccurrences(of: "\n", with: " "), entities: [], matches: [])
    }
    let query = post.searchQuery?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let fullText = message.text.replacingOccurrences(of: "\n", with: " ")
    let snippetStart = query.isEmpty ? 0 : newsSearchSnippetStart(fullText, query: query)
    let ellipsis = "…"
    let shift = snippetStart > 0 ? (ellipsis as NSString).length - snippetStart : 0
    let cut = newsCompactCut(snippetStart > 0 ? ellipsis + (fullText as NSString).substring(from: snippetStart) : fullText)
    let firstKept = snippetStart > 0 ? (ellipsis as NSString).length : 0

    var entities: [MessageTextEntity] = []
    for attribute in message.attributes {
        if let attribute = attribute as? TextEntitiesMessageAttribute {
            entities = attribute.entities.compactMap { entity -> MessageTextEntity? in
                switch entity.type {
                case .Spoiler, .CustomEmoji, .FormattedDate, .Strikethrough, .Underline:
                    break
                default:
                    return nil
                }
                var lower = entity.range.lowerBound + shift
                let upper = entity.range.upperBound + shift
                guard upper > firstKept, upper <= cut.length else { return nil }
                if lower < firstKept {
                    switch entity.type {
                    case .CustomEmoji, .FormattedDate:
                        return nil
                    default:
                        lower = firstKept
                    }
                }
                return MessageTextEntity(range: lower ..< upper, type: entity.type)
            }
        }
    }

    let text = NSMutableString(string: cut.text)
    let relativeDates = entities.compactMap { entity -> (range: Range<Int>, text: String)? in
        guard case let .FormattedDate(format, date) = entity.type, case .relative = format else { return nil }
        return (entity.range, formatDateTimeEntity(format: format ?? .full(timeFormat: .long, dateFormat: .long, dayOfWeek: false), date: date))
    }
    for date in relativeDates.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) where date.range.upperBound <= text.length {
        text.replaceCharacters(in: NSRange(location: date.range.lowerBound, length: date.range.count), with: date.text)
        let delta = (date.text as NSString).length - date.range.count
        entities = entities.compactMap { entity in
            newsShift(entity.range, replacing: date.range, delta: delta).map { MessageTextEntity(range: $0, type: entity.type) }
        }
    }
    let final = text as String
    return NewsCompactText(text: final, entities: entities, matches: query.isEmpty ? [] : newsSearchMatches(final, query: query))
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
    static let freshDuration: Double = 5.6
    static let landingDuration: Double = 1.4
    static let avatarSize: CGFloat = 18
    let compactLayout = NewsRowMeasurement.compactLayout(header: max(NewsPostRowItem.avatarSize, NewsPostRowItem.compactNameHeight), line: NewsPostRowItem.compactNameHeight)
    static let compactNameHeight: CGFloat = LoomCoreTextBackend.Label("Wg", font: .medium(.text)).layout(width: 1000, lineLimit: 1)?.size.height ?? 16

    let context: any AccountContextProtocol
    let post: NewsPost
    let nameText: String
    private var compactBodyStorage: NewsCompactBodyContent?
    private var cachedCompactBody: NewsCompactBodyContent? {
        payloadLock.lock()
        defer { payloadLock.unlock() }
        return compactBodyStorage
    }

    var compactBody: NewsCompactBodyContent {
        if let cached = cachedCompactBody {
            return cached
        }
        let built = NewsPostRowItem.makeCompactBody(post)
        payloadLock.lock()
        defer { payloadLock.unlock() }
        let body = compactBodyStorage ?? built
        compactBodyStorage = body
        return body
    }
    let isActive: Bool
    let usesSelectedForeground: Bool
    let hidesSeparator: Bool
    let arguments: NewsArguments
    let feedback: NewsPostRowFeedback?
    let badgePeer: Peer
    var galleryOffset: CGFloat = 0
    private var measuredHeight: CGFloat = 24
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

    private init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, post: NewsPost, isActive: Bool, hidesSeparator: Bool, feedback: NewsPostRowFeedback?, arguments: NewsArguments, badgePeer: Peer, name: String, body: NewsCompactBodyContent?) {
        self.context = context
        self.post = post
        self.isActive = isActive
        self.hidesSeparator = hidesSeparator
        self.feedback = feedback
        self.arguments = arguments
        self.badgePeer = badgePeer
        self.usesSelectedForeground = NewsPostRowItem.usesSelectedForeground(isActive: isActive, post: post)
        self.nameText = name
        self.compactBodyStorage = body
        super.init(initialSize, stableId: stableId)
    }

    convenience init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, post: NewsPost, isActive: Bool, hidesSeparator: Bool, feedback: NewsPostRowFeedback?, arguments: NewsArguments) {
        let badgePeer: Peer
        if let channel = post.peer as? TelegramChannel, channel.emojiStatus != nil {
            badgePeer = channel.withUpdatedEmojiStatus(nil)
        } else {
            badgePeer = post.peer
        }
        let name = post.peer.displayTitle
        let body = post.displayMode == .expanded ? nil : NewsPostRowItem.makeCompactBody(post)
        self.init(initialSize, stableId: stableId, context: context, post: post, isActive: isActive, hidesSeparator: hidesSeparator, feedback: feedback, arguments: arguments, badgePeer: badgePeer, name: name, body: body)
    }

    private static func makeCompactBody(_ post: NewsPost) -> NewsCompactBodyContent {
        NewsCompactBodyContent(text: newsPostText(post))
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
        return NewsPostRowItem(initialSize, stableId: stableId, context: context, post: post, isActive: isActive, hidesSeparator: hidesSeparator, feedback: feedback, arguments: arguments, badgePeer: badgePeer, name: nameText, body: cachedCompactBody)
    }

    var hasThumbnail: Bool {
        return post.media != nil && post.mediaMessage != nil
    }

    var swipes: Bool {
        return feedback?.swipes == true
    }

    var isLeaving: Bool {
        return feedback?.swipes == false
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
        let sizeStarted = ProcessInfo.processInfo.systemUptime
        var expandedLayout: NewsExpandedPostLayout?
        let height: CGFloat
        let nameHeight: CGFloat
        let compactTextSize: CGSize
        if isExpanded {
            let layoutStarted = ProcessInfo.processInfo.systemUptime
            let layout = NewsExpandedPostLayout(context: context, post: post, width: width, cache: arguments.postContentCache)
            let layoutEnded = ProcessInfo.processInfo.systemUptime
            if NewsFeedTrace.enabled, layoutEnded - sizeStarted > NewsPostContentCache.slowContent {
                NewsFeedTrace.log("row slow \(post.identity) main \(Thread.isMainThread) compact \(NewsFeedTrace.ms(from: sizeStarted, to: layoutStarted)) ms expanded \(NewsFeedTrace.ms(from: layoutStarted, to: layoutEnded)) ms width \(width)")
            }
            expandedLayout = layout
            height = layout.height
            nameHeight = NewsExpandedPostLayout.nameHeight
            compactTextSize = .zero
        } else {
            let contentWidth = width - compactLayout.inset * 2 - (hasThumbnail ? compactLayout.reserve : 0)
            let body = compactBody
            nameHeight = NewsPostRowItem.compactNameHeight
            compactTextSize = body.size(width: max(contentWidth, 30), lines: hasThumbnail ? compactLayout.lines : 3)
            height = NewsRowMeasurement.compactHeight(header: max(Self.avatarSize, nameHeight), body: body.isEmpty ? nil : compactTextSize.height,
                                                       hasFile: !NewsPostFile.items(post).isEmpty, thumbnail: hasThumbnail, layout: compactLayout)
        }
        let partsStarted = ProcessInfo.processInfo.systemUptime
        let measure = NewsPostRowMeasure(width: width, height: height, headerHeight: max(NewsPostRowItem.avatarSize, nameHeight),
                                         nameHeight: nameHeight, compactTextSize: compactTextSize, expandedLayout: expandedLayout)
        let parts = makeRecordParts(measure)
        let payload = NewsPostRowPayload(measure: measure, parts: parts)
        if NewsFeedTrace.enabled {
            NewsFeedTrace.log("parts \(post.identity) main \(Thread.isMainThread) \(NewsFeedTrace.ms(from: partsStarted, digits: 3)) ms size \(NewsFeedTrace.ms(from: sizeStarted, to: partsStarted, digits: 3)) ms")
        }
        return payload
    }

    func attachPayload(_ payload: NewsPostRowPayload) {
        let measure = payload.measure
        payloadLock.lock()
        self.payload = payload
        measuredWidth = measure.width
        measuredHeight = measure.height
        headerHeight = measure.headerHeight
        compactTextSize = measure.compactTextSize
        galleryBand = measure.expandedLayout.map { ($0.galleryY, $0.gallerySize.height) } ?? (0, 0)
        measuredReadLayout = nil
        payloadLock.unlock()
        _ = super.makeSize(measure.width)
    }

    @discardableResult
    func buildPayload(width: CGFloat, reason: String) -> NewsPostRowPayload {
        let started = ProcessInfo.processInfo.systemUptime
        let made = makePayload(width: width)
        attachPayload(made)
        NewsFeedTrace.log(String(format: "payload main %@ %.2f ms %@", post.identity, (ProcessInfo.processInfo.systemUptime - started) * 1000, reason))
        return made
    }

    func releasePayload() {
        payloadLock.lock()
        let released = payload
        payload = nil
        measuredReadLayout = nil
        payloadLock.unlock()
        guard let released else { return }
        #if DEBUG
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
                displayedFrame = frame.offsetBy(dx: layout.bodyFrame.minX - offset, dy: layout.galleryY)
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
        return measuredHeight
    }

    var accessibilityLabel: String {
        return nameText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var accessibilityValue: String {
        if let existing = cachedCompactBody {
            return existing.text.spoken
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
        return compactBody.text.spoken
    }

    func open() {
        guard !isLeaving else {
            return
        }
        if isExpanded, expandedLayout?.hasMore == true { arguments.expandText(post) }
        else { arguments.open(post) }
    }

    func openGallery(_ index: Int, source: @escaping (Int) -> LoomHost?) {
        let media = post.galleryItems
        guard media.indices.contains(index) else { return }
        let (message, selectedMedia) = media[index]
        let eventTime = Int32(clamping: Int64(Date().timeIntervalSince1970))
        let post = self.post
        let service = arguments.service
        let transition = NewsGalleryTransition(source: source, ids: media.indices.map { AnyHashable(ChatHistoryEntryId.mediaId($0, message)) })
        NewsGalleryTransition.current = transition
        context.openGallery(.media(media.map { $0.1 }, index: index, parent: message, closed: { durationMs in
            if let kind = EngineFeedMediaKind(media: selectedMedia) {
                post.report(.openMedia(kind), service: service, messageId: message.id, durationMs: durationMs, eventTime: eventTime)
            }
        }), from: transition)
    }

    func menuData(key: Int) -> Value {
        let link = self.link
        return .record([
            "key": .int(key), "reader": .bool(isReader), "expanded": .bool(isExpanded),
            "locked": .bool(post.locksDisplayMode), "protected": .bool(post.message.isCopyProtected()),
            "swipes": .bool(swipes), "forYou": .bool(post.presentationScope == 0),
            "hasLink": .bool(link != nil), "shareableLink": .bool(link.flatMap(URL.init(string:)) != nil),
            "joined": .bool(post.isJoined), "inNews": .bool(post.isInNews),
        ])
    }

    func toggleReaction(_ id: String) {
        guard let reaction = NewsPostReactionChip.reaction(id) else { return }
        toggleReaction(reaction)
    }

    func toggleReaction(_ reaction: MessageReaction.Reaction) {
        guard isReader, reaction != .stars else { return }
        Platform.current.haptics.perform(.alignment, performanceTime: .default)
        let values = NewsPostReactionsLayout.updated(post.message, toggling: reaction, limit: context.isPremium ? 3 : 1)
        _ = updateMessageReactionsInteractively(account: context.account, messageIds: [post.message.id], reactions: values, isLarge: false, storeAsRecentlyUsed: true).startStandalone()
    }

    func performMenu(_ action: String, anchor: PlatformHost?) {
        let post = self.post
        let arguments = self.arguments
        switch action {
        case "displayMode":
            arguments.toggleDisplayMode(post)
        case "open":
            arguments.open(post)
        case "forward":
            guard !post.message.isCopyProtected() else { return }
            let ids = post.albumMessages.isEmpty ? [post.messageId] : post.albumMessages.map(\.id), context = context
            _ = (context.engine.data.get(EngineDataMap(ids.map { TelegramEngine.EngineData.Item.Messages.Message(id: $0) })) |> deliverOnMainQueue).startStandalone(next: { values in
                let messages = ids.compactMap { (values[$0] ?? nil)?._asMessage() }
                guard let first = messages.first, !messages.contains(where: { $0.isCopyProtected() }) else { return }
                LoomScreens.present("share.modal", context: context, native: ["request": ShareRequest.messages(first, group: messages) { post.report(.forward(.copyLink), service: arguments.service) }])
            })
        case "shareExternally":
            guard !post.message.isCopyProtected(), let url = link.flatMap(URL.init(string:)), let anchor, let window = anchor.hostWindow else { return }
            Platform.current.sharing.showPicker(items: [.url(url)], relativeTo: anchor.rect(anchor.bounds, toHost: nil), in: window, preferredEdge: .maxY) { shared in
                if shared { post.report(.forward(.external), service: arguments.service) }
            }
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
        case "removeFromNews":
            arguments.removeFromNews(post.peer)
        default:
            break
        }
    }
}

private final class NewsGalleryTransition: InteractionContentViewProtocol {
    static var current: NewsGalleryTransition?
    private let source: (Int) -> LoomHost?
    private let ids: [AnyHashable]
    init(source: @escaping (Int) -> LoomHost?, ids: [AnyHashable]) { (self.source, self.ids) = (source, ids) }
    func contentInteractionAnchor(for stableId: AnyHashable, animateIn: Bool) -> InteractionContentAnchor? { ids.firstIndex(of: stableId).flatMap(source).map(InteractionContentAnchor.init(host:)) }
    func interactionControllerDidFinishAnimation(interactive _: Bool, for stableId: AnyHashable) {
        if Self.current === self { Self.current = nil }
    }
}
