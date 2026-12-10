import Cocoa
import ChatHistoryModel
import CoreText
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import HostedRows
import TGUIKit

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

    public static func updateBackground(_ view: HostedRowView, animated: Bool, rotated: Bool) {
        if let view = view as? ChatPreviewTextRowView {
            view.updateBackground(animated: animated, rotated: rotated)
        }
    }

    public struct NewsContent {
        public let size: CGSize
        public let textOrigin: CGPoint
        public let collapsedHeight: CGFloat?
        public let shortCollapsedHeight: CGFloat?
        public let shortCollapsedLineEnd: CGPoint?
        public let makeView: () -> NSView
        public var sections: String = ""
    }

    public static func makeNewsContent(for message: Message, column: CGFloat, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> NewsContent? {
        let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, .list, .Short(rank: nil, rankType: .none, header: .short), nil, .init())
        let initialWidth = column + 120
        let itemStarted = CACurrentMediaTime()
        guard let item = ChatCompactTextItem(CGSize(width: initialWidth, height: 0), entry: entry, interaction: interaction,
                                             presentation: presentation, channelCommentButton: nil, preview: .news),
              let viewClass = item.viewClass() as? ChatPreviewTextRowView.Type else { return nil }
        let firstSizeStarted = CACurrentMediaTime()
        _ = item.makeSize(initialWidth, oldWidth: item.width)
        guard let blockWidth = item.geometry?.blockWidth else { return nil }
        let secondSizeStarted = CACurrentMediaTime()
        _ = item.makeSize(min(800, column + item.width - blockWidth), oldWidth: item.width)
        let linesStarted = CACurrentMediaTime()
        guard let contentFrame = item.geometry?.contentFrame, let layout = item.previewBodyLayout(), !layout.lines.isEmpty else { return nil }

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
        var content = NewsContent(size: size, textOrigin: textOrigin, collapsedHeight: collapsed, shortCollapsedHeight: shortCollapsed, shortCollapsedLineEnd: shortLineEnd, makeView: {
            let view = viewClass.init(frame: CGRect(x: -cropX, y: -cropY, width: item.width, height: item.height))
            view.showsChrome = false
            view.set(item: item, animated: false)
            view.layoutSubtreeIfNeeded()
            return view
        })
        content.sections = sections
        return content
    }

    public struct NewsBody {
        public let size: CGSize
        public let textOrigin: CGPoint
        public let collapsedHeight: CGFloat?
        public let shortCollapsedHeight: CGFloat?
        public let shortCollapsedLineEnd: CGPoint?
        public let text: LoomHostTextLayout
        public let openLink: (String) -> Bool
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
        let empty = TextViewLayout(NSAttributedString())
        empty.measure(width: column)
        let rowTop = ChatCompactRowGeometry.listTopOffset
        let cropY = rowTop - newsTextTop
        let content = empty.layoutSize.height + ChatCompactRowGeometry.webpageInset + drawn.size.height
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
        if let body = row.body {
            let textUse = row.families.intersection([.links, .entities, .richText])
            var ranges: [(range: NSRange, target: String)] = []
            if textUse.contains(.links) {
                ranges = ChatLoomTextBubble.links(body.layout, prefix: "t").ranges
            }
            _ = ChatLoomTextBubble.hostLayout(body.layout, drawingSize: body.drawingSize, paletteIdentity: 0, families: textUse, links: ranges, fold: body.fold)
        }
        return (CACurrentMediaTime() - started) * 1000
    }

    public static func makeNewsBody(for message: Message, column: CGFloat, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> NewsBody? {
        let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, .list, .Short(rank: nil, rankType: .none, header: .short), nil, .init())
        let itemStarted = CACurrentMediaTime()
        guard let item = ChatCompactTextItem(CGSize(width: column, height: 0), entry: entry, interaction: interaction,
                                             presentation: presentation, channelCommentButton: nil, preview: .news),
              let layout = item.newsBodyLayout else { return nil }
        let measureStarted = CACurrentMediaTime()
        let text = item.text
        let fastHost = ChatCompactRichBody.applies(to: text) || ChatCompactTextEntry.hasBlocks(message, replacement: nil) ? nil
            : ChatLoomDrawnNewsBody.host(text, width: column, interactions: layout.interactions, strokeLinks: presentation.chat.strokeLinks(item.isIncoming, false))
        if fastHost == nil {
            layout.measure(width: column)
            guard !layout.lines.isEmpty else { return nil }
        }
        let hostStarted = CACurrentMediaTime()
        let prepared = fastHost.map { ChatLoomDrawnNewsBody.prepare($0, string: text, interactions: layout.interactions, mayItems: layout.mayItems) }
            ?? ChatLoomDrawnNewsBody.prepare(layout)
        guard let drawn = prepared else { return nil }
        let linesStarted = CACurrentMediaTime()
        let rowTop = ChatCompactRowGeometry.listTopOffset
        let cropY = rowTop - newsTextTop
        let textHeight = fastHost?.size.height ?? layout.layoutSize.height
        let rowHeight = max(ChatCompactRowGeometry.rightHeight + 8, textHeight + rowTop * 2)
        let size = CGSize(width: column, height: max(0, rowHeight - cropY))
        let textOrigin = CGPoint(x: 0, y: rowTop - cropY)
        let collapses = (fastHost?.lines.count ?? layout.lines.count) > 4
        var lineBottoms: [CGFloat] = []
        var textLineBottoms: [CGFloat] = []
        if collapses {
            if let fastHost {
                lineBottoms = ChatLoomDrawnNewsBody.lineBottoms(fastHost, textOnly: false)
                textLineBottoms = ChatLoomDrawnNewsBody.lineBottoms(fastHost, textOnly: true)
            } else {
                lineBottoms = Self.lineBottoms(for: layout)
                textLineBottoms = Self.textLineBottoms(for: layout)
            }
        }
        let collapsed = lineBottoms.count > 10 ? min(size.height, textOrigin.y + lineBottoms[9]) : nil
        let shortCollapsed = textLineBottoms.count > 4 ? min(size.height, textOrigin.y + textLineBottoms[2]) : nil
        let lineEnd = shortCollapsed == nil ? nil : (fastHost.map { ChatLoomDrawnNewsBody.textLineEnd($0, index: 2) } ?? textLineEnd(for: layout, index: 2))
        let shortLineEnd = lineEnd.map { CGPoint(x: textOrigin.x + $0.x, y: textOrigin.y + $0.y) }
        let linesEnded = CACurrentMediaTime()
        let links = ChatLoomDrawnNewsBody.targets(drawn.links)
        var body = NewsBody(size: size, textOrigin: textOrigin, collapsedHeight: collapsed, shortCollapsedHeight: shortCollapsed,
                            shortCollapsedLineEnd: shortLineEnd, text: drawn.text, openLink: { target in
            ChatLoomDrawnNewsBody.open(target, in: links)
        })
        body.sections = String(format: "item %.2f measure %.2f host %.2f lines %.2f", (measureStarted - itemStarted) * 1000, (hostStarted - measureStarted) * 1000,
                               (linesStarted - hostStarted) * 1000, (linesEnded - linesStarted) * 1000) + (fastHost == nil ? " path layout" : " path fast")
        return body
    }

    private static func textLineEnd(for layout: TextViewLayout, index: Int) -> CGPoint? {
        let string = layout.attributedString.string as NSString
        let lines = layout.lines.filter { line in
            let range = line.range
            return range.location >= 0 && range.location + range.length <= string.length
                && !string.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard lines.indices.contains(index) else { return nil }
        let line = lines[index]
        let width = CGFloat(CTLineGetTypographicBounds(line.line, nil, nil, nil)) - CGFloat(CTLineGetTrailingWhitespaceWidth(line.line))
        return CGPoint(x: line.frame.minX + max(0, width), y: line.frame.minY)
    }

    private static func textLineBottoms(for layout: TextViewLayout) -> [CGFloat] {
        let string = layout.attributedString.string as NSString
        return layout.lines.compactMap { line in
            let range = line.range
            guard range.location >= 0, range.location + range.length <= string.length,
                  !string.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            var descent: CGFloat = 0
            CTLineGetTypographicBounds(line.line, nil, &descent, nil)
            let bottom = ceil(line.frame.minY + descent)
            return bottom <= layout.layoutSize.height + 1 ? bottom : nil
        }
    }

    private static func lineBottoms(for layout: TextViewLayout) -> [CGFloat] {
        layout.lines.compactMap { line in
            var descent: CGFloat = 0
            CTLineGetTypographicBounds(line.line, nil, &descent, nil)
            let bottom = ceil(line.frame.minY + descent)
            return bottom <= layout.layoutSize.height + 1 ? bottom : nil
        }
    }
}

final class ChatPreviewTextRowView: HostedRowView {
    private let row = ChatLayerRowView(frame: .zero)
    private let bubble = ChatMessageBubbleBackdrop()
    private let body = TextView()
    private let stamp = ChatRightView(frame: .zero)
    private let avatar = ChatAvatarView(frame: NSMakeSize(36, 36).bounds)
    private let reply = ChatAccessoryView(frame: .zero)
    private var replyNode: ChatLayerControlNode?
    private var hostedReply: ChatAccessoryView?
    private var author: TextViewLayout?
    private var badge: TextViewLayout?
    private var rotated = false
    var showsChrome = true

    required init(frame frameRect: CGRect) {
        super.init(frame: frameRect)
        addSubview(row)
        row.addSubview(bubble)
        row.layerHitBackground = bubble
        row.addSubview(body)
        row.addSubview(reply)
        row.addSubview(stamp)
        row.addSubview(avatar)
    }

    override func set(item: HostedRowItem, animated: Bool) {
        super.set(item: item, animated: animated)
        guard let item = item as? ChatCompactTextItem else { return }
        body.update(item.previewBodyLayout())
        bindReply(item, animated: animated)
        let header = item.isList ? item.listHeader : item.chrome.header
        author = showsChrome ? textLayout(item.isList ? item.listAuthor : header?.author, width: item.listAuthor?.layoutSize.width) : nil
        badge = showsChrome ? textLayout(header?.badge) : nil
        avatar.isHidden = !showsChrome || !(item.listHeader != nil || item.canHasFloatingPhoto)
        if !avatar.isHidden, let peer = item.peer {
            avatar.setPeer(item: item, peer: peer, storyStats: item.entry.additionalData.authorStoryStats, message: item.message)
        }
        bubble.isHidden = !showsChrome || !item.isBubbled
        let presentation = item.presentation
        let color = item.isBubbled ? presentation.chat.backgroundColor(item.isIncoming, true) : .clear
        let icons = presentation.icons
        bubble.setType(image: item.isBubbled ? item.mask : nil, border: nil, background: item.isIncoming ? icons.chatGradientBubble_incoming : icons.chatGradientBubble_outgoing)
        bubble.setBackdropColor(presentation.chat.bubbleBackgroundColor(item.isIncoming, item.isBubbled))
        stamp.isHidden = !showsChrome
        stamp.backgroundColor = color
        stamp.setLayerCornerRadius(ChatCompactRowGeometry.rightHeight / 2)
        stamp.toolTip = item.fullDate
        if let frames = item.geometry?.rightFrames, let date = textLayout(item.date) {
            stamp.setPreview(date: date, state: item.stateIcon, read: item.readIcon, frames: frames)
        }
        if showsChrome, let layer = row.layer {
            if stamp.superview != nil { stamp.removeFromSuperview() }
            stamp.hostContent(in: layer)
        } else if stamp.isContentHosted {
            stamp.restoreContent()
            row.addSubview(stamp)
        }
        updateFrames(size: bounds.size, item: item, animated: animated)
    }

    override func updateLayout(size: CGSize, transition: ContainedViewLayoutTransition) {
        super.updateLayout(size: size, transition: transition)
        guard let item = item as? ChatCompactTextItem else { return }
        updateFrames(size: size, item: item, animated: false)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        guard (item as? ChatCompactTextItem)?.chatInteraction.disableSelectAbility == true else { return hit }
        if hit === body {
            return body.ownsClick(at: body.convert(point, from: superview)) ? body : nil
        }
        if hit === self || (hit === row && row.hitNode(at: row.convert(point, from: superview)) == nil) {
            return nil
        }
        return hit
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if let window {
            stamp.updateTextScale(window.backingScaleFactor)
            hostedReply?.layerHostScaleDidChange(window.backingScaleFactor)
        }
    }

    private func bindReply(_ item: ChatCompactTextItem, animated: Bool) {
        reply.removeAllHandlers()
        guard let model = item.previewReply else {
            reply.isHidden = true
            if let replyNode { row.removeChromeNode(replyNode, animated: animated) }
            replyNode = nil
            hostedReply = nil
            return
        }
        let action: () -> Void = { [weak item] in
            guard let item, let message = item.message else { return }
            item.chatInteraction.focusInputField()
            ChatHistoryRowActions.openReplyMessage(message, interaction: item.chatInteraction)
        }
        model.animates = animated
        if item.isBubbled, ChatAccessoryView.canHostInLayer(model) {
            reply.isHidden = true
            let node: ChatLayerControlNode
            let host: ChatAccessoryView
            if let replyNode, let hostedReply {
                node = replyNode
                host = hostedReply
            } else {
                let layer = SimpleLayer()
                layer.anchorPoint = .zero
                layer.masksToBounds = true
                layer.edgeAntialiasingMask = []
                if #available(macOS 10.15, *) { layer.cornerCurve = .continuous }
                node = ChatLayerControlNode(id: "reply", layer: layer)
                node.accessibilityRole = .button
                host = ChatAccessoryView(layerHost: layer)
                host.visibilityView = row
                row.addChromeNode(node)
                replyNode = node
                hostedReply = host
            }
            host.layerHostScaleDidChange(row.backingScaleFactor)
            node.removeAllHandlers()
            node.set(handler: { _ in action() }, for: .Click)
            model.view = host
            node.accessibilityLabel = host.accessibilityDefaultLabel
        } else {
            if let replyNode { row.removeChromeNode(replyNode, animated: animated) }
            replyNode = nil
            hostedReply = nil
            reply.isHidden = false
            model.view = reply
            reply.set(handler: { _ in action() }, for: .Click)
        }
    }

    private func updateFrames(size: CGSize, item: ChatCompactTextItem, animated: Bool) {
        guard let geometry = item.geometry else { return }
        row.frame = size.bounds
        let offset = size.width - item.width
        let shift = item.isBubbled && !item.isIncoming ? offset : 0
        let content = geometry.contentFrame.offsetBy(dx: shift, dy: 0)
        bubble.frame = geometry.bubbleFrame.offsetBy(dx: shift, dy: 0)
        bubble.updateLayout(size: bubble.bounds.size, transition: .immediate)
        body.frame = CGRect(origin: content.origin, size: body.textLayout?.layoutSize ?? content.size)
        if let model = item.previewReply {
            let offset = item.isList ? ChatCompactRowGeometry.listTopOffset : ChatCompactRowGeometry.topOffset
            let y = author.map { offset + $0.layoutSize.height + (item.isList ? 7 : 5) } ?? (offset + (item.isList ? 0 : 3))
            let frame = CGRect(origin: CGPoint(x: content.minX, y: y), size: model.size)
            if let replyNode, let hostedReply {
                replyNode.frame = frame
                hostedReply.frame = frame
                hostedReply.updateLayout(frame.size, transition: .immediate)
            } else {
                reply.frame = frame
            }
        }
        let stampFrame = geometry.stampFrame.offsetBy(dx: item.isList ? offset : shift, dy: 0)
        if stamp.isContentHosted {
            stamp.updateHostedFrame(stampFrame, transition: .immediate)
        } else {
            stamp.frame = stampFrame
        }
        avatar.frame = ChatRowGeometry.avatarFrame(leftInset: item.leftInset, rowHeight: item.height, isBubbled: item.isBubbled)
        let y = item.isList ? ChatCompactRowGeometry.listTopOffset : ChatCompactRowGeometry.topOffset - 1
        let authorFrame = CGRect(origin: CGPoint(x: content.minX, y: y), size: author?.layoutSize ?? .zero)
        row.updateSenderName(author, toolTip: nil, frame: authorFrame, animated: animated)
        row.senderName?.frame = authorFrame
        let padding = ChatRowGeometry.adminBadgePadding
        let badgeSize = badge?.layoutSize ?? .zero
        let x = item.isList ? authorFrame.maxX + ChatRowGeometry.listAdminBadgeSpacing(statusWidth: 0) : bubble.frame.maxX - ChatCompactRowGeometry.bubbleInset - badgeSize.width
        let origin = CGPoint(x: x, y: y + (item.isList ? 1 : 0))
        let background = CGRect(x: origin.x - padding.left, y: origin.y - padding.top,
                                width: badgeSize.width + padding.left + padding.right, height: badgeSize.height + padding.top + padding.bottom)
        row.updateAdminBadge(badge, origin: origin, background: (item.isList ? item.listHeader : item.chrome.header)?.badgeBox,
                             backgroundFrame: background, interactive: false, animated: animated,
                             animateText: animated && item.chatInteraction.isMemberTagPreview, action: {})
        row.adminBadgeNode?.frame = CGRect(origin: origin, size: badgeSize)
        updateBackground(animated: false, rotated: rotated)
    }

    func updateBackground(animated: Bool, rotated: Bool) {
        self.rotated = rotated
        guard !bubble.isHidden, let item = item as? ChatCompactTextItem else { return }
        let gradient = item.chatInteraction.getGradientOffsetRect()
        let size = CGSize(width: gradient.width, height: gradient.height + 60)
        let inset = size.height - gradient.minY + (frame.height - bubble.frame.maxY) - 30
        let transition: ContainedViewLayoutTransition = animated && visibleRect.height > 0 ? .animated(duration: 0.2, curve: .easeOut) : .immediate
        bubble.update(rect: frame.offsetBy(dx: bubble.frame.minX, dy: inset), within: size, transition: transition, rotated: rotated)
    }

    private func textLayout(_ text: ChatHostSelectableText?, width: CGFloat? = nil) -> TextViewLayout? {
        guard let text else { return nil }
        let layout = TextViewLayout(text.attributedString, maximumNumberOfLines: 1, truncationType: .end)
        layout.interactions = text.interactions
        layout.mayItems = false
        layout.measure(width: width ?? .greatestFiniteMagnitude)
        return layout
    }
}
