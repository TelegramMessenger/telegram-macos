import PlatformServices
import ChatHistoryModel
import InlineText
import InputDataUI
import InputTextView
import LoomApp
import LoomUI
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import TelegramUtils
import HostedRows
import Foundation; import FoundationUtils; import Colors
import ChatCore
import Strings

public enum ChatMessagePreview {
    public static func makeRow(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> HostedRowItem {
        if let text = ChatCompactTextItem(size, entry: entry, interaction: interaction, presentation: presentation, channelCommentButton: nil, preview: .message) {
            return text
        }
        if let action = ChatLoomHistoryServiceItem.action(in: entry), case .customText = action.action,
           let service = ChatCompactRowHelpers.prepareMedia({
               ChatLoomHistoryServiceItem.make(size, entry: entry, interaction: interaction, presentation: presentation)
           }) {
            return service
        }
        return ChatLoomHistoryItems.message(size, entry: entry, interaction: interaction, presentation: presentation)
    }

    public static func makeWidgetPreviewRow(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme, heightDidChange: @escaping () -> Void) -> HostedRowItem {
        guard let message = entry.message, let widget = message.media.first as? TelegramMediaWidget else {
            return makeRow(size, entry: entry, interaction: interaction, presentation: presentation)
        }
        return ChatMessagePreviewWidgetItem(size, entry: entry, message: EngineMessage(message), widget: widget, interaction: interaction, presentation: presentation, heightDidChange: heightDidChange)
    }

    public struct NewsContent {
        public let size: CGSize
        public let textOrigin: CGPoint
        public let collapsedHeight: CGFloat?
        public let shortCollapsedHeight: CGFloat?
        public let shortCollapsedLineEnd: CGPoint?
        public let makeView: () -> LoomHost
        public let claimOwner: (AnyObject) -> AnyObject?
        public var sections: String = ""
    }

    public static func makeNewsContent(for message: EngineRawMessage, column: CGFloat, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> NewsContent? {
        let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, .list, .Short(rank: nil, rankType: .none, header: .short), nil, .init())
        let initialWidth = column + 120
        let itemStarted = PlatformClock.now
        guard let item = ChatCompactTextItem(CGSize(width: initialWidth, height: 0), entry: entry, interaction: interaction,
                                             presentation: presentation, channelCommentButton: nil, preview: .news),
              item.isNewsPreview, let document = ChatPreviewRowPlan.document else { return nil }
        let firstSizeStarted = PlatformClock.now
        _ = item.makeSize(initialWidth, oldWidth: item.width)
        guard let blockWidth = item.geometry?.blockWidth else { return nil }
        let secondSizeStarted = PlatformClock.now
        _ = item.makeSize(min(800, column + item.width - blockWidth), oldWidth: item.width)
        let linesStarted = PlatformClock.now
        guard let contentFrame = item.geometry?.contentFrame, let text = item.previewText, text.lineCount > 0 else { return nil }
        let layout = text

        let cropX = ChatCompactRowGeometry.listLeftInset(avatarColumn: ChatCompactChrome.listAvatarColumn(interaction))
        let cropY = ChatCompactRowGeometry.listTopOffset - 4
        let size = CGSize(width: column, height: max(0, item.height - cropY))
        let textOrigin = CGPoint(x: contentFrame.minX - cropX, y: contentFrame.minY - cropY)
        let lineBottoms = lineBottoms(for: layout)
        let collapsed = lineBottoms.count > 10 ? min(size.height, textOrigin.y + lineBottoms[9]) : nil
        let textLineBottoms = textLineBottoms(for: layout)
        let shortCollapsed = textLineBottoms.count > 4 ? min(size.height, textOrigin.y + textLineBottoms[2]) : nil
        let shortLineEnd = shortCollapsed == nil ? nil : textLineEnd(for: layout, index: 2).map { CGPoint(x: textOrigin.x + $0.x, y: textOrigin.y + $0.y) }
        let linesEnded = PlatformClock.now
        let sections = String(format: "item %.1f size %.1f+%.1f lines %.1f", (firstSizeStarted - itemStarted) * 1000, (secondSizeStarted - firstSizeStarted) * 1000, (linesStarted - secondSizeStarted) * 1000, (linesEnded - linesStarted) * 1000)
        let owners = ChatPreviewNewsOwners()
        var content = NewsContent(size: size, textOrigin: textOrigin, collapsedHeight: collapsed, shortCollapsedHeight: shortCollapsed, shortCollapsedLineEnd: shortLineEnd, makeView: {
            owners.hold(ChatDirectPreviewMount(item: item, frame: CGRect(x: -cropX, y: -cropY, width: item.width, height: item.height), document: document, news: true))
        }, claimOwner: owners.claim)
        content.sections = sections
        return content
    }

    public static func openNativeLink(_ hit: PlatformHost, atWindowPoint point: NSPoint) -> Bool {
        ChatPreviewChromeSurface.owner(of: hit)?.openLink(atWindowPoint: point) ?? false
    }

    public struct NewsBody {
        public let size: CGSize
        public let textOrigin: CGPoint
        public let collapsedHeight: CGFloat?
        public let shortCollapsedHeight: CGFloat?
        public let shortCollapsedLineEnd: CGPoint?
        public let text: LoomHostTextLayout
        public let openLink: (String) -> Bool
        public let linkInfo: (String) -> (String, String)?
        public var sections: String = ""
    }

    private static let newsTextTop: CGFloat = 4

    public struct NewsPreview {
        public let size: CGSize
        public let origin: CGPoint
        public let parts: [(text: LoomHostTextLayout, origin: CGPoint)]
        public let under: Value
        public let over: Value
        public let anchors: Value
        public let openLink: (String) -> Bool
        public let open: (String) -> Bool
        public var sections: String = ""
    }

    public static var drawnImageSource: LoomImageSource {
        ChatLoomDrawnPreviewImages.shared
    }

    public static func makeNewsPreview(for message: EngineRawMessage, column: CGFloat, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> NewsPreview? {
        let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, .list, .Short(rank: nil, rankType: .none, header: .short), nil, .init())
        let layoutStarted = PlatformClock.now
        guard let layout = ChatLoomDrawnNewsPreview.layout(message, entry: entry, interaction: interaction, presentation: presentation) else { return nil }
        let measureStarted = PlatformClock.now
        layout.measure(width: column)
        let hostStarted = PlatformClock.now
        let host = ChatLoomDrawnNewsPreviewHost(layout)
        guard let drawn = ChatLoomDrawnNewsPreview.prepare(layout, message: message, host: host, scale: System.backingScale) else { return nil }
        let hostEnded = PlatformClock.now
        let rowTop = ChatCompactRowGeometry.listTopOffset
        let cropY = rowTop - newsTextTop
        let content = ChatCompactRowGeometry.webpageInset + drawn.size.height
        let rowHeight = max(ChatCompactRowGeometry.rightHeight + 8, content + rowTop * 2)
        let size = CGSize(width: column, height: max(0, rowHeight - cropY))
        let above = message.webpagePreviewAttribute?.leadingPreview == true
        let origin = CGPoint(x: 0, y: rowTop - cropY + (above ? 1 : content - drawn.size.height))
        let anchors: [Value] = drawn.anchors.map { anchor in
            .record(LoomRecord(["id": .string(anchor.id), "x": .double(Double(anchor.frame.minX)), "y": .double(Double(anchor.frame.minY)),
                                "w": .double(Double(anchor.frame.width)), "h": .double(Double(anchor.frame.height))]))
        }
        let links = ChatLoomDrawnNewsBody.targets(drawn.links)
        var preview = NewsPreview(size: size, origin: origin, parts: drawn.parts.map { ($0.text, $0.origin) }, under: .list(drawn.under), over: .list(drawn.over),
                                  anchors: .list(anchors), openLink: { target in
            withExtendedLifetime(host) {
                ChatLoomDrawnNewsBody.open(target, in: links)
            }
        }, open: { anchor in
            ChatLoomDrawnNewsPreview.open(anchor, layout: layout)
        })
        preview.sections = String(format: "layout %.2f measure %.2f host %.2f", (measureStarted - layoutStarted) * 1000, (hostStarted - measureStarted) * 1000,
                                  (hostEnded - hostStarted) * 1000)
        return preview
    }

    public static func chatBubblePrepareCost(for message: EngineRawMessage, width: CGFloat, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> Double? {
        let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
        let started = PlatformClock.now
        guard let item = ChatCompactTextItem(CGSize(width: width, height: 0), entry: entry, interaction: interaction,
                                             presentation: presentation, channelCommentButton: nil) else { return nil }
        _ = item.makeSize(width, oldWidth: 0)
        guard let row = item.textRowLayout(width: width, textOffset: 0) else { return nil }
        if !row.hidesBody {
            let body = row.body
            let textUse = row.families.intersection([.links, .entities, .richText])
            var ranges: [(range: NSRange, target: String)] = []
            if textUse.contains(.links) {
                ranges = ChatLoomTextBubble.links(body.layout, prefix: "t").ranges
            }
            _ = ChatLoomTextBubble.hostLayout(body.layout, drawingSize: body.drawingSize, paletteIdentity: 0, links: ranges, fold: body.fold)
        }
        return (PlatformClock.now - started) * 1000
    }

    public static func makeNewsBody(for message: EngineRawMessage, column: CGFloat, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> NewsBody? {
        let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, .list, .Short(rank: nil, rankType: .none, header: .short), nil, .init())
        let itemStarted = PlatformClock.now
        guard let item = ChatCompactTextItem(CGSize(width: column, height: 0), entry: entry, interaction: interaction,
                                             presentation: presentation, channelCommentButton: nil, preview: .news),
              let news = item.newsInteractions else { return nil }
        let measureStarted = PlatformClock.now
        let spans = item.textSpans
        let fast = !spans.spoilerRanges.isEmpty || !spans.emojis.isEmpty || ChatCompactTextEntry.hasBlocks(message, replacement: nil) ? nil
            : ChatLoomDrawnNewsBody.host(spans, width: column, interactions: news.interactions, strokeLinks: presentation.chat.bubble(item.isIncoming, false).strokeLinks)
        let fastHost = fast?.host
        let body = fastHost == nil ? item.newsText(width: column) : nil
        guard fastHost != nil || body.map({ $0.lineCount > 0 }) == true else { return nil }
        let hostStarted = PlatformClock.now
        let prepared = fast.map { ChatLoomDrawnNewsBody.prepare($0.host, value: $0.spans, interactions: news.interactions, mayItems: news.mayItems) }
            ?? body.flatMap(ChatLoomDrawnNewsBody.prepare)
        guard let drawn = prepared else { return nil }
        let linesStarted = PlatformClock.now
        let rowTop = ChatCompactRowGeometry.listTopOffset
        let cropY = rowTop - newsTextTop
        let textHeight = fastHost?.size.height ?? body?.layoutSize.height ?? 0
        let rowHeight = max(ChatCompactRowGeometry.rightHeight + 8, textHeight + rowTop * 2)
        let size = CGSize(width: column, height: max(0, rowHeight - cropY))
        let textOrigin = CGPoint(x: 0, y: rowTop - cropY)
        let layout = body.flatMap { $0.lineCount > 4 ? $0 : nil }
        var lineBottoms: [CGFloat] = []
        var textLineBottoms: [CGFloat] = []
        if let fastHost, fastHost.lines.count > 4 {
            lineBottoms = ChatLoomDrawnNewsBody.lineBottoms(fastHost, textOnly: false)
            textLineBottoms = ChatLoomDrawnNewsBody.lineBottoms(fastHost, textOnly: true)
        } else if let layout {
            lineBottoms = Self.lineBottoms(for: layout)
            textLineBottoms = Self.textLineBottoms(for: layout)
        }
        let collapsed = lineBottoms.count > 10 ? min(size.height, textOrigin.y + lineBottoms[9]) : nil
        let shortCollapsed = textLineBottoms.count > 4 ? min(size.height, textOrigin.y + textLineBottoms[2]) : nil
        let lineEnd = shortCollapsed == nil ? nil : fastHost.map { ChatLoomDrawnNewsBody.textLineEnd($0, index: 2) } ?? layout.flatMap { textLineEnd(for: $0, index: 2) }
        let shortLineEnd = lineEnd.map { CGPoint(x: textOrigin.x + $0.x, y: textOrigin.y + $0.y) }
        let linesEnded = PlatformClock.now
        let links = ChatLoomDrawnNewsBody.targets(drawn.links)
        var newsBody = NewsBody(size: size, textOrigin: textOrigin, collapsedHeight: collapsed, shortCollapsedHeight: shortCollapsed,
                                shortCollapsedLineEnd: shortLineEnd, text: drawn.text, openLink: { target in
            ChatLoomDrawnNewsBody.open(target, in: links)
        }, linkInfo: { target in
            guard let link = links[target], let value = link.interactions.resolveLink(link.value), !value.isEmpty else { return nil }
            let type = link.interactions.makeLinkType((link.value, value))
            return (value, link.interactions.localizeLinkCopy(type))
        })
        newsBody.sections = String(format: "item %.2f measure %.2f host %.2f lines %.2f", (measureStarted - itemStarted) * 1000, (hostStarted - measureStarted) * 1000,
                               (linesStarted - hostStarted) * 1000, (linesEnded - linesStarted) * 1000) + (fastHost == nil ? " path layout" : " path fast")
        return newsBody
    }

    private static func textLineEnd(for layout: TelegramTextLayout, index: Int) -> CGPoint? {
        let lines = layout.lines.filter { hasText($0, in: layout.label.string) }
        guard lines.indices.contains(index) else { return nil }
        let line = lines[index]
        let width = line.line.width - line.line.trailingWhitespace
        return CGPoint(x: line.frame.minX + max(0, width), y: line.frame.minY)
    }

    private static func textLineBottoms(for layout: TelegramTextLayout) -> [CGFloat] {
        layout.lines.compactMap { hasText($0, in: layout.label.string) ? bottom(of: $0, in: layout) : nil }
    }

    private static func lineBottoms(for layout: TelegramTextLayout) -> [CGFloat] {
        layout.lines.compactMap { bottom(of: $0, in: layout) }
    }

    private static func hasText(_ line: TelegramTextLayout.Shape.Line, in string: String) -> Bool {
        guard line.range.location >= 0, NSMaxRange(line.range) <= (string as NSString).length else { return false }
        return !(string as NSString).substring(with: line.range).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func bottom(of line: TelegramTextLayout.Shape.Line, in layout: TelegramTextLayout) -> CGFloat? {
        let bottom = ceil(line.frame.minY + line.line.metrics.descent)
        return bottom <= layout.size.height + 1 ? bottom : nil
    }
}

private final class ChatPreviewNewsOwners {
    private var pending: [ObjectIdentifier: ChatDirectPreviewMount] = [:]

    func hold(_ mount: ChatDirectPreviewMount) -> LoomHost {
        pending[ObjectIdentifier(mount.view)] = mount
        return mount.view
    }

    func claim(_ view: AnyObject) -> AnyObject? {
        pending.removeValue(forKey: ObjectIdentifier(view))
    }
}

final class ChatDirectPreviewMount: HostedRowPreviewMount {
    var view: any LoomPageView { chrome.view }

    private let chrome: ChatPreviewChromeSurface
    private let content: ChatPreviewRowContent
    private var item: ChatCompactTextItem
    private let news: Bool
    private let menu = MetaDisposable()
    private var menuRevision = 0

    convenience init?(item: ChatCompactTextItem, frame: CGRect, news: Bool = false) {
        guard let document = ChatPreviewRowPlan.document else { return nil }
        self.init(item: item, frame: frame, document: document, news: news)
    }

    init(item: ChatCompactTextItem, frame: CGRect, document: Document, news: Bool) {
        let chrome = ChatPreviewChromeSurface(document: document, app: (item.chatInteraction.interactionContext as? LoomUIContextProviding)?.loomUI.context)
        self.chrome = chrome
        self.item = item
        self.news = news
        content = ChatPreviewRowContent(chrome: chrome)
        content.showsChrome = !news
        view.hostHitTest = { [weak self] point, fallback in
            let hit = fallback()
            guard let self else { return hit }
            return content.filterHit(hit, at: point, from: view.superview) as? LoomPlatformView
        }
        chrome.page.onEvent = { [weak self] event, values in
            guard let self else { return }
            switch event {
            case "menu": if let event = view.menuInput { showMenu(event) }
            case "previewAuthorLink": if let target = values.first?.asString, let id = values.last?.asString { self.chrome.openAuthor(target, id: id) }
            case "previewLink", "previewCode", "previewDate": self.chrome.body.perform(event, values)
            default: self.item.performSpoken(event, values)
            }
        }
        _ = bind(item, in: frame, animated: false)
    }

    deinit {
        menu.dispose()
    }

    func bind(_ item: HostedRowItem, in frame: CGRect, animated: Bool) -> Bool {
        guard let item = item as? ChatCompactTextItem, item.mountsOrdinaryPreviewDirectly != news else { return false }
        if self.item.stableId != item.stableId { cancelMenu() }
        self.item = item
        view.frame = frame
        view.publish("previewRow", item.spoken)
        content.bind(item, size: frame.size, animated: animated)
        return true
    }

    func place(in frame: CGRect) {
        guard view.frame != frame else { return }
        view.frame = frame
        content.updateLayout(size: frame.size)
    }

    func updateBackground(animated: Bool, rotated: Bool) {
        content.updateBackground(animated: animated, rotated: rotated)
    }

    private func cancelMenu() {
        menuRevision &+= 1
        menu.set(nil)
    }

    private func showMenu(_ event: PlatformInputEvent) {
        cancelMenu()
        let revision = menuRevision
        let item = self.item
        let items = item.menuItems(in: view.convert(event.locationInWindow, from: nil)) |> deliverOnMainQueue |> take(1)
        let sources = ChatLoomDrawnRowNative.rowMenuSources(items, addition: item.menuAdditionView, side: item.menuSideView)
        let disposable = sources.start(next: { [weak self, weak item] items, top, side in
            guard let self, let item, self.menuRevision == revision else { return }
            self.view.showMenu(items, event: event, appearance: item.menuPresentation, topWindow: top, sideWindow: side) { [weak self] in
                guard let self, self.menuRevision == revision else { return }
                self.cancelMenu()
            }
        })
        if menuRevision == revision {
            menu.set(disposable)
        } else {
            disposable.dispose()
        }
    }
}

private final class ChatPreviewRowContent {
    private let chrome: ChatPreviewChromeSurface
    private var row: any LoomPageView { chrome.view }
    private var backdrop: ChatPreviewBackdrop { chrome.backdrop }
    private var shell: ChatPreviewShell?
    private var bodyText: ChatDrawnSelectableText? { chrome.body.text }
    private var stamp: ChatPreviewStamp?
    private var avatarArtwork: ChatLoomAvatar?
    private var replySurface: ChatLoomReplySurface?
    private var author: TelegramTextLayout?
    private var badge: TelegramTextLayout?
    private var rotated = false
    var showsChrome = true

    private var item: ChatCompactTextItem?

    init(chrome: ChatPreviewChromeSurface) {
        self.chrome = chrome
    }

    func bind(_ item: ChatCompactTextItem, size: CGSize, animated: Bool) {
        self.item = item
        bindBody(item)
        let right = item.geometry?.rightFrames
        let plan = ChatPreviewRowPlan.bind(item, chrome: showsChrome, right: right)
        bindReply(item)
        let header = item.isList ? item.listHeader : item.chrome.header
        switch plan?["author"]?.asString {
        case "list": author = label(item.listAuthor, width: item.listAuthor?.layoutSize.width)
        case "bubble": author = label(header?.author, width: item.listAuthor?.layoutSize.width)
        default: author = nil
        }
        badge = plan?["badge"]?.isTruthy == true ? label(header?.badge) : nil
        updateAvatar(item, shown: plan?["avatar"]?.isTruthy == true)
        let presentation = item.presentation
        let color = item.isBubbled ? presentation.chat.bubble(item.isIncoming, true).background : .clear
        bindBackdrop(item, shown: plan?["bubble"]?.isTruthy == true)
        if let plan, plan["stamp"]?.isTruthy == true, let right, let date = label(item.date) {
            stamp = ChatPreviewStamp(date: date, dateFrame: right.date, stateImage: item.stateIcon,
                                              stateFrame: ChatScreenLoomLayout.rect(plan["state"]),
                                              readImage: item.readIcon, readFrame: ChatScreenLoomLayout.rect(plan["read"]),
                                              background: color, radius: CGFloat(plan["stampRadius"]?.asDouble ?? 0), tooltip: item.fullDate)
        } else {
            stamp = nil
        }
        updateFrames(size: size, item: item, animated: animated)
    }

    func filterHit(_ hit: PlatformHost?, at point: NSPoint, from source: PlatformHost?) -> PlatformHost? {
        guard item?.chatInteraction.disableSelectAbility == true, hit === row else { return hit }
        let local = row.point(point, fromHost: source)
        let takes = row.linkTarget(at: local) != nil || backdrop.frame?.contains(local) == true || chrome.body.takesPress(at: local)
        return takes ? row : nil
    }

    private func bindBody(_ item: ChatCompactTextItem) {
        let ordinary = item.mountsOrdinaryPreviewDirectly && showsChrome
        guard let text = item.previewText else {
            shell = nil
            return chrome.body.update(nil, prepared: nil, copies: false)
        }
        let copies = text.mayItems && item.message?.isCopyProtected(cachedData: item.chatInteraction.presentation.cachedData) != true
        let prepared = ChatPreviewBody.prepare(text, copies: copies, zeroWidthHost: ordinary ? item.body?.host : nil)
        chrome.wear(dark: item.presentation.colors.isDark, selection: text.selectText.cgColor)
        chrome.body.update(text, prepared: prepared, copies: copies && !item.chatInteraction.disableSelectAbility)
        shell = prepared.layout == nil ? shell ?? ChatPreviewShell() : nil
        shell?.update(text, links: prepared.links)
    }

    private func updateAvatar(_ item: ChatCompactTextItem, shown: Bool) {
        guard shown, let peer = item.peer, let document = ChatPreviewRowPlan.document else { return avatarArtwork = nil }
        let artwork = avatarArtwork ?? ChatLoomAvatar(document)
        artwork.update(item, peer: EnginePeer(peer))
        avatarArtwork = artwork
    }

    private func bindReply(_ item: ChatCompactTextItem) {
        guard let model = item.previewReply, let document = ChatPreviewRowPlan.document else { return replySurface = nil }
        var palette: LoomTheme = item.presentation.colors.isDark ? .dark : .light
        let bounds = CGRect(origin: .zero, size: model.size)
        let surface = replySurface ?? ChatLoomReplySurface(context: model.context, document: document, bounds: bounds, theme: palette)
        surface.view.frame.size = model.size
        if surface.view.theme.isDark != palette.isDark {
            palette.images = surface.view.theme.images
            surface.page.update(context: LoomUIContext(theme: palette, localize: { $0 }), themeOnly: true)
        }
        surface.view.set("replySpeech", .list([model.headerSpans, model.messageSpans].compactMap { $0.map { .string($0.spoken) } }))
        surface.updateTextPreview(model: model, frame: bounds)
        surface.page.onEvent = { [weak item] event, _ in
            guard event == "openReply", let item, let message = item.message else { return }
            item.chatInteraction.focusInputField()
            ChatHistoryRowActions.openReplyMessage(message, interaction: item.chatInteraction)
        }
        replySurface = surface
    }

    private func placeParts() {
        chrome.place([shell.map { ("body", $0.view, String.spokenLabel($0.text?.value.spoken ?? "")) }, replySurface.map { ("reply", $0.view, nil) },
                      avatarArtwork.map { ("avatar", $0.view, nil) }].compactMap { $0 })
    }

    func updateLayout(size: CGSize) {
        guard let item else { return }
        updateFrames(size: size, item: item, animated: false)
    }

    private func updateFrames(size: CGSize, item: ChatCompactTextItem, animated: Bool) {
        guard let plan = ChatPreviewRowPlan.layout(item, width: size.width, body: bodyText?.layoutSize,
                                                   author: author?.layoutSize, badge: badge?.layoutSize) else {
            chrome.body.place(.zero)
            chrome.show(nil, at: .zero)
            return placeParts()
        }
        let rect = ChatScreenLoomLayout.rect
        guard let bubbleFrame = rect(plan["bubble"]), let bodyFrame = rect(plan["body"]), let stampFrame = rect(plan["stamp"]),
              let avatarFrame = rect(plan["avatar"]), let authorFrame = rect(plan["author"]), let badgeFrame = rect(plan["badge"]),
              let badgeBackground = rect(plan["badgeBackground"]) else { return }
        backdrop.place(bubbleFrame)
        shell?.view.frame = bodyFrame
        chrome.body.place(bodyFrame)
        chrome.show(stamp, at: stampFrame)
        if let frame = rect(plan["reply"]) {
            replySurface?.view.frame = frame
        }
        avatarArtwork?.view.frame = avatarFrame
        avatarArtwork?.view.updateNow()
        placeParts()
        chrome.update(author: author, authorFrame: authorFrame, badge: badge, frame: badgeFrame,
                      background: (item.isList ? item.listHeader : item.chrome.header)?.badgeBox,
                      backgroundFrame: badgeBackground, animated: animated,
                      isMemberTagPreview: item.chatInteraction.isMemberTagPreview)
        updateBackground(animated: false, rotated: rotated)
    }

    func updateBackground(animated: Bool, rotated: Bool) {
        self.rotated = rotated
        guard let bubbleFrame = backdrop.frame, let item else { return }
        guard let plan = ChatPreviewRowPlan.gradient(row: row.frame, bubble: bubbleFrame, gradient: item.chatInteraction.getGradientOffsetRect(),
                                                     animated: animated, visibleHeight: animated ? row.visibleRect.height : 0) else { return }
        backdrop.placeGradient(plan["rect"] ?? .null, size: plan["size"] ?? .null, duration: plan["duration"] ?? .null, rotated: rotated)
    }

    private func bindBackdrop(_ item: ChatCompactTextItem, shown: Bool) {
        guard shown else { return backdrop.hide() }
        let presentation = item.presentation
        let fill = item.isIncoming ? presentation.icons[.chatGradientBubble_incoming] : presentation.icons[.chatGradientBubble_outgoing]
        backdrop.update(mask: item.isBubbled ? item.mask : nil, fill: fill,
                       base: presentation.chat.bubble(item.isIncoming, item.isBubbled).bubbleBackground)
    }

    private func label(_ text: ChatHostSelectableText?, width: CGFloat? = nil) -> TelegramTextLayout? {
        guard let text else { return nil }
        let width = width ?? .greatestFiniteMagnitude
        let layout = text.spans?.paragraph.layout(width: width, lineLimit: 1)
            ?? TelegramTextLayout(LoomCoreTextBackend.Label(text.value.string, font: .normal(.text)), width: width, lineLimit: 1)
        return layout.selectable(interactions: text.interactions, mayItems: false)
    }
}

final class ChatPreviewBackdrop {
    private unowned let page: LoomApplicationPage
    private var view: any LoomPageView { page.platformView }
    private(set) var images: [String: LoomPixelImage] = [:]
    private var revision = 0
    private var source: (mask: LoomPixelImage?, insets: PlatformEdgeInsets, fill: LoomPixelImage)?
    private(set) var frame: CGRect?
    private var base = Value.null
    private var gradient: [Value] = []

    init(page: LoomApplicationPage) { self.page = page }

    func update(mask: (LoomPixelImage, PlatformEdgeInsets)?, fill: LoomPixelImage, base: PlatformColor) {
        let changed = source?.mask !== mask?.0 || source?.fill !== fill || source?.insets ?? .zero != mask?.1 ?? .zero
        if changed {
            revision &+= 1
            source = (mask?.0, mask?.1 ?? .zero, fill)
            images = [:]
            gradient = []
        }
        let color = Value.string(ChatLoomTextBubble.color(base))
        guard changed || self.base != color else { return }
        self.base = color
        publish()
    }

    func hide() {
        guard source != nil else { return }
        (source, frame, images, gradient) = (nil, nil, [:], [])
        view.dispatch("showPreviewBackdrop", [.null])
    }

    func place(_ frame: CGRect) {
        guard source != nil, frame != self.frame else { return }
        self.frame = frame
        publish()
    }

    func placeGradient(_ rect: Value, size: Value, duration: Value, rotated: Bool) {
        let arguments = [rect, size, duration, .bool(rotated)]
        guard source != nil, arguments != gradient else { return }
        gradient = arguments
        view.dispatch("placePreviewBackdropGradient", arguments)
        view.updateNow()
    }

    private func publish() {
        guard let source, let frame else { return }
        var record: [String: Value] = ["x": .double(frame.minX), "y": .double(frame.minY), "w": .double(frame.width), "h": .double(frame.height), "base": base, "fill": .null, "mask": .null]
        if let mask = source.mask {
            let insets = source.insets
            let assetScale = CGFloat(mask.width) / (insets.left + insets.right + 1)
            if assetScale.isFinite, assetScale > 0 {
                let maskName = "preview-backdrop-mask-\(revision)"
                let fillName = "preview-backdrop-fill-\(revision)"
                images = [maskName: mask, fillName: source.fill]
                record["mask"] = .string(maskName)
                record["fill"] = .string(fillName)
                record["slice"] = .string("slice \(insets.top) \(insets.left) \(insets.bottom) \(insets.right)")
                record["assetScale"] = .double(Double(assetScale))
            }
        }
        view.dispatch("showPreviewBackdrop", [.record(LoomRecord(record))])
        if !gradient.isEmpty { view.dispatch("placePreviewBackdropGradient", gradient) }
    }
}

private enum ChatPreviewRowPlan {
    static let document = ChatLoomAvatar.document
    private static let runtime = document.map { Rules(document: $0, trust: .app) }

    private static func output(_ handler: String, _ arguments: [Value]) -> LoomRecord? {
        guard case let .record(plan)? = runtime?.run(handler, arguments, reading: "output") else { return nil }
        return plan
    }

    private static func size(_ size: CGSize?) -> Value {
        size.map { .list([.double(Double($0.width)), .double(Double($0.height))]) } ?? .null
    }

    static func bind(_ item: ChatCompactTextItem, chrome: Bool, right: ChatCompactRowGeometry.RightFrames?) -> LoomRecord? {
        let rect = ChatScreenLoomLayout.rectValue
        let premium = item.peer?.isPremium == true
        let video = item.peer?.hasVideo == true
        return output("bind", [.record([
            "chrome": .bool(chrome), "list": .bool(item.isList), "bubbled": .bool(item.isBubbled),
            "listHeader": .bool(item.listHeader != nil), "floatingAvatar": .bool(item.canHasFloatingPhoto),
            "premium": .bool(premium), "video": .bool(video),
            "animationsLite": .bool(isLite(.animations)),
            "stampHeight": .double(Double(ChatCompactRowGeometry.rightHeight)), "rtl": .bool(LoomView.interfaceRightToLeft),
            "state": right?.state.map(rect) ?? .null, "read": right?.read.map(rect) ?? .null
        ])])
    }

    static func layout(_ item: ChatCompactTextItem, width: CGFloat, body: CGSize?, author: CGSize?, badge: CGSize?) -> LoomRecord? {
        guard let geometry = item.geometry else { return nil }
        let rect = ChatScreenLoomLayout.rectValue
        let padding = ChatRowGeometry.adminBadgePadding
        return output("layout", [.record([
            "width": .double(Double(width)), "measuredWidth": .double(Double(item.width)), "measuredHeight": .double(Double(item.height)),
            "leftInset": .double(Double(item.leftInset)), "list": .bool(item.isList), "bubbled": .bool(item.isBubbled),
            "incoming": .bool(item.isIncoming), "bubbleTop": .double(Double(ChatCompactRowGeometry.topOffset)), "listTop": .double(Double(ChatCompactRowGeometry.listTopOffset)),
            "bubbleInset": .double(Double(ChatCompactRowGeometry.bubbleInset)), "badgeGap": .double(Double(ChatRowGeometry.listAdminBadgeSpacing(statusWidth: 0))),
            "bubble": rect(geometry.bubbleFrame), "content": rect(geometry.contentFrame), "stamp": rect(geometry.stampFrame),
            "author": size(author), "badge": size(badge), "body": size(body), "reply": size(item.previewReply?.size),
            "badgePadding": .list([.double(Double(padding.left)), .double(Double(padding.top)), .double(Double(padding.right)), .double(Double(padding.bottom))])
        ])])
    }

    static func gradient(row: CGRect, bubble: CGRect, gradient: CGRect, animated: Bool, visibleHeight: CGFloat) -> LoomRecord? {
        let rect = ChatScreenLoomLayout.rectValue
        return output("gradient", [rect(row), rect(bubble), rect(gradient), .bool(animated), .double(Double(visibleHeight))])
    }
}

final class ChatPreviewStamp {
    let date: TelegramTextLayout
    let dateFrame: CGRect?
    let stateImage: LoomPixelImage?
    let stateFrame: CGRect?
    let readImage: LoomPixelImage?
    let readFrame: CGRect?
    let background: PlatformColor
    let radius: CGFloat
    let tooltip: String?

    init(date: TelegramTextLayout, dateFrame: CGRect?, stateImage: LoomPixelImage?, stateFrame: CGRect?, readImage: LoomPixelImage?,
         readFrame: CGRect?, background: PlatformColor, radius: CGFloat, tooltip: String?) {
        self.date = date
        self.dateFrame = dateFrame
        self.stateImage = stateImage
        self.stateFrame = stateFrame
        self.readImage = readImage
        self.readFrame = readFrame
        self.background = background
        self.radius = radius
        self.tooltip = tooltip
    }
}

final class ChatPreviewBody {
    struct Prepared {
        let layout: LoomHostTextLayout?
        let links: [String: ChatLoomTextBubble.Link]
        var codeCopies: [ChatLoomDrawnTextRun] = []
        var dates: [TextViewFormattedDateData] = []
    }

    private unowned let chrome: ChatPreviewChromeSurface
    private let registry: LoomHostText
    private(set) var text: ChatDrawnSelectableText?
    private(set) var links: [String: ChatLoomTextBubble.Link] = [:]
    private(set) var frame = CGRect.zero
    private var prepared: Prepared?
    private var spans = Value.null
    private var way = "never"
    var presentDateMenu: (TextViewFormattedDateData, PlatformInputEvent, any LoomPageView) -> Void = { date, event, view in
        guard let pick = date.menuPick else { return }
        LoomMenuHost.show(TextViewFormattedDateData.menuDocument, bundle: LoomMenuHost.bundle, data: date.menuData(), event: event, for: view, pick: pick)
    }

    init(chrome: ChatPreviewChromeSurface, registry: LoomHostText) {
        self.chrome = chrome
        self.registry = registry
    }

    static func prepare(_ text: ChatDrawnSelectableText, copies: Bool, zeroWidthHost: LoomHostTextLayout? = nil) -> Prepared {
        let table = ChatLoomTextBubble.links(text, prefix: "preview")
        let links = copies ? table.values : table.values.filter { !isCopyLink($0.value) }
        let ranges = table.ranges.filter { links[$0.target] != nil }
        let measured = ChatLoomTextBubble.textFamilies(text).flatMap { _ in
            ChatLoomTextBubble.hostLayout(text, drawingSize: text.layoutSize, paletteIdentity: 0, links: ranges)
                ?? ChatLoomTextBubble.hostLayout(text, drawingSize: text.layoutSize, paletteIdentity: 0)?.withLinks(ranges, paletteIdentity: 0)
        }
        let host = measured ?? zeroWidthHost.flatMap { Self.zeroWidthLayout($0, text: text)?.withLinks(ranges, paletteIdentity: 0) }
        guard let host, host.supported else { return Prepared(layout: nil, links: links) }
        let codeCopies = ChatLoomDrawnHostText.runs(part: "body", layout: text, origin: .zero, fold: nil).filter {
            if case .codeCopy = $0.kind { return true }
            return false
        }
        let dates = text.value.dateRuns
        let actions = codeCopies.enumerated().map { LoomHostTextAction(rect: $1.frame, id: "code", payload: .int($0)) }
            + dates.enumerated().map { LoomHostTextAction(range: $1.range, id: "date", payload: .int($0)) }
        return Prepared(layout: actions.isEmpty ? host : host.withActions(actions), links: links, codeCopies: codeCopies, dates: dates.map(\.data))
    }

    private static func zeroWidthLayout(_ host: LoomHostTextLayout, text: ChatDrawnSelectableText) -> LoomHostTextLayout? {
        guard host.supported, host.size.width == 0, host.size == text.layoutSize, host.size.height.isFinite, host.size.height > 0,
              host.lineHeight.isFinite, host.lineHeight > 0, !host.lines.isEmpty, host.lines.count == host.origins.count,
              host.origins.allSatisfy({ $0.x.isFinite && $0.y.isFinite }),
              host.backgroundFills.isEmpty, host.fills.isEmpty, host.lineFills.allSatisfy({ $0.isEmpty }),
              host.spoilers.isEmpty, host.spoilerMaskBounds == nil, host.emojis.isEmpty, host.decoration == nil else { return nil }
        let string = text.value.string
        guard !string.isEmpty, string.utf16.elementsEqual((host.string as String).utf16), string.unicodeScalars.allSatisfy({
            CharacterSet.whitespacesAndNewlines.contains($0) || $0.value == 0x200B
        }) else { return nil }
        return host
    }

    private static func isCopyLink(_ link: ChatLoomTextBubble.Link) -> Bool {
        let label = link.layout.value.substring(link.range) ?? ""
        return link.layout.interactions.makeLinkType((link.value, label)) == .code
    }

    func update(_ text: ChatDrawnSelectableText?, prepared: Prepared?, copies: Bool) {
        self.text = text
        self.prepared = prepared
        links = prepared?.links ?? [:]
        way = copies && (text?.layoutSize.width ?? 0) > 0 ? "page" : "never"
        spans = .null
        if let text, let layout = prepared?.layout {
            spans = LoomHostText.spans(id: "body", generation: registry.register("body", layout.withPaletteIdentity(chrome.view.theme.identity)), text: text.value.string)
        } else {
            registry.unregister("body")
        }
        chrome.view.acceptsFocus = way == "page"
    }

    func place(_ frame: CGRect) {
        self.frame = frame
        guard let text, !spans.isNull else { return chrome.view.publish("previewBody", .null) }
        chrome.view.publish("previewBody", .record([
            "frame": ChatScreenLoomLayout.rectValue(frame), "spans": spans, "sel": .string(way), "linked": .bool(!links.isEmpty),
            "speech": .string(String.spokenLabel(text.value.spoken)), "smooth": .bool((Platform.current.screens.main?.backingScaleFactor ?? 1) == 1)
        ]))
    }

    func takesPress(at point: CGPoint) -> Bool {
        guard let layout = prepared?.layout, frame.contains(point) else { return false }
        return !layout.actions.isEmpty || !layout.spoilers.isEmpty
    }

    func perform(_ action: String, _ values: [Value]) {
        switch action {
        case "previewLink":
            if let target = values.first?.asString { open(target) }
        case "previewCode":
            if let index = values.first?.asInt, let copies = prepared?.codeCopies, copies.indices.contains(index) {
                _ = copies[index].copyCode(window: chrome.view.hostWindow)
            }
        case "previewDate":
            if let index = values.first?.asInt, let dates = prepared?.dates, dates.indices.contains(index) {
                openDate(dates[index], rect: ChatScreenLoomLayout.rect(values.dropFirst().first))
            }
        default: break
        }
    }

    func open(_ target: String) {
        guard let link = links[target] else { return }
        let view = chrome.view
        if let event = Platform.current.input.currentEvent, event.kind == .mouseUp, let window = view.window, event.hostWindow === window,
           let hit = link.layout.link(at: view.convert(event.locationInWindow, from: nil).offsetBy(dx: -frame.minX, dy: -frame.minY)),
           hit.3.width >= 1, hit.3.height >= 1, let image = LoomModalMorph.controlImage(view, rect: hit.3.offsetBy(dx: frame.minX, dy: frame.minY)) {
            LoomModalMorphContext.register(image: image, screenRect: window.convertToScreen(view.convert(hit.3.offsetBy(dx: frame.minX, dy: frame.minY), to: nil)))
        }
        link.layout.interactions.processURL(link.value)
    }

    private func openDate(_ date: TextViewFormattedDateData, rect: CGRect?) {
        guard date.menuPick != nil, let window = chrome.view.window else { return }
        let anchor = rect?.offsetBy(dx: frame.minX, dy: frame.minY)
        if let event = Platform.current.input.currentEvent, event.hostWindow === window, [.mouseDown, .mouseUp].contains(event.kind),
           anchor?.insetBy(dx: -2, dy: -2).contains(chrome.view.convert(event.locationInWindow, from: nil)) ?? true {
            presentDateMenu(date, event, chrome.view)
        } else if let anchor, let event = chrome.view.centeredMenuEvent(in: anchor) {
            presentDateMenu(date, event, chrome.view)
        }
    }
}

final class ChatPreviewShell {
    let view: LoomView
    private(set) var text: ChatDrawnSelectableText?
    private var links: [String: ChatLoomTextBubble.Link] = [:]
    private let hover = ChatTextLinkHover()
    private var spokenLinks: [(node: ChatPreviewShellLink, element: AnyObject)] = []
    private var revision = 0

    init?() {
        guard let document = try? LoomScreenSource.bundled(id: "chat.preview.shell", bundle: .module).bundledDocument() else { return nil }
        ChatPreviewShellPointer.install()
        view = LoomView(document: document, frame: .zero, trust: .app, rendersInitially: false)
        view.backgroundToken = "clear"
        (Hosts.current.pointerHandler(of: view) as? ChatPreviewShellPointer)?.linkTarget = { [weak self] in self?.target(at: $0) }
        view.hostAccessibilityChildren = { [weak self] defaults in
            guard let self, Platform.accessibilityTreeEnabled, view.window != nil else { return defaults() }
            return (defaults() ?? []) + spokenLinks.map(\.element)
        }
        view.allowsHitTest = { [weak self] in self?.target(at: $0) != nil }
        view.setPointerCursor { [weak self] in self?.cursor(at: $0).map { "\($0)" } }
        view.onEmit = { [weak self] event, arguments in
            if event == "previewLink", let target = arguments.first?.asString { self?.open(target) }
        }
        view.onWindowChange = { [weak self] change in
            if case .attachment(nil) = change { self?.hover.cancel() }
        }
    }

    func update(_ text: ChatDrawnSelectableText, links: [String: ChatLoomTextBubble.Link]) {
        self.text = text
        self.links = links
        hover.cancel()
        view.dispatch("resetShellPointer")
        view.set("spoken", .string(String.spokenLabel(text.value.spoken)))
        speakLinks(of: text)
    }

    func target(at point: CGPoint) -> String? {
        guard let text, let (_, _, range, _) = text.link(at: point) else { return nil }
        return links.first(where: { NSLocationInRange(range.location, $0.value.range) })?.key
    }

    private func open(_ target: String) {
        guard let link = links[target] else { return }
        link.layout.interactions.processURL(link.value)
    }

    private func cursor(at point: CGPoint) -> PlatformCursorShape? {
        guard let text, let target = target(at: point), let link = links[target] else {
            hover.cancel()
            return nil
        }
        hover.begin(link: link.value, range: link.range, in: text, over: view, isCurrent: { [weak self, weak text] in
            self != nil && self?.text === text
        })
        return .pointingHand
    }

    private func speakLinks(of text: ChatDrawnSelectableText) {
        revision &+= 1
        let revision = revision
        let positions: [Value] = links.map { target, link in
            .record(["target": .string(target), "location": .int(link.range.location)])
        }
        view.dispatch("orderShellLinks", [.list(positions)])
        spokenLinks = (view.value(of: "shellLinkOrder")?.asList ?? []).compactMap { value in
            guard let target = value.asString, let link = links[target] else { return nil }
            let label = String.spokenLabel(text.value.substring(link.range) ?? "")
            guard !label.isEmpty else { return nil }
            let node = ChatPreviewShellLink(label: label, view: view, enabled: { [weak self] in
                self?.revision == revision && self?.view.window != nil
            }, activate: { [weak self] in self?.open(target) })
            return (node, Platform.current.accessibility.element(for: node))
        }
    }
}

private final class ChatPreviewShellPointer: PointerHandler {
    private static let registration: Void = {
        LoomPlugins.register { _, document in
            document.meta["previewShell"]?.isTruthy == true ? Hosts.current.pointerPlugin(ChatPreviewShellPointer()) : nil
        }
    }()

    static func install() { _ = registration }

    var linkTarget: ((CGPoint) -> String?)?

    func detach(_ view: LoomView) { view.dispatch("resetShellPointer") }
    func windowChanged(_ view: LoomView) { view.dispatch("resetShellPointer") }

    func pressed(_ view: LoomView, at point: CGPoint, event: PlatformInputEvent) -> Bool {
        guard linkTarget?(point) != nil else { return false }
        return view.dispatch("shellPointerDown", [.int(event.clickCount), LoomView.keyModifiers(event.modifiers)]) && view.value(of: "shellPointerArmed")?.isTruthy == true
    }

    func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool {
        defer { view.dispatch("resetShellPointer") }
        let target = view.value(of: "shellPointerArmed")?.isTruthy == true ? linkTarget?(point) : nil
        guard view.dispatch("shellPointerUp", [target.map(Value.string) ?? .null]),
              let activated = view.value(of: "shellReleaseTarget")?.asString,
              let element = view.element(id: "shell") else { return false }
        return view.dispatchLink(activated, on: element, directInput: true)
    }
}

private final class ChatPreviewShellLink: PlatformAccessibilityNode {
    let label: String?
    private weak var view: LoomView?
    private let enabled: () -> Bool
    private let activate: () -> Void

    init(label: String, view: LoomView, enabled: @escaping () -> Bool, activate: @escaping () -> Void) {
        self.label = label
        self.view = view
        self.enabled = enabled
        self.activate = activate
    }

    var role: PlatformAccessibilityRole { .link }
    var parent: Any? { view.flatMap(Platform.current.accessibility.exposedAncestor) }
    var isEnabled: Bool { enabled() }
    var commands: [PlatformAccessibilityCommand] { [.press] }

    func perform(_ command: PlatformAccessibilityCommand) -> Bool {
        guard enabled() else { return false }
        activate()
        return true
    }
}
