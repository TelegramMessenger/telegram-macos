import AppAnalytics
import Cocoa
import HTMLBubbles
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import HostedRows
import TGUIKit

enum WebbotShareMessageModalLoomLibrary {
    struct Capabilities {
        let libraries: LoomLibraries
        let media: LoomNativeControlFactory
        let mediaMeasure: LoomNativeControlMeasure
        let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController
        let onResult: (Value) -> Void
    }

    static func make(context: any AccountContextProtocol, bot: EnginePeer, preparedMessage: PreparedInlineMessage, window: Window, analyticsContext: AnalyticsContext?, analyticsJourney: AnalyticsPreparedShareJourney?, callback: @escaping (WebbotShareMessageStatus) -> Void) -> Capabilities {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext()).restricting(peerId: bot.id).restricting(peerId: preparedMessage.botId)
        let message = previewMessage(context: context, bot: bot, result: preparedMessage.result)
        let preview = WebbotShareMessagePreviewMedia(context: context, message: message, analyticsContext: origin)
        let picker = WebbotShareMessagePicker(origin: origin, journey: analyticsJourney)
        let libraries = previewLibraries(bot: bot)
        libraries.implementAction("webbotShareMessage.pickChats") { [weak window] args, call in
            guard let window else {
                analyticsJourney?.discard()
                call.send(args[0].text, [.bool(false)])
                return
            }
            picker.open(context: context, preparedMessage: preparedMessage, window: window) { accepted in
                call.send(args[0].text, [.bool(accepted)])
            }
        }
        libraries.implementAction("webbotShareMessage.cancel") { _, _ in picker.cancel() }
        return Capabilities(libraries: libraries, media: preview.media, mediaMeasure: preview.measure, modal: { screen, interactions, size in
            screen.analyticsContext = origin
            let modal = LoomModalController(screen, modalInteractions: interactions, size: size)
            modal.analyticsContext = origin
            screen.onClose = { [weak screen] in _ = screen?.handle("close") }
            return modal
        }, onResult: { value in
            let delivery = origin.beginPresentation()
            defer { delivery.end() }
            callback(value.isTruthy ? .success : .failed)
        })
    }

    static func previewLibraries(bot: EnginePeer) -> LoomLibraries {
        let libraries = LoomTelegramLibraries.registry()
        let data: Value = .record(["bot": .string(bot._asPeer().displayTitle)])
        libraries.implementSource("webbotShareMessage.preview") { _, _, update in
            update(data)
            return {}
        }
        return libraries
    }

    static func previewMessage(context: any AccountContextProtocol, bot: EnginePeer, result: ChatContextResult) -> Message {
        var text = ""
        var textAttributes: MessageAttribute?
        var media: [Media] = []

        switch result.message {
        case let .auto(value, attributes, _):
            text = value
            textAttributes = attributes
            switch result {
            case let .internalReference(reference):
                if let file = reference.file {
                    media = [file]
                } else if let image = reference.image {
                    media = [image]
                }
            case let .externalReference(reference):
                if let content = reference.content {
                    media = [content]
                }
            }
        case let .text(value, entities, richText, _, _, _):
            text = value
            textAttributes = (richText as MessageAttribute?) ?? entities
        case let .webpage(value, entities, url, _, _):
            text = value.isEmpty ? url : value
            textAttributes = entities
        case let .contact(contact, _):
            media = [contact]
        case let .mapLocation(map, _):
            media = [map]
        case let .invoice(invoice, _):
            media = [invoice]
        case let .widget(widget, caption, attributes, _):
            text = caption
            textAttributes = attributes
            media = [widget]
        }

        let peer = bot._asPeer()
        var attributes: [MessageAttribute] = [InlineBotMessageAttribute(peerId: bot.id, title: peer.displayTitle)]
        if let textAttributes {
            attributes.append(textAttributes)
        }
        return Message(stableId: 0, stableVersion: 0, id: MessageId(peerId: bot.id, namespace: 0, id: 1), globallyUniqueId: 0, groupingKey: 0, groupInfo: nil, threadId: nil, timestamp: context.timestamp, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: peer, text: text, attributes: attributes, media: media, peers: SimpleDictionary([bot.id: peer]), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }
}

private final class WebbotShareMessagePicker {
    private let origin: AnalyticsContext
    private let journey: AnalyticsPreparedShareJourney?
    private let action = PreparedSharePreviewAction()
    private weak var child: ModalViewController?

    init(origin: AnalyticsContext, journey: AnalyticsPreparedShareJourney?) {
        self.origin = origin
        self.journey = journey
    }

    func open(context: any AccountContextProtocol, preparedMessage: PreparedInlineMessage, window: Window, completion: @escaping (Bool) -> Void) {
        guard let attempt = action.begin() else { return }
        journey?.pickerOpened()
        guard let picker = BrowserAppActions.makeShareChatContextResultModalObservedResult(context, preparedMessage, analyticsContext: origin, completion: { [weak self] result in
            guard let self, self.action.finish(attempt) else { return }
            switch result {
            case .accepted: self.journey?.pickerFinished(result: .accepted)
            case .partiallyAccepted: self.journey?.pickerFinished(result: .partiallyAccepted)
            case .rejected: self.journey?.pickerFinished(result: .rejected)
            case .unknown: self.journey?.pickerFinished(result: .unknown)
            case .cancelled: self.journey?.pickerFinished(result: .cancelled)
            case .notAccepted: self.journey?.pickerFinished(result: .notAccepted)
            }
            if case .accepted = result {
                completion(true)
            } else {
                completion(false)
            }
        }) else {
            journey?.discard()
            if action.cancel() { completion(false) }
            return
        }
        guard action.isCurrent(attempt) else { return }
        child = picker
        showModal(with: picker, for: window)
    }

    func cancel() {
        if action.cancel() {
            journey?.cancelPreview()
        }
        child?.close()
        child = nil
    }

    deinit {
        journey?.discard()
        _ = action.cancel()
        child?.close()
    }
}

final class WebbotShareMessagePreviewMedia: LoomNativeControl {
    private static let source = "prepared-share:message"
    private let context: any AccountContextProtocol
    private let message: Message
    private let row = WebbotShareMessagePreviewView(frame: .zero)
    private let analyticsContext: AnalyticsContext?
    private var preview: WebbotShareMessagePreview?
    private var presentation: TelegramPresentationTheme?

    init(context: any AccountContextProtocol, message: Message, analyticsContext: AnalyticsContext? = nil) {
        self.context = context
        self.message = message
        self.analyticsContext = analyticsContext
    }

    var view: NSView { row }

    var media: LoomNativeControlFactory {
        return { element, _ in element.style.image == Self.source ? self : nil }
    }

    var measure: LoomNativeControlMeasure {
        return { element, width in
            guard element.style.image == Self.source, width > 0, width.isFinite else { return nil }
            let preview = self.sizedPreview(width: width)
            return CGSize(width: width, height: preview.height)
        }
    }

    private func sizedPreview(width: CGFloat) -> WebbotShareMessagePreview {
        let preview: WebbotShareMessagePreview
        let currentTheme = theme
        if let previous = self.preview, presentation === currentTheme {
            preview = previous
        } else {
            let delivery = analyticsContext?.beginPresentation()
            defer { delivery?.end() }
            preview = WebbotShareMessagePreview(NSSize(width: width, height: 0), context: context, message: message) { [weak self] _ in
                (self?.row.superview as? LoomView)?.invalidateMedia { $0 == Self.source }
            }
            self.preview = preview
            presentation = currentTheme
        }
        if preview.width != width || row.preview !== preview {
            preview.makeSize(width)
        }
        return preview
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard element.frame.width > 0 else { return }
        let preview = sizedPreview(width: element.frame.width)
        if row.preview !== preview {
            row.frame.size = NSSize(width: element.frame.width, height: preview.height)
            row.set(preview: preview)
        }
    }
}

final class WebbotShareMessagePreview {
    private static let inset: CGFloat = 20
    private let heightDidChange: (WebbotShareMessagePreview) -> Void
    fileprivate let message: Message
    private let initialSize: NSSize
    private let context: any AccountContextProtocol
    private(set) var width: CGFloat
    fileprivate lazy var messageItem = BrowserHooks.shared.makeSharePreviewMessageItem(initialSize, context, message) { [weak self] in
        guard let self else { return }
        self.heightDidChange(self)
    }

    init(_ initialSize: NSSize, context: any AccountContextProtocol, message: Message, heightDidChange: @escaping (WebbotShareMessagePreview) -> Void) {
        self.initialSize = initialSize
        self.context = context
        self.heightDidChange = heightDidChange
        self.message = message
        self.width = initialSize.width
    }

    func makeSize(_ width: CGFloat) {
        self.width = width
        _ = messageItem.makeSize(max(1, width - Self.inset * 2))
    }

    var height: CGFloat {
        return messageItem.height + 20
    }

    var accessibilityLabel: String? {
        return messageItem.accessibilityLabel ?? message.text
    }

    fileprivate func blockFrame(size: NSSize, scale: CGFloat) -> NSRect {
        let blockWidth = min(600, size.width - Self.inset * 2)
        return NSMakeRect(floorToScreenPixels(scale, (size.width - blockWidth) / 2), 0, blockWidth, size.height)
    }
}

private final class WebbotShareMessagePreviewView: View {
    private let containerView = View()
    private let maskLayer = CAShapeLayer()
    private let backgroundView = BackgroundView(frame: .zero)
    private let messageView = WebbotShareMessagePreviewHost(frame: .zero)
    private(set) var preview: WebbotShareMessagePreview?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(containerView)
        containerView.layer?.mask = maskLayer
        maskLayer.disableActions()
        containerView.addSubview(backgroundView)
        containerView.addSubview(messageView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func set(preview: WebbotShareMessagePreview) {
        self.preview = preview
        backgroundColor = .clear
        containerView.backgroundColor = theme.colors.background
        backgroundView.backgroundMode = theme.backgroundMode
        setAccessibilityLabel(preview.accessibilityLabel)
        messageView.host(preview.messageItem)
        layout()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if hit != nil, preview?.message.media.first is TelegramMediaWidget {
            return self
        }
        return hit
    }

    override func layout() {
        super.layout()
        guard let preview else { return }
        let rect = preview.blockFrame(size: frame.size, scale: backingScaleFactor)
        containerView.frame = rect
        let isPlain = theme.colors.listBackground == theme.colors.background
        let radius = isPlain ? 0 : min(rect.height / 2, 20)
        maskLayer.removeAllAnimations()
        maskLayer.path = CGPath(roundedRect: rect.size.bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
        backgroundView.frame = containerView.bounds
        messageView.frame = containerView.bounds
        messageView.placeRow()
    }
}

private final class WebbotShareMessagePreviewHost: View, HostedRowOwner, HTMLTwidgetHistory {
    private static let spacing: CGFloat = 10
    private var item: HostedRowItem?
    private var row: HostedRowView?

    override var isFlipped: Bool { false }

    func host(_ item: HostedRowItem) {
        guard self.item !== item else {
            return
        }
        self.item?.owner = nil
        self.item?._index = nil
        row?.removeFromSuperview()
        row = nil
        self.item = item
        item._index = 0
        item.owner = self
        guard let cls = item.viewClass() as? HostedRowView.Type else {
            return
        }
        let row = cls.init(frame: rowFrame(item).size.bounds)
        self.row = row
        addSubview(row)
        row.frame = rowFrame(item)
        row.set(item: item, animated: false)
        row.updateLayout(size: row.frame.size, transition: .immediate)
    }

    func placeRow() {
        guard let item, let row else {
            return
        }
        let frame = rowFrame(item)
        if row.frame != frame {
            row.frame = frame
            row.updateLayout(size: frame.size, transition: .immediate)
        }
    }

    private func rowFrame(_ item: HostedRowItem) -> NSRect {
        return NSMakeRect(0, Self.spacing, bounds.width, item.height)
    }

    var rowOwnerWidth: CGFloat { bounds.width }

    func rowOwnerVisibleRows() -> NSRange {
        return NSMakeRange(0, item == nil ? 0 : 1)
    }

    func rowOwnerRect(of item: HostedRowItem) -> NSRect {
        return item === self.item ? rowFrame(item) : .zero
    }

    func rowOwnerReload(_ item: HostedRowItem, animated: Bool, options: NSTableView.AnimationOptions, presentAsNew: Bool) {
        guard item === self.item, let row else {
            return
        }
        placeRow()
        row.set(item: item, animated: animated)
    }

    func rowOwnerNoteHeight(of item: HostedRowItem, animated: Bool) {
        guard item === self.item else {
            return
        }
        placeRow()
    }

    func rowOwnerView(for item: HostedRowItem, makeIfNecessary: Bool) -> HostedRowView? {
        return item === self.item ? row : nil
    }

    var twidgetClip: NSView { self }
    var twidgetViewport: CGRect { bounds }
    var twidgetWindow: NSWindow? { window }
    var twidgetDocument: NSView? { self }
    var twidgetCount: Int { item == nil ? 0 : 1 }
    func twidgetVisibleRows(_ inset: CGFloat) -> NSRange { rowOwnerVisibleRows() }
    func twidgetItem(at index: Int) -> HostedRowItem { item! }
    func twidgetRect(of item: HostedRowItem) -> CGRect { rowOwnerRect(of: item) }
}
