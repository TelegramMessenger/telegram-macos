import CaptureExclusion
import ChatHistoryModel
import Cocoa
import InlineStickerLayer
import Localization
import LocalAnimations
import LoomCore
import LoomTelegram
import InputDataUI
import InputView
import LoomUI
import MessageUtils
import NeuralActivityUI
import Postbox
import Strings
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import TGUIKit
import Translate

protocol ChatPinnedHeader: ChatHeaderProtocol {
    func updateCopyProtection(_ enabled: Bool)
}


final class ChatPinnedContentHost: View {
    private let chatInteraction: ChatInteraction
    private var container = ChatAccessoryView()
    private var node: ReplyModel?
    private var lastMeasureKey: MeasureKey?
    var isCopyProtectionEnabled = false {
        didSet {
            if oldValue != isCopyProtectionEnabled {
                for case let preview as ChatAccessoryView in subviews {
                    CaptureProtectedMask.update(on: preview, enabled: isCopyProtectionEnabled)
                }
            }
        }
    }

    private struct MeasureKey: Equatable {
        let node: ObjectIdentifier
        let header: ObjectIdentifier?
        let message: ObjectIdentifier?
        let width: CGFloat
    }

    init(_ chatInteraction: ChatInteraction) {
        self.chatInteraction = chatInteraction
        super.init(frame: .zero)
        isEventLess = true
        container.userInteractionEnabled = false
        addSubview(container)
    }

    required init?(coder: NSCoder) { nil }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    var accessibilityText: String {
        container.accessibilityLabel() ?? ""
    }

    static func makeNode(_ chatInteraction: ChatInteraction, _ pinnedMessage: ChatPinnedMessage, header: String?, translate: ChatLiveTranslateContext.State.Result?) -> ReplyModel {
        let textColor = theme.colors.text
        let presentation = ChatAccessoryPresentation(background: .clear, colors: .init(main: textColor), enabledText: textColor, disabledText: theme.colors.grayText, quoteIcon: theme.icons.message_quote_accent, pattern: nil, giftEmojiFileId: nil, app: theme)
        return ReplyModel(message: nil, replyMessageId: pinnedMessage.messageId, context: chatInteraction.interactionContext, replyMessage: pinnedMessage.message, isPinned: true, presentation: presentation, headerAsName: chatInteraction.chatLocation.threadMsgId != nil, customHeader: header, drawLine: false, translate: translate)
    }

    private func makeNode(_ pinnedMessage: ChatPinnedMessage, header: String?, translate: ChatLiveTranslateContext.State.Result?) -> ReplyModel {
        ChatPinnedContentHost.makeNode(chatInteraction, pinnedMessage, header: header, translate: translate)
    }

    func show(_ pinnedMessage: ChatPinnedMessage, header: String?, translate: ChatLiveTranslateContext.State.Result?, slideUp: Bool?, width: CGFloat) {
        let oldContainer = container
        let newContainer = ChatAccessoryView()
        newContainer.userInteractionEnabled = false
        let newNode = makeNode(pinnedMessage, header: header, translate: translate)
        newNode.view = newContainer
        newNode.measureSize(width)
        newContainer.setFrameSize(width, newNode.size.height)
        if isCopyProtectionEnabled {
            CaptureProtectedMask.update(on: newContainer, enabled: true)
        }
        addSubview(newContainer)
        newContainer.centerY(x: 0)
        if let slideUp {
            let oldTo = slideUp ? NSMakePoint(oldContainer.frame.minX, -oldContainer.frame.height) : NSMakePoint(oldContainer.frame.minX, frame.height)
            oldContainer.layer?.animatePosition(from: oldContainer.frame.origin, to: oldTo, duration: 0.2, timingFunction: .easeInEaseOut, removeOnCompletion: false, completion: { [weak oldContainer] _ in
                oldContainer?.removeFromSuperview()
            })
            oldContainer.layer?.animateAlpha(from: 1, to: 0, duration: 0.2, timingFunction: .easeInEaseOut, removeOnCompletion: false)
            newContainer.layer?.animateAlpha(from: 0, to: 1, duration: 0.2, timingFunction: .easeInEaseOut)
        } else {
            oldContainer.removeFromSuperview()
        }
        container = newContainer
        node = newNode
        lastMeasureKey = nil
    }

    func rebuild(_ pinnedMessage: ChatPinnedMessage, header: String?, translate: ChatLiveTranslateContext.State.Result?) {
        let newNode = makeNode(pinnedMessage, header: header, translate: translate)
        newNode.view = container
        node = newNode
        lastMeasureKey = nil
        container.backgroundColor = .clear
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let width = frame.width
        var unchanged = false
        if let node {
            let key = MeasureKey(node: ObjectIdentifier(node), header: node.header.map { ObjectIdentifier($0) }, message: node.message.map { ObjectIdentifier($0) }, width: width)
            unchanged = lastMeasureKey == key && node.width == width
            if !unchanged {
                node.measureSize(width)
                lastMeasureKey = key
            }
            container.setFrameSize(NSSize(width: width, height: node.size.height))
        }
        container.frame = container.centerFrameY(x: 0)
        if isCopyProtectionEnabled {
            CaptureProtectedMask.update(on: container, enabled: true)
        }
        if !unchanged {
            node?.setNeedDisplay()
        }
    }
}

final class ChatPinnedNativeView: LoomNativeControl {
    let view: NSView

    init(_ view: NSView) {
        self.view = view
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}


enum ChatPinnedLoomPreview {
    static let leftInset: CGFloat = 8
    static let rightInset: CGFloat = 6
    static let thumbTop: CGFloat = 4
    static let thumbSize = NSMakeSize(30, 30)

    static func hasSpoiler(_ text: NSAttributedString) -> Bool {
        var found = false
        text.enumerateAttribute(TextInputAttributes.spoiler, in: NSRange(location: 0, length: text.length)) { value, _, stop in
            if value != nil {
                found = true
                stop.pointee = true
            }
        }
        return found
    }

    static func drawsText(_ layout: TextViewLayout?) -> Bool {
        guard let layout else { return true }
        guard layout.toolTipRects.isEmpty, !layout.hasBlock, !layout.hasBlockQuotes, layout.maskBlockImage.1 == nil, !hasSpoiler(layout.attributedString) else { return false }
        return layout.embeddedItems.allSatisfy { InlineStickerItem.loomEmojiId($0.value) != nil }
    }

    static func eligible(_ node: ReplyModel) -> Bool {
        type(of: node) == ReplyModel.self && !node.isSummarize && node.shimm.1 == nil && node.quoteIcon == nil && drawsText(node.header) && drawsText(node.message)
    }

    static func label(_ node: ReplyModel) -> String {
        [node.header, node.message].compactMap { $0.map(\.attributedString).map(TGUIKitAccessibility.spokenText) }.filter { !$0.isEmpty }.joined(separator: ". ")
    }
}

final class ChatPinnedImages: LoomImageSource {
    let named = ChatHeaderClusterImages()
    let content: ChatHeaderPanelContentImages
    private let fallback: LoomImageSource?

    init(fallback: LoomImageSource?, context: (any AccountContextProtocol)? = nil) {
        let content = ChatHeaderPanelContentImages(fallback: fallback, context: context)
        self.content = content
        self.fallback = content
    }

    func handles(_ name: String) -> Bool {
        named.handles(name) || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        !named.handles(name) && fallback?.appliesTransforms(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if named.handles(name) {
            return named.loadImage(name, size: size, scale: scale, update: update)
        }
        return fallback?.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard !named.handles(name), let fallback else { return loadImage(name, size: size, scale: scale, update: update) }
        return fallback.appliesTransforms(name) ? fallback.loadImage(name, size: size, scale: scale, options: options, update: update) : fallback.loadImage(name, size: size, scale: scale, update: update)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }
}

final class ChatPinnedPreviewItem {
    let key: Int
    var node: ReplyModel
    var drawnThumb: ChatPinnedThumbLoom.Thumb?
    var message: Message?
    var leaving: Bool?
    var entering: Bool
    var measuredWidth: CGFloat = -1
    private var headerSpans: (ObjectIdentifier, Value, [String: TextInputTextCustomEmojiAttribute])?
    private var messageSpans: (ObjectIdentifier, Value, [String: TextInputTextCustomEmojiAttribute])?
    let ready = MetaDisposable()
    let fetch = MetaDisposable()

    init(key: Int, node: ReplyModel, entering: Bool) {
        self.key = key
        self.node = node
        self.entering = entering
    }

    func replace(_ node: ReplyModel) {
        self.node = node
        measuredWidth = -1
        headerSpans = nil
        messageSpans = nil
    }

    var emojis: [String: TextInputTextCustomEmojiAttribute] {
        (headerSpans?.2 ?? [:]).merging(messageSpans?.2 ?? [:], uniquingKeysWith: { _, new in new })
    }

    private static func spans(_ layout: TextViewLayout?, cache: inout (ObjectIdentifier, Value, [String: TextInputTextCustomEmojiAttribute])?) -> Value {
        guard let layout else { return .list([]) }
        let id = ObjectIdentifier(layout)
        if let cache, cache.0 == id { return cache.1 }
        var emojis: [String: TextInputTextCustomEmojiAttribute] = [:]
        let value = ChatHeaderPanelContent.spans(layout.attributedString, emojis: &emojis)
        cache = (id, value, emojis)
        return value
    }

    func record(width: CGFloat, images: ChatPinnedImages?) -> Value {
        if measuredWidth != width {
            node.measureSize(width)
            measuredWidth = width
        }
        let leftInset = ChatPinnedLoomPreview.leftInset
        let rightInset = ChatPinnedLoomPreview.rightInset
        let mediaInset = node.mediaInset
        let cutout: CGFloat = node.updatedMedia != nil ? mediaInset : 0
        let headerHeight = node.header?.layoutSize.height ?? 0
        let messageHeight = node.message?.layoutSize.height ?? 0
        let height = node.size.height
        let y: CGFloat
        if let slideUp = leaving {
            y = slideUp ? -height : 40
        } else {
            y = floorToScreenPixels(System.backingScale, (40 - height) / 2)
        }
        let poll = node.pollIcon
        let pollSize = poll?.backingSize ?? .zero
        let pollName = poll.flatMap { images?.named.names([ChatHeaderClusterButton(id: "poll:\(key)", image: $0, label: "", value: "")]).first } ?? ""
        let messageY = headerHeight + 2
        return .record(LoomRecord([
            "key": .string(String(key)),
            "y": .double(Double(y)),
            "height": .double(Double(height)),
            "opacity": .double(leaving == nil ? 1 : 0),
            "motion": .string(leaving != nil || entering ? "fade|fade" : ""),
            "header": ChatPinnedPreviewItem.spans(node.header, cache: &headerSpans),
            "headerX": .double(Double(leftInset + mediaInset)),
            "headerY": .double(2),
            "headerW": .double(Double(max(0, width - leftInset - rightInset - mediaInset))),
            "message": ChatPinnedPreviewItem.spans(node.message, cache: &messageSpans),
            "messageX": .double(Double(leftInset + cutout + (poll != nil ? pollSize.width + 4 : 0))),
            "messageY": .double(Double(messageY)),
            "messageW": .double(Double(max(0, width - leftInset - rightInset - mediaInset - cutout))),
            "thumbImage": .string(drawnThumb.map { LoomMediaImages.name($0.key) } ?? ""),
            "thumbR": .double(drawnThumb?.round == true ? Double(ChatPinnedLoomPreview.thumbSize.width / 2) : 2),
            "thumbX": .double(Double(leftInset)),
            "thumbY": .double(Double(ChatPinnedLoomPreview.thumbTop)),
            "poll": .string(pollName),
            "pollX": .double(Double(leftInset + mediaInset)),
            "pollY": .double(Double(messageY + floorToScreenPixels(System.backingScale, (messageHeight - pollSize.height) / 2) + 1)),
            "pollW": .double(Double(pollSize.width)),
            "pollH": .double(Double(pollSize.height)),
        ]))
    }

    deinit {
        ready.dispose()
        fetch.dispose()
    }
}

final class ChatPinnedLoomView: ChatHeaderLoomPanelView, ChatPinnedHeader {
    private struct RetiringButton {
        let id: Int
        let title: String
        let frame: CGRect
        let opacity: Float
        let startedAt: CFTimeInterval

        var record: Value {
            .record([
                "id": .string(String(id)), "title": .string(title),
                "x": .double(frame.minX), "y": .double(frame.minY),
                "width": .double(frame.width), "height": .double(frame.height),
                "opacity": .double(Double(opacity)), "startedAt": .double(startedAt),
            ])
        }
    }

    override class var screenId: String { "chat.header.pinned" }
    override class var childControlIds: Set<String> { ["dismiss", "button"] }

    private var content: ChatPinnedContentHost?
    private lazy var particles: VerticalParticleListControl = {
        let view = VerticalParticleListControl()
        view.frame = NSMakeRect(0, 0, 2, 30)
        return view
    }()
    private let drawnParticles = ChatPinnedParticlesContent()
    private var legacyParticles = false
    private var particlesStyled = false
    private var tasks: ChatNeuralActivityView?
    private var pinnedMessage: ChatPinnedMessage?
    private var translate: ChatLiveTranslateContext.State.Result?
    private var pendingAnimated = false
    private var buttonAppearanceAt: CFTimeInterval?
    private var retiringButtons: [RetiringButton] = []
    private var nextRetiringButtonId = 0
    private var isCopyProtectionEnabled = false
    private var items: [ChatPinnedPreviewItem] = []
    private var nextKey = 0
    private var usesLoom = false
    private var thumbKeys: Set<String> = []

    override class func makeImages(_ chatInteraction: ChatInteraction) -> LoomImageSource? {
        ChatPinnedImages(fallback: (chatInteraction.interactionContext as? LoomUIContextProviding)?.loomImages, context: chatInteraction.interactionContext)
    }

    private var pinnedImages: ChatPinnedImages? {
        images as? ChatPinnedImages
    }

    private var showsTasks: Bool {
        chatInteraction.mode.customChatContents != nil
    }

    static func pinned(_ state: ChatHeaderState) -> (ChatPinnedMessage, ChatLiveTranslateContext.State.Result?)? {
        guard case let .pinned(message, translate, _)? = state.pinnedValue else { return nil }
        return (message, translate)
    }

    static func header(_ pinnedMessage: ChatPinnedMessage, tasks: Bool) -> String? {
        if tasks {
            return pinnedMessage.totalCount > 1 ? L.chat.headerControllerTaskPosition(Int(pinnedMessage.totalCount), Int(pinnedMessage.totalCount - pinnedMessage.index)) : L.chat.headerControllerRunningTask
        }
        return pinnedMessage.isLatest ? nil : pinnedMessage.totalCount == 2 ? L.chat.headerPinnedPrevious : L.chat.headerPinnedMessageNumer(pinnedMessage.totalCount - pinnedMessage.index)
    }

    static func telegramCall(_ pinnedMessage: ChatPinnedMessage) -> TelegramMediaWebpageLoadedContent? {
        guard let media = pinnedMessage.message?.media.first as? TelegramMediaWebpage, case let .Loaded(content) = media.content, content.type == "telegram_call" else { return nil }
        return content
    }

    static func markupButton(_ pinnedMessage: ChatPinnedMessage) -> ReplyMarkupButton? {
        guard let markup = pinnedMessage.message?.replyMarkup, markup.hasButtons, markup.rows.count == 1, markup.rows[0].buttons.count == 1 else { return nil }
        return markup.rows[0].buttons[0]
    }

    private static func buttonTitle(_ pinnedMessage: ChatPinnedMessage) -> String? {
        telegramCall(pinnedMessage) != nil ? L.chat.joinGroupCall : markupButton(pinnedMessage)?.title
    }

    override func update(with state: ChatHeaderState, animated: Bool) {
        pendingAnimated = animated
        super.update(with: state, animated: animated)
        pendingAnimated = false
        push(currentRecord(width: frame.width))
    }

    override func prepare(_ state: ChatHeaderState) {
        guard let (pinnedMessage, translate) = ChatPinnedLoomView.pinned(state) else { return }
        if !particlesStyled {
            drawnParticles.color = theme.colors.text
            particlesStyled = true
        }
        let previous = self.pinnedMessage
        let animated = pendingAnimated && previous?.messageId != pinnedMessage.messageId && (previous != nil && (!pinnedMessage.isLatest || (previous?.isLatest != pinnedMessage.isLatest))) && self.translate == translate
        drawnParticles.update(count: pinnedMessage.totalCount, selectedIndex: pinnedMessage.index, animated: animated)
        if legacyParticles {
            particles.update(count: pinnedMessage.totalCount, selectedIndex: pinnedMessage.index, animated: animated)
        }
        if previous == nil || pinnedMessage.messageId != previous?.messageId || pinnedMessage.message?.stableVersion != previous?.message?.stableVersion || translate != self.translate {
            let previousButtonTitle = previous.flatMap(Self.buttonTitle)
            if Self.buttonTitle(pinnedMessage) == nil {
                if animated, let previousButtonTitle {
                    retireButton(title: previousButtonTitle)
                }
                buttonAppearanceAt = nil
            } else if previousButtonTitle == nil {
                buttonAppearanceAt = animated ? CACurrentMediaTime() : nil
            }
            let slideUp: Bool? = animated ? pinnedMessage.messageId > previous!.messageId : nil
            show(pinnedMessage, translate: translate, slideUp: slideUp)
        }
        if showsTasks, tasks == nil {
            tasks = ChatNeuralActivityView(frame: NSMakeRect(0, 0, 34, 34))
        }
        tasks?.color = theme.colors.text
        self.pinnedMessage = pinnedMessage
        self.translate = translate
    }

    private func retireButton(title: String) {
        let prefix = documentKey.isEmpty ? "" : documentKey + "|"
        guard let view = loomScreen?.view,
              let button = view.element(id: prefix + "button"),
              let banner = view.element(id: prefix + "open"),
              let layer = button.renderObject as? CALayer else { return }
        let opacity = layer.presentation()?.opacity ?? layer.opacity
        guard opacity > 0 else { return }
        let bannerFrame = view.rect(of: banner)
        let buttonFrame = view.rect(of: button).offsetBy(dx: -bannerFrame.minX, dy: -bannerFrame.minY)
        nextRetiringButtonId += 1
        let id = nextRetiringButtonId
        retiringButtons.append(.init(id: id, title: title, frame: buttonFrame, opacity: opacity, startedAt: CACurrentMediaTime()))
        Queue.mainQueue().after(0.2) { [weak self] in
            guard let self else { return }
            self.retiringButtons.removeAll { $0.id == id }
            self.push(self.currentRecord(width: self.frame.width))
        }
    }

    private func hostedContent() -> ChatPinnedContentHost {
        if let content {
            return content
        }
        let content = ChatPinnedContentHost(chatInteraction)
        content.isCopyProtectionEnabled = isCopyProtectionEnabled
        self.content = content
        return content
    }

    private func loomPreview(_ node: ReplyModel, _ pinnedMessage: ChatPinnedMessage, message: Message? = nil) -> Bool {
        ChatPinnedLoomPreview.eligible(node) && (node.updatedMedia == nil || (message ?? pinnedMessage.message) != nil)
    }

    private func show(_ pinnedMessage: ChatPinnedMessage, translate: ChatLiveTranslateContext.State.Result?, slideUp: Bool?) {
        let header = ChatPinnedLoomView.header(pinnedMessage, tasks: showsTasks)
        let node = ChatPinnedContentHost.makeNode(chatInteraction, pinnedMessage, header: header, translate: translate)
        node.measureSize(max(1, frame.width - 70))
        guard loomPreview(node, pinnedMessage) else {
            usesLoom = false
            items.removeAll()
            let content = hostedContent()
            content.show(pinnedMessage, header: header, translate: translate, slideUp: slideUp, width: max(0, content.frame.width))
            return
        }
        content = nil
        let current = items.last(where: { $0.leaving == nil })
        let item: ChatPinnedPreviewItem
        if let slideUp, usesLoom, let current {
            current.leaving = slideUp
            current.entering = false
            nextKey += 1
            item = ChatPinnedPreviewItem(key: nextKey, node: node, entering: true)
            item.message = pinnedMessage.message
            makeThumb(item)
            items.append(item)
            scheduleRemoval(current.key, entered: item.key)
        } else if let current {
            current.replace(node)
            current.message = pinnedMessage.message
            makeThumb(current)
            item = current
        } else {
            items.removeAll()
            nextKey += 1
            item = ChatPinnedPreviewItem(key: nextKey, node: node, entering: false)
            item.message = pinnedMessage.message
            makeThumb(item)
            items.append(item)
        }
        usesLoom = true
        watch(item, pinnedMessage)
    }

    private func makeThumb(_ item: ChatPinnedPreviewItem) {
        guard let media = item.node.updatedMedia, let message = item.message else {
            item.drawnThumb = nil
            item.fetch.set(nil)
            return
        }
        guard let thumb = ChatPinnedThumbLoom.make(message: message, media: media, account: chatInteraction.interactionContext.account) else {
            item.drawnThumb = nil
            item.fetch.set(nil)
            return
        }
        if item.drawnThumb?.key != thumb.key {
            pinnedImages?.content.media.update([thumb.key: thumb.item])
            item.fetch.set(thumb.fetch?.start())
        }
        item.drawnThumb = thumb
    }

    private func watch(_ item: ChatPinnedPreviewItem, _ pinnedMessage: ChatPinnedMessage) {
        guard pinnedMessage.message == nil else {
            item.ready.set(nil)
            return
        }
        let node = item.node
        let message: Signal<Message?, NoError> = chatInteraction.interactionContext.account.postbox.messageView(pinnedMessage.messageId) |> map { $0.message }
        item.ready.set((combineLatest(node.nodeReady.get(), message) |> deliverOnMainQueue).start(next: { [weak self, weak item] _, message in
            guard let self, let item, item.node === node else { return }
            item.replace(node)
            item.message = message
            if let pinnedMessage = self.pinnedMessage, !self.loomPreview(node, pinnedMessage, message: message) {
                self.usesLoom = false
                self.items.removeAll()
                let content = self.hostedContent()
                content.show(pinnedMessage, header: ChatPinnedLoomView.header(pinnedMessage, tasks: self.showsTasks), translate: self.translate, slideUp: nil, width: max(0, content.frame.width))
            } else {
                self.makeThumb(item)
            }
            self.push(self.currentRecord(width: self.frame.width))
        }))
    }

    private func scheduleRemoval(_ key: Int, entered: Int) {
        Queue.mainQueue().after(0.2) { [weak self] in
            guard let self else { return }
            self.items.removeAll { $0.key == key && $0.leaving != nil }
            for item in self.items where item.key == entered {
                item.entering = false
            }
            self.push(self.currentRecord(width: self.frame.width))
        }
    }

    override class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        .record(["dismiss": .string(""), "dismissWidth": .double(0), "dismissHeight": .double(0), "dismissLabel": .string(""), "showDismiss": .bool(false),
                 "button": .string(""), "buttonWidth": .double(0), "buttonHeight": .double(0), "buttonAppearanceAt": .null, "tasks": .bool(false), "label": .string(""), "preview": .bool(false), "items": .list([]),
                 "drawn": .bool(false), "protect": .bool(false), "particles": .record([:])])
    }

    private func retainImages() {
        guard let images = pinnedImages else { return }
        let keys = Set(items.compactMap { $0.drawnThumb?.key })
        let stale = thumbKeys.subtracting(keys)
        if !stale.isEmpty {
            images.content.media.remove(Array(stale))
        }
        thumbKeys = keys
        var emojis: [String: TextInputTextCustomEmojiAttribute] = [:]
        for item in items {
            emojis.merge(item.emojis, uniquingKeysWith: { _, new in new })
        }
        images.content.register(emojis: emojis)
        images.content.retain(emojis: Set(emojis.keys))
    }

    private func currentRecord(width: CGFloat) -> Value {
        guard let pinnedMessage else { return ChatPinnedLoomView.record(headerState, chatInteraction: chatInteraction) }
        let icon = pinnedMessage.totalCount <= 1 ? theme.icons.chat_header_dismiss : theme.icons.chat_header_pinned_list
        let iconName = pinnedImages?.named.names([ChatHeaderClusterButton(id: "dismiss", image: icon, label: "", value: "")]).first ?? ""
        let title = Self.buttonTitle(pinnedMessage)
        let inset: CGFloat = ChatPinnedLoomView.telegramCall(pinnedMessage) != nil ? 14 : 6
        var buttonSize = NSSize.zero
        if let title {
            let layout = TextViewLayout(.initialize(string: title, color: theme.colors.underSelectedColor, font: .medium(.text)), maximumNumberOfLines: 1)
            layout.measure(width: .greatestFiniteMagnitude)
            buttonSize = NSSize(width: layout.layoutSize.width + inset, height: layout.layoutSize.height + 8)
        }
        let contentWidth = max(0, width - 40 - (title != nil ? buttonSize.width : 30))
        let preview = usesLoom && !items.isEmpty
        let images = pinnedImages
        let records: [Value] = preview ? items.map { $0.record(width: contentWidth, images: images) } : []
        retainImages()
        let label: String
        if preview, let item = items.last(where: { $0.leaving == nil }) {
            label = ChatPinnedLoomPreview.label(item.node)
        } else {
            label = content?.accessibilityText ?? ""
        }
        return .record([
            "dismiss": .string(iconName),
            "dismissWidth": .double(Double(icon.backingSize.width)),
            "dismissHeight": .double(Double(icon.backingSize.height)),
            "dismissY": .double(Double(ChatHeaderLoomPanels.centerY(icon.backingSize.height, in: 40))),
            "dismissLabel": .string(pinnedMessage.totalCount <= 1 ? L.voiceOver.commonClose : L.chat.titlePinnedMessages(Int(pinnedMessage.totalCount))),
            "showDismiss": .bool(title == nil && !showsTasks),
            "button": .string(title ?? ""),
            "buttonWidth": .double(Double(buttonSize.width)),
            "buttonHeight": .double(Double(buttonSize.height)),
            "buttonY": .double(Double(ChatHeaderLoomPanels.centerY(buttonSize.height, in: 40))),
            "buttonAppearanceAt": buttonAppearanceAt.map(Value.double) ?? .null,
            "retiringButtons": .list(retiringButtons.map(\.record)),
            "tasks": .bool(showsTasks),
            "label": .string(label),
            "preview": .bool(preview),
            "items": .list(records),
            "drawn": .bool(true),
            "protect": .bool(isCopyProtectionEnabled),
            "particles": drawnParticles.record(images?.named),
        ])
    }

    override func sizeRecord(_ size: NSSize) -> Value? {
        currentRecord(width: size.width)
    }

    override func initialRecord(_ state: ChatHeaderState) -> Value {
        currentRecord(width: frame.width)
    }

    override func media(_ element: Element) -> LoomNativeControl? {
        let name = element.style.image
        if name == "pinned:content", let content {
            return ChatPinnedNativeView(content)
        }
        if name == "pinned:particles" {
            if !legacyParticles {
                legacyParticles = true
                particles.foregroundColor = drawnParticles.color
                if let pinnedMessage {
                    particles.update(count: pinnedMessage.totalCount, selectedIndex: pinnedMessage.index, animated: false)
                }
            }
            return ChatPinnedNativeView(particles)
        }
        if name == "pinned:tasks", let tasks {
            return ChatPinnedNativeView(tasks)
        }
        return nil
    }

    func updateCopyProtection(_ enabled: Bool) {
        content?.isCopyProtectionEnabled = enabled
        guard enabled != isCopyProtectionEnabled else { return }
        isCopyProtectionEnabled = enabled
        guard let pinnedMessage else { return }
        if !usesLoom {
            show(pinnedMessage, translate: translate, slideUp: nil)
        }
        push(currentRecord(width: frame.width))
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        if let pinnedMessage {
            let header = ChatPinnedLoomView.header(pinnedMessage, tasks: showsTasks)
            if usesLoom {
                for item in items where item.leaving == nil {
                    item.replace(ChatPinnedContentHost.makeNode(chatInteraction, pinnedMessage, header: header, translate: translate))
                    watch(item, pinnedMessage)
                }
            } else {
                content?.rebuild(pinnedMessage, header: header, translate: translate)
            }
        }
        let text = (theme as? TelegramPresentationTheme)?.colors.text
        drawnParticles.color = text ?? drawnParticles.color
        if legacyParticles {
            particles.foregroundColor = text ?? particles.foregroundColor
        }
        tasks?.color = text ?? .black
        push(currentRecord(width: frame.width))
    }

    override func perform(_ action: LoomChatHeaderAction, arguments: [Value]) {
        guard let pinnedMessage else { return }
        switch action {
        case .openPinned:
            if chatInteraction.chatLocation.threadMsgId == pinnedMessage.messageId {
                chatInteraction.scrollToTheFirst()
            } else {
                chatInteraction.focusPinnedMessageId(pinnedMessage.messageId)
            }
        case .dismissPinned:
            if pinnedMessage.totalCount > 1 {
                chatInteraction.openPinnedMessages(pinnedMessage.messageId)
            } else {
                chatInteraction.updatePinned(pinnedMessage.messageId, true, false, false)
            }
        case .activatePinnedButton:
            if let content = ChatPinnedLoomView.telegramCall(pinnedMessage) {
                ChatUIHooks.shared.executeInAppLink(content.url.nsstring, chatInteraction.interactionContext, chatInteraction.openInfo)
            } else if let message = pinnedMessage.message, let button = ChatPinnedLoomView.markupButton(pinnedMessage) {
                chatInteraction.processBotKeyboard(with: message).proccess(button, { _ in })
            }
        case .pinnedMenu:
            guard let event = menuEvent() else { return }
            let menu = ContextMenu()
            let chatInteraction = self.chatInteraction
            menu.addItem(ContextMenuItem(L.chat.contextPinnedHide, handler: {
                chatInteraction.updatePinned(pinnedMessage.messageId, true, false, false)
            }, itemImage: MenuAnimation.menu_unpin.value))
            AppMenu.show(menu: menu, event: event, for: menuAnchor)
        default:
            break
        }
    }
}
