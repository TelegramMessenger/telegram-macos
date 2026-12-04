import Cocoa
import ChatHistoryModel
import CoreText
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
        public let makeView: () -> NSView
    }

    public static func makeNewsContent(for message: Message, column: CGFloat, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> NewsContent? {
        let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, .list, .Short(rank: nil, rankType: .none, header: .short), nil, .init())
        let initialWidth = column + 120
        guard let item = ChatCompactTextItem(CGSize(width: initialWidth, height: 0), entry: entry, interaction: interaction,
                                             presentation: presentation, channelCommentButton: nil, preview: .news),
              let viewClass = item.viewClass() as? ChatPreviewTextRowView.Type else { return nil }
        _ = item.makeSize(initialWidth, oldWidth: item.width)
        guard let blockWidth = item.geometry?.blockWidth else { return nil }
        _ = item.makeSize(min(800, column + item.width - blockWidth), oldWidth: item.width)
        guard let contentFrame = item.geometry?.contentFrame, let layout = item.previewBodyLayout(), !layout.lines.isEmpty else { return nil }

        let cropX = ChatCompactRowGeometry.listLeftInset(avatarColumn: ChatCompactChrome.listAvatarColumn(interaction))
        let cropY = ChatCompactRowGeometry.listTopOffset
        let size = CGSize(width: column, height: max(0, item.height - cropY))
        let textOrigin = CGPoint(x: contentFrame.minX - cropX, y: contentFrame.minY - cropY)
        let lineBottoms = lineBottoms(for: layout)
        let collapsed = lineBottoms.count > 10 ? min(size.height, textOrigin.y + lineBottoms[9]) : nil
        return NewsContent(size: size, textOrigin: textOrigin, collapsedHeight: collapsed, makeView: {
            let view = viewClass.init(frame: CGRect(x: -cropX, y: -cropY, width: item.width, height: item.height))
            view.showsChrome = false
            view.set(item: item, animated: false)
            view.layoutSubtreeIfNeeded()
            return view
        })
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
