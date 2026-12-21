import Cocoa
import ChatHistoryModel
import CoreText
import InlineStickerLayer
import InputDataUI
import InputTextView
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import TelegramUtils
import HostedRows
import LoomAppKit; import ColorEquality; import FoundationUtils; import Colors
import ChatCore
import ChatDrawnRows
import Strings

public enum ChatMessagePreview {
    public static func makeRow(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> HostedRowItem {
        if let text = ChatCompactTextItem(size, entry: entry, interaction: interaction, presentation: presentation, channelCommentButton: nil, preview: .message) {
            return text
        }
        if let action = ChatLoomHistoryServiceItem.action(in: entry), case .customText = action.action,
           let service = ChatCompactMediaItem.prepare({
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
        return ChatMessagePreviewWidgetItem(size, entry: entry, message: message, widget: widget, interaction: interaction, presentation: presentation, heightDidChange: heightDidChange)
    }

    public struct NewsContent {
        public let size: CGSize
        public let textOrigin: CGPoint
        public let collapsedHeight: CGFloat?
        public let shortCollapsedHeight: CGFloat?
        public let shortCollapsedLineEnd: CGPoint?
        public let makeView: () -> NSView
        public let claimOwner: (AnyObject) -> AnyObject?
        public var sections: String = ""
    }

    public static func makeNewsContent(for message: Message, column: CGFloat, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> NewsContent? {
        let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, .list, .Short(rank: nil, rankType: .none, header: .short), nil, .init())
        let initialWidth = column + 120
        let itemStarted = CACurrentMediaTime()
        guard let item = ChatCompactTextItem(CGSize(width: initialWidth, height: 0), entry: entry, interaction: interaction,
                                             presentation: presentation, channelCommentButton: nil, preview: .news),
              item.isNewsPreview, let document = ChatPreviewRowPlan.document else { return nil }
        let firstSizeStarted = CACurrentMediaTime()
        _ = item.makeSize(initialWidth, oldWidth: item.width)
        guard let blockWidth = item.geometry?.blockWidth else { return nil }
        let secondSizeStarted = CACurrentMediaTime()
        _ = item.makeSize(min(800, column + item.width - blockWidth), oldWidth: item.width)
        let linesStarted = CACurrentMediaTime()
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
        let linesEnded = CACurrentMediaTime()
        let sections = String(format: "item %.1f size %.1f+%.1f lines %.1f", (firstSizeStarted - itemStarted) * 1000, (secondSizeStarted - firstSizeStarted) * 1000, (linesStarted - secondSizeStarted) * 1000, (linesEnded - linesStarted) * 1000)
        let owners = ChatPreviewNewsOwners()
        var content = NewsContent(size: size, textOrigin: textOrigin, collapsedHeight: collapsed, shortCollapsedHeight: shortCollapsed, shortCollapsedLineEnd: shortLineEnd, makeView: {
            owners.hold(ChatDirectPreviewMount(item: item, frame: CGRect(x: -cropX, y: -cropY, width: item.width, height: item.height), document: document, news: true))
        }, claimOwner: owners.claim)
        content.sections = sections
        return content
    }

    public static func openNativeLink(_ hit: NSView, atWindowPoint point: NSPoint) -> Bool {
        ChatPreviewParagraph.owner(of: hit)?.openLink(atWindowPoint: point) ?? false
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

    public static func makeNewsPreview(for message: Message, column: CGFloat, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> NewsPreview? {
        let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, .list, .Short(rank: nil, rankType: .none, header: .short), nil, .init())
        let layoutStarted = CACurrentMediaTime()
        guard let layout = ChatLoomDrawnNewsPreview.layout(message, entry: entry, interaction: interaction, presentation: presentation) else { return nil }
        let measureStarted = CACurrentMediaTime()
        layout.measure(width: column)
        let hostStarted = CACurrentMediaTime()
        let host = ChatLoomDrawnNewsPreviewHost(layout)
        guard let drawn = ChatLoomDrawnNewsPreview.prepare(layout, message: message, host: host, scale: System.backingScale) else { return nil }
        let hostEnded = CACurrentMediaTime()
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

    public static func chatBubblePrepareCost(for message: Message, width: CGFloat, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> Double? {
        let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
        let started = CACurrentMediaTime()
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
        return (CACurrentMediaTime() - started) * 1000
    }

    public static func makeNewsBody(for message: Message, column: CGFloat, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> NewsBody? {
        let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, .list, .Short(rank: nil, rankType: .none, header: .short), nil, .init())
        let itemStarted = CACurrentMediaTime()
        guard let item = ChatCompactTextItem(CGSize(width: column, height: 0), entry: entry, interaction: interaction,
                                             presentation: presentation, channelCommentButton: nil, preview: .news),
              let news = item.newsInteractions else { return nil }
        let measureStarted = CACurrentMediaTime()
        let spans = item.textSpans
        let fast = !spans.spoilerRanges.isEmpty || !spans.emojis.isEmpty || ChatCompactTextEntry.hasBlocks(message, replacement: nil) ? nil
            : ChatLoomDrawnNewsBody.host(spans, width: column, interactions: news.interactions, strokeLinks: presentation.chat.bubble(item.isIncoming, false).strokeLinks)
        let fastHost = fast?.host
        let body = fastHost == nil ? item.newsText(width: column) : nil
        guard fastHost != nil || body.map({ $0.lineCount > 0 }) == true else { return nil }
        let hostStarted = CACurrentMediaTime()
        let prepared = fast.map { ChatLoomDrawnNewsBody.prepare($0.host, value: $0.spans, interactions: news.interactions, mayItems: news.mayItems) }
            ?? body.flatMap(ChatLoomDrawnNewsBody.prepare)
        guard let drawn = prepared else { return nil }
        let linesStarted = CACurrentMediaTime()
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
        let linesEnded = CACurrentMediaTime()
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
        let width = CGFloat(CTLineGetTypographicBounds(line.line, nil, nil, nil)) - CGFloat(CTLineGetTrailingWhitespaceWidth(line.line))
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
        var descent: CGFloat = 0
        CTLineGetTypographicBounds(line.line, nil, &descent, nil)
        let bottom = ceil(line.frame.minY + descent)
        return bottom <= layout.size.height + 1 ? bottom : nil
    }
}

private final class ChatPreviewNewsOwners {
    private var pending: [ObjectIdentifier: ChatDirectPreviewMount] = [:]

    func hold(_ mount: ChatDirectPreviewMount) -> LoomView {
        pending[ObjectIdentifier(mount.view)] = mount
        return mount.view
    }

    func claim(_ view: AnyObject) -> AnyObject? {
        pending.removeValue(forKey: ObjectIdentifier(view))
    }
}

final class ChatDirectPreviewMount: NSObject, HostedRowPreviewMount {
    var view: LoomView { chrome.view }

    private let chrome: ChatPreviewChromeSurface
    private let content: ChatPreviewRowContent
    private var item: ChatCompactTextItem
    private let news: Bool
    private var tracking: NSTrackingArea?
    private let menu = MetaDisposable()
    private var menuRevision = 0

    convenience init?(item: ChatCompactTextItem, frame: CGRect, news: Bool = false) {
        guard let document = ChatPreviewRowPlan.document else { return nil }
        self.init(item: item, frame: frame, document: document, news: news)
    }

    init(item: ChatCompactTextItem, frame: CGRect, document: Document, news: Bool) {
        let chrome = ChatPreviewChromeSurface(document: document)
        self.chrome = chrome
        self.item = item
        self.news = news
        content = ChatPreviewRowContent(chrome: chrome)
        content.showsChrome = !news
        super.init()
        let view = chrome.view
        view.runtime.set("previewDirectRow", .bool(true))
        view.hostHitTest = { [weak self, weak view] point, fallback in
            let hit = fallback()
            guard let self, let view else { return hit }
            return self.content.filterHit(hit, at: point, from: view.superview)
        }
        view.hostAccessibilityIsElement = { [weak self] in
            guard let self else { return false }
            return Platform.accessibilityTreeEnabled && self.item.accessibilityHasContent && !self.item.accessibilityIsSpacer
        }
        let previousChildren = view.hostAccessibilityChildren
        view.hostAccessibilityChildren = { [weak self, weak view] defaults in
            guard let self, let view, Platform.accessibilityTreeEnabled else { return nil }
            if self.item.accessibilityIsSpacer || (!self.item.accessibilityIncludesChildren && view.isAccessibilityElement()) { return [] }
            let children = previousChildren.map { $0(defaults) } ?? defaults()
            if view.isAccessibilityElement(), let children {
                let spoken = [self.item.accessibilitySpokenLabel, self.item.accessibilitySpokenValue as? String]
                return children.filter { child in
                    guard let element = child as? NSAccessibilityProtocol, element.accessibilityRole() == .staticText,
                          let text = ((element.accessibilityValue() as? String) ?? element.accessibilityLabel())?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !text.isEmpty, spoken.contains(where: { $0?.contains(text) == true }) else { return true }
                    return element.accessibilityChildren()?.contains {
                        guard let link = $0 as? NSAccessibilityProtocol else { return false }
                        return link.isAccessibilityElement() && link.accessibilityRole() == .link
                    } == true
                }
            }
            return children
        }
        view.hostAccessibilityHitTest = { [weak view] point, fallback in
            guard let view, let window = view.window else { return fallback() }
            guard Platform.accessibilityTreeEnabled, !view.isHiddenOrHasHiddenAncestor else { return nil }
            let local = view.convert(window.convertPoint(fromScreen: point), from: nil)
            guard view.bounds.contains(local) else { return nil }
            if let native = view.subviews.reversed().lazy.compactMap({ $0.hitTest(local) }).first {
                return native.accessibilityHitTest(point)
            }
            return fallback()
        }
        view.hostAccessibilityActions = [
            #selector(NSAccessibilityProtocol.accessibilityPerformPress): { [weak self] in
                self?.item.accessibilityPerformPress() ?? false
            },
            #selector(NSAccessibilityProtocol.accessibilityPerformShowMenu): { [weak self] in
                guard let self, let window = self.view.window else { return false }
                let point = self.view.convert(CGPoint(x: self.view.bounds.midX, y: self.view.bounds.midY), to: nil)
                guard let event = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return false }
                self.showMenu(event)
                return true
            }
        ]
        view.onEmit = { [weak self, weak view] event, _ in
            if event == "previewRowMenu", let native = view?.menuEvent { self?.showMenu(native) }
        }
        view.onWindowChange = { [weak self] _ in self?.updateAuthorTracking() }
        content.onAuthorTracking = { [weak self] in self?.updateAuthorTracking() }
        content.onRowMenu = { [weak self] in self?.showMenu($0) }
        _ = bind(item, in: frame, animated: false)
    }

    deinit {
        if let tracking { view.removeTrackingArea(tracking) }
        menu.dispose()
    }

    func bind(_ item: HostedRowItem, in frame: CGRect, animated: Bool) -> Bool {
        guard let item = item as? ChatCompactTextItem, item.mountsOrdinaryPreviewDirectly != news else { return false }
        if self.item.stableId != item.stableId { cancelMenu() }
        self.item = item
        view.frame = frame
        view.setAccessibilityRole(item.accessibilityRole ?? .group)
        view.setAccessibilityLabel(item.accessibilitySpokenLabel)
        view.setAccessibilityValue(item.accessibilitySpokenValue)
        view.setAccessibilityHelp(item.accessibilityHelp)
        view.setAccessibilitySelected(item.accessibilityIsSelected)
        view.setAccessibilityEnabled(item.accessibilityIsEnabled)
        view.setAccessibilityCustomActions(item.accessibilityCustomActions)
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

    private func showMenu(_ event: NSEvent) {
        cancelMenu()
        let revision = menuRevision
        let item = self.item
        let items = item.menuItems(in: view.convert(event.locationInWindow, from: nil)) |> deliverOnMainQueue |> take(1)
        let sources = ChatLoomDrawnRowNative.rowMenuSources(items, addition: item.menuAdditionView, side: item.menuSideView)
        let disposable = sources.start(next: { [weak self, weak item] items, top, side in
            guard let self, let item, self.menuRevision == revision else { return }
            self.chrome.view.showMenu(items, event: event, appearance: item.menuPresentation, topWindow: top, sideWindow: side) { [weak self] in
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

    private func updateAuthorTracking() {
        let needed = chrome.tracksAuthorPointer && view.window != nil
        guard needed != (tracking != nil) else { return }
        if let tracking {
            view.removeTrackingArea(tracking)
            self.tracking = nil
        }
        guard needed else { return }
        let tracking = NSTrackingArea(rect: .zero, options: [.activeInActiveApp, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved, .cursorUpdate], owner: self)
        view.addTrackingArea(tracking)
        self.tracking = tracking
    }

    @objc(mouseEntered:) func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    @objc(mouseExited:) func mouseExited(with _: NSEvent) { chrome.moveAuthorPointer(to: nil) }
    @objc(cursorUpdate:) func cursorUpdate(with event: NSEvent) { mouseMoved(with: event) }
    @objc(mouseMoved:) func mouseMoved(with event: NSEvent) {
        chrome.moveAuthorPointer(to: view.convert(event.locationInWindow, from: nil))
    }
}

private final class ChatPreviewRowContent {
    private(set) var chromeSurface: ChatPreviewChromeSurface?
    var row: NSView? { chromeSurface?.view }
    private var backdrop: ChatPreviewBackdrop?
    private var paragraph: ChatPreviewParagraph?
    private var bodyView: NSView? { paragraph?.view }
    private var bodyText: ChatDrawnSelectableText? { paragraph?.text }
    private var stamp: ChatPreviewStamp?
    private var avatarArtwork: ChatLoomAvatar?
    private var replySurface: ChatLoomReplySurface?
    private var author: TelegramTextLayout?
    private var badge: TelegramTextLayout?
    private var rotated = false
    var showsChrome = true

    private var item: ChatCompactTextItem?
    var onAuthorTracking: (() -> Void)?
    var onRowMenu: ((NSEvent) -> Void)?

    init(chrome: ChatPreviewChromeSurface) {
        chromeSurface = chrome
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
        updateAvatar(item, shown: plan?["avatar"]?.isTruthy == true, video: plan?["avatarVideo"]?.isTruthy == true)
        let presentation = item.presentation
        let color = item.isBubbled ? presentation.chat.bubble(item.isIncoming, true).background : .clear
        bindBackdrop(item, shown: plan?["bubble"]?.isTruthy == true)
        if let plan, plan["stamp"]?.isTruthy == true, let right, let date = label(item.date) {
            stamp = ChatPreviewStamp(date: date, dateFrame: right.date, stateImage: item.stateIcon,
                                              stateFrame: ChatScreenLoomLayout.rect(plan["state"]),
                                              readImage: item.readIcon, readFrame: ChatScreenLoomLayout.rect(plan["read"]),
                                              background: color.cgColor, radius: CGFloat(plan["stampRadius"]?.asDouble ?? 0), tooltip: item.fullDate)
        } else {
            stamp = nil
        }
        updateFrames(size: size, item: item, animated: animated)
    }

    func filterHit(_ hit: NSView?, at point: NSPoint, from source: NSView?) -> NSView? {
        let disablesSelection = item?.chatInteraction.disableSelectAbility == true
        if let paragraph, paragraph.protectsBody, let hit, hit === row,
           paragraph.containsBody(at: paragraph.view.convert(point, from: source)) {
            return disablesSelection ? nil : row
        }
        guard disablesSelection else { return hit }
        if let paragraph, hit === paragraph.view {
            return paragraph.ownsLink(at: paragraph.view.convert(point, from: source)) ? paragraph.view : nil
        }
        if let row, hit === row {
            let local = row.convert(point, from: source)
            let hitsAuthor = chromeSurface?.hitsAuthor(at: local) == true
            if !hitsAuthor && backdrop?.frame?.contains(local) != true {
                return nil
            }
        }
        return hit
    }

    private func bindBody(_ item: ChatCompactTextItem) {
        guard let row else { return }
        let previous = bodyView
        let ordinary = item.mountsOrdinaryPreviewDirectly && showsChrome
        guard let text = item.previewText else {
            previous?.removeFromSuperview()
            paragraph = nil
            return
        }
        let prepared = ChatPreviewParagraph.prepare(text, zeroWidthHost: ordinary ? item.body?.host : nil)
        let reusable = paragraph?.isShell == prepared.isShell ? paragraph : nil
        let current = reusable ?? ChatPreviewParagraph(shell: prepared.isShell)
        current.onRowMenu = { [weak self] event in self?.onRowMenu?(event) }
        current.update(text, prepared: prepared, selectable: !item.chatInteraction.disableSelectAbility, allowsCopy: { [weak item] in
            guard let item else { return false }
            return item.message?.isCopyProtected(cachedData: item.chatInteraction.presentation.cachedData) != true
        })
        paragraph = current
        guard current.view !== previous else { return }
        if let previous {
            row.addSubview(current.view, positioned: .below, relativeTo: previous)
            previous.removeFromSuperview()
        } else if ordinary {
            row.addSubview(current.view, positioned: .below, relativeTo: nil)
        } else {
            row.addSubview(current.view)
        }
    }

    private func updateAvatar(_ item: ChatCompactTextItem, shown: Bool, video: Bool) {
        guard shown, let peer = item.peer, let document = ChatPreviewRowPlan.document else {
            avatarArtwork?.view.removeFromSuperview()
            avatarArtwork = nil
            return
        }
        let artwork = avatarArtwork ?? ChatLoomAvatar(document)
        artwork.update(item, peer: peer, videoEnabled: video)
        if avatarArtwork == nil {
            row?.addSubview(artwork.view)
            avatarArtwork = artwork
        }
    }

    private func bindReply(_ item: ChatCompactTextItem) {
        guard let model = item.previewReply, let document = ChatPreviewRowPlan.document else {
            replySurface?.view.removeFromSuperview()
            replySurface = nil
            return
        }
        installChatDrawnRowsHooksIfNeeded()
        var palette: LoomTheme = item.presentation.colors.isDark ? .dark : .light
        let bounds = CGRect(origin: .zero, size: model.size)
        let surface = replySurface ?? ChatLoomReplySurface(context: model.context, document: document, bounds: bounds, theme: palette)
        surface.view.frame.size = model.size
        if surface.view.theme.isDark != palette.isDark {
            palette.images = surface.view.theme.images
            surface.view.theme = palette
        }
        surface.view.runtime.set("replySpeech", .list([model.headerSpans, model.messageSpans].compactMap { $0.map { .string($0.spoken) } }))
        surface.updateTextPreview(model: model, frame: bounds)
        surface.view.onEmit = { [weak item] event, _ in
            guard event == "openReply", let item, let message = item.message else { return }
            item.chatInteraction.focusInputField()
            ChatHistoryRowActions.openReplyMessage(message, interaction: item.chatInteraction)
        }
        if replySurface == nil {
            row?.addSubview(surface.view, positioned: .above, relativeTo: bodyView)
            replySurface = surface
        }
    }

    func updateLayout(size: CGSize) {
        guard let item else { return }
        updateFrames(size: size, item: item, animated: false)
    }

    private func updateFrames(size: CGSize, item: ChatCompactTextItem, animated: Bool) {
        guard let row, let plan = ChatPreviewRowPlan.layout(item, width: size.width, body: bodyText?.layoutSize,
                                                   author: author?.layoutSize, badge: badge?.layoutSize) else { return }
        let rect = ChatScreenLoomLayout.rect
        guard let bubbleFrame = rect(plan["bubble"]), let bodyFrame = rect(plan["body"]), let stampFrame = rect(plan["stamp"]),
              let avatarFrame = rect(plan["avatar"]), let authorFrame = rect(plan["author"]), let badgeFrame = rect(plan["badge"]),
              let badgeBackground = rect(plan["badgeBackground"]) else { return }
        backdrop?.place(bubbleFrame)
        paragraph?.setFrame(bodyFrame, stamp: stamp, stampFrame: stampFrame)
        if let frame = rect(plan["reply"]) {
            replySurface?.view.frame = frame
        }
        avatarArtwork?.view.frame = avatarFrame
        avatarArtwork?.view.updateNow()
        if let chromeSurface {
            chromeSurface.updateAuthor(author, frame: authorFrame, animated: animated)
            chromeSurface.update(badge, in: row.frame, frame: badgeFrame,
                                 background: (item.isList ? item.listHeader : item.chrome.header)?.badgeBox,
                                 backgroundFrame: badgeBackground, animated: animated,
                                 isMemberTagPreview: item.chatInteraction.isMemberTagPreview, dark: item.presentation.colors.isDark)
            onAuthorTracking?()
        }
        updateBackground(animated: false, rotated: rotated)
    }

    func updateBackground(animated: Bool, rotated: Bool) {
        self.rotated = rotated
        guard let backdrop, let bubbleFrame = backdrop.frame, let item, let presentationView = row else { return }
        guard let plan = ChatPreviewRowPlan.gradient(row: presentationView.frame, bubble: bubbleFrame, gradient: item.chatInteraction.getGradientOffsetRect(),
                                                     animated: animated, visibleHeight: animated ? presentationView.visibleRect.height : 0) else { return }
        backdrop.placeGradient(plan["rect"] ?? .null, size: plan["size"] ?? .null, duration: plan["duration"] ?? .null, rotated: rotated)
    }

    private func bindBackdrop(_ item: ChatCompactTextItem, shown: Bool) {
        guard shown, let row, let document = ChatPreviewRowPlan.document else {
            backdrop?.hide()
            backdrop?.view.removeFromSuperview()
            return
        }
        let current = backdrop ?? ChatPreviewBackdrop(document: document)
        backdrop = current
        let presentation = item.presentation
        let fill = item.isIncoming ? presentation.icons[.chatGradientBubble_incoming] : presentation.icons[.chatGradientBubble_outgoing]
        current.update(mask: item.isBubbled ? item.mask : nil, fill: fill,
                       base: presentation.chat.bubble(item.isIncoming, item.isBubbled).bubbleBackground)
        if row.subviews.first !== current.view {
            row.addSubview(current.view, positioned: .below, relativeTo: nil)
        }
    }

    private func label(_ text: ChatHostSelectableText?, width: CGFloat? = nil) -> TelegramTextLayout? {
        guard let text else { return nil }
        let width = width ?? .greatestFiniteMagnitude
        let layout = text.spans?.paragraph.layout(width: width, lineLimit: 1)
            ?? TelegramTextLayout(LoomCoreTextBackend.Label(text.value.string, font: .normal(.text)), width: width, lineLimit: 1)
        return layout.selectable(interactions: text.interactions, mayItems: false)
    }
}

private final class ChatPreviewBackdrop {
    let view: LoomView
    private var images: [String: CGImage] = [:]
    private var revision = 0
    private var source: (mask: CGImage?, insets: NSEdgeInsets, fill: CGImage)?
    private var size = CGSize.zero
    private var gradient: [Value] = []

    var frame: CGRect? { view.isHidden ? nil : view.frame }

    init(document: Document) {
        view = LoomView(document: document, trust: .app, startsSources: false, rendersInitially: false)
        view.acceptsFocus = false
        view.backgroundToken = "clear"
        view.allowsHitTest = { _ in false }
        view.setAccessibilityElement(false)
        view.theme.images = { [weak self] name in self?.images[name] }
    }

    func update(mask: (CGImage, NSEdgeInsets)?, fill: CGImage, base: NSColor) {
        view.isHidden = false
        let changed = source?.mask !== mask?.0 || source?.fill !== fill || !NSEdgeInsetsEqual(source?.insets ?? NSEdgeInsetsZero, mask?.1 ?? NSEdgeInsetsZero)
        if changed {
            revision &+= 1
            source = (mask?.0, mask?.1 ?? NSEdgeInsetsZero, fill)
            images = [:]
            gradient = []
        }
        let color = base.cgColor
        guard changed || view.theme.colors["previewBackdrop"] != color else { return }
        view.theme.colors["previewBackdrop"] = color
        publish()
    }

    func hide() {
        guard !view.isHidden else { return }
        view.isHidden = true
        source = nil
        images = [:]
        gradient = []
        view.runtime.handle("showPreviewBackdrop", [.null])
        view.updateNow()
    }

    func place(_ frame: CGRect) {
        guard !view.isHidden else { return }
        let resized = frame.size != size
        view.frame = frame
        size = frame.size
        if resized { publish() }
    }

    func placeGradient(_ rect: Value, size: Value, duration: Value, rotated: Bool) {
        let arguments = [rect, size, duration, .bool(rotated)]
        guard !view.isHidden, arguments != gradient else { return }
        gradient = arguments
        view.runtime.handle("placePreviewBackdropGradient", arguments)
        view.updateNow()
    }

    private func publish() {
        guard let source else { return }
        var record: [String: Value] = ["w": .double(Double(size.width)), "h": .double(Double(size.height)), "fill": .null, "mask": .null]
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
        view.runtime.handle("showPreviewBackdrop", [.record(LoomRecord(record))])
        if !gradient.isEmpty { view.runtime.handle("placePreviewBackdropGradient", gradient) }
        view.updateNow()
    }
}

private enum ChatPreviewRowPlan {
    static let document = ChatLoomAvatar.document
    private static let runtime = document.map { LoomRuntime(document: $0, trust: .app) }

    private static func output(_ handler: String, _ arguments: [Value]) -> LoomRecord? {
        guard let runtime, runtime.handle(handler, arguments), case let .record(plan)? = runtime.value(of: "output") else { return nil }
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
            "animationsLite": .bool(TelegramUtilsHooks.shared.isLite(.animations)),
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

private final class TextMenuRequest {
    private(set) weak var text: ChatDrawnSelectableText?
    private var version = 0
    private var subscription: Disposable?

    func restart(for text: ChatDrawnSelectableText?) -> Int {
        let previous = subscription
        subscription = nil
        self.text = text
        version += 1
        let version = version
        previous?.dispose()
        return version
    }

    func cancel() {
        _ = restart(for: nil)
    }

    func isCurrent(_ version: Int) -> Bool {
        version == self.version
    }

    func install(_ subscription: Disposable, version: Int) {
        guard isCurrent(version) else {
            subscription.dispose()
            return
        }
        self.subscription = subscription
    }
}

final class ChatPreviewStamp {
    let date: TelegramTextLayout
    let dateFrame: CGRect?
    let stateImage: CGImage?
    let stateFrame: CGRect?
    let readImage: CGImage?
    let readFrame: CGRect?
    let background: CGColor
    let radius: CGFloat
    let tooltip: String?

    init(date: TelegramTextLayout, dateFrame: CGRect?, stateImage: CGImage?, stateFrame: CGRect?, readImage: CGImage?,
         readFrame: CGRect?, background: CGColor, radius: CGFloat, tooltip: String?) {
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

private final class ChatPreviewInk {
    private static let document = (try? LoomScreenSource.bundled(id: "chat.preview.ink", bundle: .module).bundledDocument())
        ?? Document(nodes: [Node(kind: .spacer)])

    private static let shellDocument: Document = {
        var document = ChatPreviewInk.document
        document.meta["previewInkShell"] = .bool(true)
        return document
    }()

    let view: LoomView
    private let registry = LoomHostText(limit: 2, keepsTextForRegistration: true)
    private var stamp: ChatPreviewStamp?
    private var stampFrame = CGRect.zero
    private var stampRevision = 0
    private var bodyFrame = CGRect.zero
    private(set) var inkBounds = CGRect.zero
    private var layout: LoomHostTextLayout?
    private var string: String?

    init(shell: Bool = false) {
        if shell { ChatPreviewShellPointer.install() }
        view = LoomView(document: shell ? Self.shellDocument : Self.document, frame: .zero, trust: .app, rendersInitially: false, hostTextRegistry: registry)
        view.acceptsFocus = false
        view.backgroundToken = "clear"
        view.theme.images = { [weak self] name in
            guard let self else { return nil }
            if name == "preview-state-\(self.stampRevision)" { return self.stamp?.stateImage }
            if name == "preview-read-\(self.stampRevision)" { return self.stamp?.readImage }
            return nil
        }
    }

    func concealSpoilers() {
        registry.unregister("body")
        view.runtime.set("content", .list([]))
        view.updateNow()
    }

    func updateText(_ layout: LoomHostTextLayout?, string: String?, size: CGSize) {
        self.layout = layout
        self.string = string
        bodyFrame.size = size
        let filter = presentation.contentFilter
        let textFilter = filter.isIdentity ? nil : LoomHostTextContentFilter(id: filter, applyBGRA: filter.applyBGRA)
        view.performPresentationUpdate {
            if view.theme.hostTextContentFilter?.id != textFilter?.id { view.theme.hostTextContentFilter = textFilter }
            updateCanvas()
            publishText()
            view.updateNow()
        }
    }

    func setStamp(_ stamp: ChatPreviewStamp?, frame: CGRect, bodyFrame: CGRect? = nil) {
        let previous = self.stamp
        let bodyChanged = bodyFrame.map { $0 != self.bodyFrame } ?? false
        guard bodyChanged || previous !== stamp || (stamp != nil && frame != stampFrame) else { return }
        if let bodyFrame { self.bodyFrame = bodyFrame }
        self.stamp = stamp
        stampFrame = frame
        if previous?.stateImage !== stamp?.stateImage || previous?.readImage !== stamp?.readImage { stampRevision &+= 1 }
        view.performPresentationUpdate {
            if previous?.background != stamp?.background {
                view.theme.colors["previewStamp"] = stamp?.background
                publishText()
            } else if previous !== stamp {
                publishDate()
            }
            updateCanvas()
            view.updateNow()
        }
    }

    func updateFontSmoothing() {
        let smoothing = Value.bool((view.window?.backingScaleFactor ?? Platform.current.screens.main?.backingScaleFactor ?? 1) == 1)
        guard view.runtime.value(of: "smooth") != smoothing else { return }
        view.runtime.set("smooth", smoothing)
        if string != nil || stamp != nil { view.updateNow() }
    }

    private func publishText() {
        let content: Value
        if let layout, let string {
            let generation = registry.register("body", layout.withPaletteIdentity(view.theme.identity))
            content = LoomHostText.spans(id: "body", generation: generation, text: string)
        } else {
            registry.unregister("body")
            content = .list([])
        }
        view.runtime.set("content", content)
        publishDate()
    }

    private func publishDate() {
        let content: Value
        if let date = stamp?.date, let layout = ChatPlainLabel.hostLayout(date) {
            let generation = registry.register("date", layout.withPaletteIdentity(view.theme.identity))
            content = LoomHostText.spans(id: "date", generation: generation, text: date.value.string)
        } else {
            registry.unregister("date")
            content = .list([])
        }
        view.runtime.set("dateContent", content)
    }

    private func updateCanvas() {
        let rect = ChatScreenLoomLayout.rectValue
        let runtime = view.runtime
        guard runtime.handle("inkGeometry", [.double(Double(bodyFrame.width)), .double(Double(bodyFrame.height)), stamp == nil ? .null : rect(stampFrame)]),
              let canvas = ChatScreenLoomLayout.rect(runtime.value(of: "inkCanvas")),
              let ink = ChatScreenLoomLayout.rect(runtime.value(of: "inkBounds")) else { return }
        inkBounds = ink
        view.frame = canvas.offsetBy(dx: bodyFrame.minX, dy: bodyFrame.minY)
        if let stamp, let frame = runtime.value(of: "inkStampFrame") {
            runtime.set("stamp", .record([
                "frame": frame, "date": stamp.dateFrame.map(rect) ?? .null,
                "state": stamp.stateFrame.map(rect) ?? .null, "read": stamp.readFrame.map(rect) ?? .null,
                "stateSource": stamp.stateImage.map { _ in .string("preview-state-\(stampRevision)") } ?? .null,
                "readSource": stamp.readImage.map { _ in .string("preview-read-\(stampRevision)") } ?? .null,
                "radius": .double(Double(stamp.radius)),
                "tooltip": stamp.tooltip.map(Value.string) ?? .null
            ]))
        } else {
            runtime.set("stamp", .null)
        }
    }
}

final class ChatPreviewParagraph: NSObject {
    private let ink: ChatPreviewInk
    let isShell: Bool
    var view: LoomView { ink.view }
    private(set) var text: ChatDrawnSelectableText?
    private var links: [String: ChatLoomTextBubble.Link] = [:]
    private var allowsCopy: () -> Bool = { false }
    private var mayCopy: Bool { view.trust == .app && text?.mayItems == true && allowsCopy() }
    private var hasBodyWidth: Bool { (text?.layoutSize.width ?? 0) > 0 }
    private var permitsSelection: Bool { !isShell && mayCopy && hasBodyWidth }
    var protectsBody: Bool { !mayCopy }
    var onRowMenu: ((NSEvent) -> Void)?
    private let hover = ChatTextLinkHover()
    private let menuRequest = TextMenuRequest()
    private weak var presentedMenu: LoomMenuHost?
    private weak var keyWindow: Window?
    private var pressX: CGFloat?
    private var extendsPastEnd = true
    private var keyboardRange: NSRange?
    private var shellLinks: [ChatPreviewShellLink] = []
    private var shellLinkRevision = 0
    private var codeCopies: [ChatLoomDrawnTextRun] = []
    private var concealsSpoilers = false
    private var dates: [TextViewFormattedDateData] = []
    var presentDateMenu: (TextViewFormattedDateData, NSEvent, LoomView) -> Void = { date, event, view in
        guard let pick = date.menuPick else { return }
        LoomMenuHost.show(TextViewFormattedDateData.menuDocument, bundle: LoomMenuHost.bundle, data: date.menuData, event: event, for: view, pick: pick)
    }
    private static let owners = NSMapTable<LoomView, ChatPreviewParagraph>.weakToWeakObjects()

    init(shell: Bool = false) {
        isShell = shell
        ink = ChatPreviewInk(shell: shell)
        super.init()
        Self.owners.setObject(self, forKey: view)
        if shell {
            view.plugin(ChatPreviewShellPointer.self)?.linkTarget = { [weak self] point in
                self?.linkHit(at: point)?.target
            }
            view.hostAccessibilityChildren = { [weak self] defaults in
                guard let self, Platform.accessibilityTreeEnabled, view.window != nil else { return defaults() }
                return (defaults() ?? []) + shellLinks
            }
        }
        view.permitsTextSelection = { [weak self] in self?.permitsSelection == true }
        view.allowsHitTest = { [weak self] point in
            guard let self else { return false }
            return permitsSelection || ownsLink(at: point)
        }
        view.preservesTextSelectionOnThemeChange = true
        view.onKeyboardFocus = { [weak self] focused in self?.updateKeyboardFocus(focused) }
        view.textSelectionColor = { [weak self] _ in self?.text?.selectText.cgColor }
        view.copyAttributedText = { [weak self] _ in
            guard let self, let text, permitsSelection else { return true }
            syncSelection()
            if text.interactions.copy?() == true || self.text !== text || !permitsSelection { return true }
            guard let range = view.selectedTextRange else { return false }
            return text.interactions.copyValue(text.value, range) || self.text !== text || !permitsSelection
        }
        view.copyText = { [weak self] _ in self?.permitsSelection != true }
        view.pointerCursor = { [weak self] point in self?.cursor(at: point)?.nativeCursor }
        view.onWindowChange = { [weak self] change in
            guard let self else { return }
            ink.updateFontSmoothing()
            if case .attachment(nil) = change {
                updateKeyboardFocus(false)
                finishHover()
                menuRequest.cancel()
            }
        }
        view.onEmit = { [weak self] event, arguments in
            guard let self else { return }
            switch event {
            case "previewLink":
                if let target = arguments.first?.asString { openLink(target) }
            case "previewMenu":
                if let event = view.menuEvent { openMenu(event) }
            case "previewActionHover":
                finishHover()
            case "previewCode":
                if let index = arguments.first?.asInt, codeCopies.indices.contains(index) {
                    codeCopies[index].copyCode(window: view.window as? Window)
                }
            case "previewDate":
                if let index = arguments.first?.asInt, dates.indices.contains(index) {
                    openDate(dates[index], rect: ChatScreenLoomLayout.rect(arguments.dropFirst().first))
                }
            case "previewPress":
                updatePress(arguments.first?.isTruthy == true)
            case "previewSelectionKey":
                if !moveSelection(forward: arguments.first?.isTruthy == true) { view.passEvent() }
            case "passPreviewKey":
                view.passEvent()
            default:
                break
            }
        }
        view.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .inVisibleRect, .activeInKeyWindow],
                                           owner: self, userInfo: nil))
    }

    deinit {
        keyWindow?.removeAllHandlers(for: self)
        menuRequest.cancel()
    }

    struct Prepared {
        let layout: LoomHostTextLayout?
        let links: [String: ChatLoomTextBubble.Link]
        var codeCopies: [ChatLoomDrawnTextRun] = []
        var dates: [TextViewFormattedDateData] = []

        var isShell: Bool { layout == nil }
    }

    static func prepare(_ text: ChatDrawnSelectableText, zeroWidthHost: LoomHostTextLayout? = nil) -> Prepared {
        let (ranges, links) = linkTargets(text)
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
        let dates = formattedDates(text)
        let actions = codeCopies.enumerated().map { LoomHostTextAction(rect: $1.frame, id: "code", payload: .int($0)) }
            + dates.enumerated().map { LoomHostTextAction(range: $1.range, id: "date", payload: .int($0)) }
        let layout = rightToLeftQuoteGeometry(host).map(host.withSelectionGeometry) ?? host
        return Prepared(layout: actions.isEmpty ? layout : layout.withActions(actions), links: links,
                        codeCopies: codeCopies, dates: dates.map(\.data))
    }

    private static let rightToLeftQuoteInset: CGFloat = 28

    private static func rightToLeftQuoteGeometry(_ host: LoomHostTextLayout) -> LoomHostTextDecoration.SelectionGeometry? {
        let origins = host.origins
        let quoted = zip(host.lines, origins).map { line, origin in
            let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
            let rightToLeft = runs.first.map { CTRunGetStatus($0).contains(.rightToLeft) } ?? false
            return rightToLeft && origin.x < CGFloat(CTLineGetPenOffsetForFlush(line, 1, Double(host.size.width))) - 1
        }
        guard quoted.contains(true) else { return nil }
        return .init(paintX: { _, origin in origin.x },
                     dragX: { origins[$0].x + (quoted[$0] ? rightToLeftQuoteInset : 0) },
                     constrainsLeadingEdge: { _ in true })
    }

    private static func formattedDates(_ text: ChatDrawnSelectableText) -> [(range: NSRange, data: TextViewFormattedDateData)] {
        text.value.dateRuns
    }

    private static func linkTargets(_ text: ChatDrawnSelectableText) -> ([(range: NSRange, target: String)], [String: ChatLoomTextBubble.Link]) {
        let table = ChatLoomTextBubble.links(text, prefix: "preview")
        let links = text.mayItems ? table.values : table.values.filter { !isCopyLink($0.value) }
        return (table.ranges.filter { links[$0.target] != nil }, links)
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

    func update(_ text: ChatDrawnSelectableText, prepared: Prepared, selectable: Bool, allowsCopy: @escaping () -> Bool) {
        let selection = self.text?.value.string == text.value.string
            ? view.selectedTextRange : nil
        let previous = self.text
        self.text = text
        self.allowsCopy = allowsCopy
        if previous !== text {
            previous?.interactions.hoverOnLink(.exited)
            hover.cancel()
            if menuRequest.text !== self.text { menuRequest.cancel() }
            guard self.text === text else { return }
            if concealsSpoilers || prepared.layout?.spoilers.isEmpty == false { ink.concealSpoilers() }
        }
        concealsSpoilers = prepared.layout?.spoilers.isEmpty == false
        let protected = !mayCopy
        let canSelect = permitsSelection
        let selectable = selectable && canSelect
        if !selectable || selection == nil { view.clearTextSelection() }
        if !canSelect { text.selectedRange.range = NSRange(location: NSNotFound, length: 0) }
        links = prepared.links
        codeCopies = prepared.codeCopies
        dates = prepared.dates
        if isShell {
            view.runtime.handle("resetShellPointer")
            updateShellLinks(for: text)
        }
        keyboardRange = nil
        view.acceptsFocus = canSelect
        view.routesKeys = canSelect
        if !canSelect {
            if view.window?.firstResponder === view { view.window?.makeFirstResponder(nil) }
            updateKeyboardFocus(false)
        }
        view.nativeParagraphText = LoomCoreTextBackend.Label(text.value.string, font: .normal(.text))
        view.runtime.set("copyProtected", .bool(protected))
        view.runtime.set("selectable", .bool(selectable))
        view.runtime.set("spoken", .string(String.spokenLabel(text.value.spoken)))
        ink.updateText(prepared.layout, string: text.value.string, size: text.layoutSize)
        if selectable, let selection, let element = view.element(id: "body-ink") {
            view.setTextSelection(element, selection)
        }
    }

    func setFrame(_ frame: CGRect, stamp: ChatPreviewStamp?, stampFrame: CGRect) {
        ink.setStamp(stamp, frame: stampFrame.offsetBy(dx: -frame.minX, dy: -frame.minY), bodyFrame: frame)
    }

    func containsBody(at point: CGPoint) -> Bool {
        view.element(id: "body-ink").map { view.rect(of: $0).insetBy(dx: 2, dy: 3).contains(point) } == true
    }

    func ownsLink(at point: CGPoint) -> Bool {
        permittedLink(at: point) != nil || view.textAction(at: point) != nil || view.concealsSpoiler(at: point)
    }

    static func owner(of view: AnyObject) -> ChatPreviewParagraph? {
        (view as? LoomView).flatMap { owners.object(forKey: $0) }
    }

    func openLink(atWindowPoint point: NSPoint) -> Bool {
        guard let hit = linkHit(at: view.convert(point, from: nil)) else { return false }
        openLink(hit.target)
        return true
    }

    private func openDate(_ date: TextViewFormattedDateData, rect: CGRect?) {
        guard date.menuPick != nil, let event = dateMenuEvent(at: rect) else { return }
        presentDateMenu(date, event, view)
    }

    private func dateMenuEvent(at rect: CGRect?) -> NSEvent? {
        guard let window = view.window else { return nil }
        let body = view.element(id: "body-ink").map(view.rect(of:))
        let anchor = rect.flatMap { rect in body.map { rect.offsetBy(dx: $0.minX, dy: $0.minY) } }
        if let event = Platform.current.input.nativeEvent, event.window === window, [.leftMouseDown, .leftMouseUp].contains(event.type),
           anchor?.insetBy(dx: -2, dy: -2).contains(view.convert(event.locationInWindow, from: nil)) ?? true {
            return event
        }
        guard let anchor else { return nil }
        let point = view.convert(CGPoint(x: anchor.midX, y: anchor.midY), to: nil)
        return NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
    }

    private func permittedLink(at point: CGPoint) -> ChatLoomTextBubble.Link? {
        linkHit(at: point).flatMap { permittedLink($0.target) }
    }

    private func linkHit(at point: CGPoint) -> (target: String, frame: CGRect)? {
        guard hasBodyWidth else { return nil }
        guard isShell else { return view.nativeParagraphLink(at: point) }
        guard let text, let element = view.element(id: "body-ink") else { return nil }
        let body = view.rect(of: element).insetBy(dx: 2, dy: 3)
        guard body.contains(point),
              let (_, _, range, frame) = text.link(at: CGPoint(x: point.x - body.minX, y: point.y - body.minY)),
              let target = links.first(where: { NSLocationInRange(range.location, $0.value.range) })?.key,
              permittedLink(target) != nil else { return nil }
        return (target, frame.offsetBy(dx: body.minX, dy: body.minY))
    }

    private func updateShellLinks(for text: ChatDrawnSelectableText) {
        shellLinkRevision &+= 1
        let revision = shellLinkRevision
        let positions: [Value] = links.map { target, link in
            .record(["target": .string(target), "location": .int(link.range.location)])
        }
        let runtime = view.runtime
        runtime.handle("orderShellLinks", [.list(positions)])
        shellLinks = (runtime.value(of: "shellLinkOrder")?.asList ?? []).compactMap { value in
            guard let target = value.asString, let link = links[target] else { return nil }
            let label = String.spokenLabel(text.value.substring(link.range) ?? "")
            guard !label.isEmpty else { return nil }
            return ChatPreviewShellLink(label: label, view: view, enabled: { [weak self, weak text] in
                guard let self, let text, self.text === text, shellLinkRevision == revision, view.window != nil else { return false }
                return permittedLink(target) != nil
            }, activate: { [weak self] in self?.openLink(target) })
        }
    }

    private func permittedLink(_ target: String) -> ChatLoomTextBubble.Link? {
        guard view.trust == .app, let link = links[target], mayCopy || !Self.isCopyLink(link) else { return nil }
        return link
    }

    private func openLink(_ target: String) {
        guard let link = permittedLink(target) else { return }
        if let event = Platform.current.input.nativeEvent, event.type == .leftMouseUp, let window = view.window,
           let hit = linkHit(at: view.convert(event.locationInWindow, from: nil)), hit.target == target,
           hit.frame.width >= 1, hit.frame.height >= 1, let image = LoomModalMorph.controlImage(view, rect: hit.frame) {
            LoomModalMorphContext.register(image: image, screenRect: window.convertToScreen(view.convert(hit.frame, to: nil)))
        }
        link.layout.interactions.processURL(link.value)
    }

    private func openMenu(_ event: NSEvent) {
        guard permitsSelection else {
            menuRequest.cancel()
            view.clearTextSelection()
            text?.selectedRange.range = NSRange(location: NSNotFound, length: 0)
            onRowMenu?(event)
            return
        }
        let version = menuRequest.restart(for: text)
        guard let text, menuRequest.isCurrent(version) else { return }
        let point = view.convert(event.locationInWindow, from: nil)
        let link = view.nativeParagraphLink(at: point).flatMap { links[$0.target] }
        let range = view.selectedTextRange ?? (link == nil && text.alwaysStaticItems ? nil : view.nativeParagraphWordRange(at: point))
        text.selectedRange.range = range ?? NSRange(location: NSNotFound, length: 0)
        if let range, let element = view.element(id: "body-ink") {
            view.setTextSelection(element, range)
        }
        let linkType = link.map {
            text.interactions.makeLinkType(($0.value, text.value.substring($0.range) ?? ""))
        }
        guard range != nil, let items = text.interactions.menuItems?(linkType), menuRequest.isCurrent(version) else {
            view.clearTextSelection()
            view.nextResponder?.rightMouseDown(with: event)
            return
        }
        let topWindow = text.interactions.topWindow?() ?? .single(nil)
        guard menuRequest.isCurrent(version) else { return }
        let guarded = NSHashTable<ContextMenuItem>(options: [.weakMemory, .objectPointerPersonality])
        let subscription = combineLatest(queue: .mainQueue(), items, topWindow).start(next: { [weak self] items, topWindow in
            guard let self, permitsSelection, menuRequest.isCurrent(version) else { return }
            for item in items { gateMenuActions(item, guarded: guarded) }
            let menu = LoomMenuHost.menu(items, topWindow: topWindow)
            menu.options.onClose = { [weak self, weak menu] in
                guard let self, let menu, presentedMenu === menu, menuRequest.isCurrent(version) else { return }
                menuRequest.cancel()
            }
            presentedMenu = menu
            view.showMenu(menu, event: event)
        })
        menuRequest.install(subscription, version: version)
    }

    private func gateMenuActions(_ item: ContextMenuItem, guarded: NSHashTable<ContextMenuItem>) {
        guard !guarded.contains(item) else { return }
        guarded.add(item)
        if let action = item.handler {
            item.handler = { [weak self, weak text] in
                guard let self, let text, self.text === text, permitsSelection else { return }
                action()
            }
        }
        for child in item.documentSubmenu?.items ?? [] { gateMenuActions(child, guarded: guarded) }
    }

    private func cursor(at point: CGPoint) -> PlatformCursorShape? {
        guard let text, let frame = view.element(id: "body-ink").map(view.rect(of:)), frame.contains(point) else {
            finishHover()
            return nil
        }
        if view.concealsSpoiler(at: point) {
            finishHover()
            return .pointingHand
        }
        if let link = permittedLink(at: point) {
            text.interactions.hoverOnLink(.entered(link.value))
            hover.begin(link: link.value, range: link.range, in: text, over: view, isCurrent: { [weak self, weak text] in
                self != nil && self?.text === text
            })
            return .pointingHand
        }
        finishHover()
        return permitsSelection && view.runtime.value(of: "selectable")?.isTruthy == true ? .iBeam : nil
    }

    @objc(mouseEntered:) private func mouseEntered(with _: NSEvent) {}

    @objc(mouseExited:) private func mouseExited(with _: NSEvent) {
        finishHover()
    }

    private func finishHover() {
        text?.interactions.hoverOnLink(.exited)
        hover.cancel()
    }

    private func updateKeyboardFocus(_ focused: Bool) {
        keyWindow?.removeAllHandlers(for: self)
        keyWindow = nil
        keyboardRange = nil
        guard permitsSelection, focused, let window = view.window as? Window else { return }
        keyWindow = window
        for key: KeyboardKey in [.LeftArrow, .RightArrow] {
            window.set(handler: { [weak self] event in
                guard let self, view.window?.firstResponder === view,
                      let name = LoomView.keyName(event) else { return .rejected }
                return view.handleTaking("key", [.string(name), LoomView.keyModifiers(event.modifierFlags)]) ? .invoked : .rejected
            }, with: self, for: key, priority: .modal, modifierFlags: .shift)
        }
    }

    private func updatePress(_ pressed: Bool) {
        guard permitsSelection else { return }
        let x = view.window?.mouseLocationOutsideOfEventStream.x
        if pressed {
            pressX = x
        } else {
            extendsPastEnd = (pressX ?? 0) <= (x ?? 0)
            pressX = nil
            keyboardRange = nil
        }
    }

    private func moveSelection(forward: Bool) -> Bool {
        guard permitsSelection, let text, let element = view.element(id: "body-ink"),
              let range = view.selectedTextRange ?? keyboardRange, range.upperBound > 0 else { return false }
        if keyboardRange != range {
            text.selectedRange = (range, extendsPastEnd ? range.lowerBound : range.upperBound)
        }
        guard let moved = ChatPlainLabel.characterRange(range, textLength: text.value.length, cursor: text.selectedRange.anchor, forward: forward) else { return true }
        text.selectedRange.range = moved
        keyboardRange = text.selectedRange.range
        view.setTextSelection(element, text.selectedRange.range)
        return true
    }

    private func syncSelection() {
        text?.selectedRange.range = view.selectedTextRange ?? NSRange(location: NSNotFound, length: 0)
    }
}

private final class ChatPreviewShellPointer: LoomViewPlugin {
    private static let registration: Void = {
        LoomPlugins.register { _, document in
            document.meta["previewInkShell"]?.isTruthy == true ? ChatPreviewShellPointer() : nil
        }
    }()

    static func install() { _ = registration }

    var linkTarget: ((CGPoint) -> String?)?

    func didRender(_ view: LoomView) {}
    func transform(for element: Element) -> CATransform3D? { nil }
    func detach(_ view: LoomView) { view.runtime.handle("resetShellPointer") }
    func windowChanged(_ view: LoomView) { view.runtime.handle("resetShellPointer") }
    var blocksScrollFastPath: Bool { false }

    func mouseDown(_ view: LoomView, at point: CGPoint, event: NSEvent) -> Bool {
        view.runtime.handle("shellPointerDown", [.int(event.clickCount), LoomView.keyModifiers(event.modifierFlags)])
        return false
    }

    func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool { false }

    func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool {
        let runtime = view.runtime
        defer { runtime.handle("resetShellPointer") }
        let target = runtime.value(of: "shellPointerArmed")?.isTruthy == true ? linkTarget?(point) : nil
        guard runtime.handle("shellPointerUp", [target.map(Value.string) ?? .null]),
              let activated = runtime.value(of: "shellReleaseTarget")?.asString,
              let element = view.element(id: "body-ink"), let action = element.style.onLink else { return false }
        runtime.perform(action: action, on: element, arguments: [.string(activated)], directInput: true)
        return true
    }
}

private final class ChatPreviewShellLink: NSAccessibilityElement {
    private let label: String
    private weak var view: LoomView?
    private let enabled: () -> Bool
    private let activate: () -> Void

    init(label: String, view: LoomView, enabled: @escaping () -> Bool, activate: @escaping () -> Void) {
        self.label = label
        self.view = view
        self.enabled = enabled
        self.activate = activate
        super.init()
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .link }
    override func accessibilityLabel() -> String? { label }
    override func accessibilityParent() -> Any? { view.flatMap { NSAccessibility.unignoredAncestor(of: $0) } }
    override func accessibilityFrame() -> CGRect { .zero }
    override func isAccessibilityEnabled() -> Bool { enabled() }

    override func accessibilityPerformPress() -> Bool {
        guard enabled() else { return false }
        activate()
        return true
    }
}
