import Cocoa
import ChatHistoryModel
import Localization
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import HostedRows
import TGUIKit
import Quartz.ImageKit

final class ChatCompactUnsupportedItem: HostedRowItem, ChatHistoryMessageRow {
    private static let verticalInset: CGFloat = 4
    private static let maxWidth: CGFloat = 420

    let entry: ChatHistoryEntry
    let chatInteraction: ChatInteraction
    let presentation: TelegramPresentationTheme
    let firstMessage: Message?
    let historyChannelCommentButton: Bool?
    let isIncoming: Bool
    let itemType: ChatItemType
    private var preparedLayout: ChatUnsupportedPapercutLayout?

    var layout: ChatUnsupportedPapercutLayout {
        preparedLayout ?? Self.makeLayout(presentation: presentation, isBubbled: isBubbled)
    }

    static func makeLayout(presentation: TelegramPresentationTheme, isBubbled: Bool) -> ChatUnsupportedPapercutLayout {
        ChatUnsupportedPapercutLayout(title: L.chat.unsupportedMessageTitle, subtitle: L.chat.unsupportedMessageInfo,
                                      action: L.chat.unsupportedUpdate,
                                      style: .make(presentation: presentation, isBubbled: isBubbled, tornEdges: false))
    }
    var draftLiftAnchor: HostedRowResizeAnchor?
    private(set) var cardFrame: CGRect = .zero

    static func make(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                     channelCommentButton: Bool?) -> ChatCompactUnsupportedItem? {
        guard let message = ChatMessageEligibility.unsupportedMessage(in: entry), let itemType = entry.itemType else { return nil }
        #if DEBUG || LOOM_BENCH
        ChatHistoryLegacyProbe.noteUnsupported(message, interaction: interaction)
        ChatCompactUnsupportedDump.write(entry, message: message, interaction: interaction)
        #endif
        return ChatCompactUnsupportedItem(size, entry: entry, message: message, itemType: itemType, interaction: interaction,
                                          presentation: presentation, channelCommentButton: channelCommentButton)
    }

    private init(_ size: NSSize, entry: ChatHistoryEntry, message: Message, itemType: ChatItemType, interaction: ChatInteraction,
                 presentation: TelegramPresentationTheme, channelCommentButton: Bool?) {
        self.entry = entry
        self.chatInteraction = interaction
        self.presentation = presentation
        self.firstMessage = message
        self.historyChannelCommentButton = channelCommentButton
        self.itemType = itemType
        self.isIncoming = message.isIncoming(interaction.interactionContext.account, entry.renderType == .bubble)
        super.init(size, stableId: entry.stableId)
    }

    var message: Message? { firstMessage }
    var lastMessage: Message? { firstMessage }
    var messages: [Message] { firstMessage.map { [$0] } ?? [] }
    var context: any AccountContextProtocol { chatInteraction.interactionContext }
    var renderType: ChatItemRenderType { entry.renderType }
    var isBubbled: Bool { renderType == .bubble }
    var hasBubble: Bool { false }
    var isSharable: Bool { false }
    var canHasFloatingPhoto: Bool { false }
    var isSelectedMessage: Bool { firstMessage.map { chatInteraction.presentation.isSelectedMessageId($0.id) } ?? false }

    override var backdorColor: NSColor { .clear }
    override var height: CGFloat { cardFrame.height + Self.verticalInset * 2 }
    override var isSelectable: Bool { chatInteraction.chatLocation.threadMsgId != firstMessage?.id }
    override var accessibilityIsSelected: Bool { isSelectedMessage }

    override func resizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? {
        historyResizeAnchor(previous: previous)
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        let left = isBubbled ? ChatCompactRowGeometry.leftInset : ChatCompactRowGeometry.listLeftInset(avatarColumn: ChatCompactChrome.listAvatarColumn(chatInteraction))
        let available = max(1, min(Self.maxWidth, width - left - ChatCompactRowGeometry.rightInset))
        let prepared = chatInteraction.compactWarningLayouts.layout(width: available, presentation: presentation, isBubbled: isBubbled)
        preparedLayout = prepared
        let size = prepared.size
        let x = isBubbled && !isIncoming ? width - ChatCompactRowGeometry.rightInset - size.width : left
        cardFrame = CGRect(origin: CGPoint(x: x, y: Self.verticalInset), size: size)
        return super.makeSize(width, oldWidth: oldWidth)
    }

    func drawnBubbleFrame(rowWidth: CGFloat) -> CGRect { cardFrame }

    func textRowLayout(width: CGFloat, textOffset: CGFloat) -> ChatHistoryTextRowLayout? { nil }

    func toggleSelect() {
        guard let message, isSelectable else { return }
        chatInteraction.withToggledSelectedMessage { $0.withToggledSelectedMessage(message.id) }
    }

    func updateApp() {
        Self.openAppUpdate()
    }

    static func openAppUpdate() {
        #if APP_STORE
        LinkHooks.shared.openExternalLink(itunesAppLink, false)
        #else
        ChatHistoryUIHooks.shared.checkForUpdates()
        #endif
    }

    static func updateLink(color: NSColor, font: NSFont) -> NSAttributedString {
        let title = L.chat.unsupportedUpdate
        return NSAttributedString(string: title, attributes: [
            .foregroundColor: color,
            .font: font,
            .link: LinkHooks.shared.callbackLink(title, { _ in openAppUpdate() })
        ])
    }

    override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        guard let message, !context.isFrozen else { return .single([]) }
        return chatMenuItems(for: message, entry: entry, textLayout: nil, chatInteraction: chatInteraction)
    }

    var historyRowActions: ChatHistoryRowActions {
        ChatHistoryRowActions(stableId: stableId, timeDifference: context.timeDifference, isSelectable: isSelectable, sending: false, isFailed: false,
                              resendFailed: { _ in },
                              reply: { [weak self] in self?.replyAction() ?? false },
                              edit: { false },
                              forward: { false },
                              react: { false },
                              menuItems: { [weak self] _, point in self?.menuItems(in: point) ?? .single([]) },
                              menuAdditionView: { .single(nil) },
                              menuSideView: { .single(nil) },
                              menuPresentation: menuPresentation)
    }

    private func replyAction() -> Bool {
        guard let message, chatInteraction.presentation.canReplyInRestrictedMode, chatInteraction.chatLocation.threadMsgId != message.id else { return false }
        chatInteraction.setupReplyMessage(message, .init(messageId: message.id, quote: nil, innerSubject: nil))
        return true
    }

    override func viewClass() -> AnyClass { ChatCompactUnsupportedView.self }
}

extension ChatUnsupportedPapercutLayout {
    func drawCompactPanel(in ctx: CGContext, bounds: CGRect) {
        guard !style.isFlat else { return }
        ctx.setFillColor(style.panelColor.cgColor)
        ctx.addPath(CGPath(roundedRect: bounds, cornerWidth: panelCornerRadius, cornerHeight: panelCornerRadius, transform: nil))
        ctx.fillPath()
        ctx.setFillColor(style.pillColor.cgColor)
        let pill = pillRect(in: bounds)
        ctx.addPath(CGPath(roundedRect: pill, cornerWidth: pill.height / 2, cornerHeight: pill.height / 2, transform: nil))
        ctx.fillPath()
        if let mask = papercutIconMask() {
            let icon = iconRect(in: bounds)
            ctx.saveGState()
            ctx.translateBy(x: 0, y: icon.maxY + icon.minY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.clip(to: icon, mask: mask)
            ctx.fill(icon)
            ctx.restoreGState()
        }
    }
}

final class ChatCompactUnsupportedView: HostedRowView {
    private let card = ChatUnsupportedPapercutView(frame: .zero)
    private let panel = ChatCompactUnsupportedPanel(frame: .zero)

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(panel)
        addSubview(card)
        panel.isEventLess = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var backdorColor: NSColor { .clear }

    override func set(item: HostedRowItem, animated: Bool) {
        super.set(item: item, animated: animated)
        guard let item = item as? ChatCompactUnsupportedItem else { return }
        card.update(layout: item.layout)
        card.removeAllHandlers()
        card.set(handler: { [weak item] _ in item?.updateApp() }, for: .Click)
        panel.layout = item.layout
        needsLayout = true
        panel.needsDisplay = true
    }

    override func layout() {
        super.layout()
        guard let item = item as? ChatCompactUnsupportedItem else { return }
        panel.frame = item.cardFrame
        card.frame = item.cardFrame
    }
}

private final class ChatCompactUnsupportedPanel: View {
    var layout: ChatUnsupportedPapercutLayout?

    override func draw(_ layer: CALayer, in ctx: CGContext) {
        super.draw(layer, in: ctx)
        layout?.drawCompactPanel(in: ctx, bounds: bounds)
    }
}

#if DEBUG || LOOM_BENCH
enum ChatHistoryLegacyProbe {
    static var legacyRows: [String: Int] = [:]
    static var unsupportedRows: [String: Int] = [:]

    private static let printsDetail = ProcessInfo.processInfo.environment["SCREENLAB_UNSUPPORTED_DETAIL"] == "1"
    private static var detailed = Set<MessageId>()
    private static let lock = NSLock()

    static func noteUnsupported(_ message: Message, interaction: ChatInteraction) {
        let key = kind(message, interaction: interaction)
        lock.lock()
        unsupportedRows[key, default: 0] += 1
        let first = printsDetail && detailed.insert(message.id).inserted
        lock.unlock()
        if first {
            print("unsupported-detail \(detail(message, interaction: interaction))")
        }
    }

    static func detail(_ message: Message, interaction: ChatInteraction) -> String {
        var fields = [kind(message, interaction: interaction), "id=\(message.id.id)", "ns=\(message.id.namespace)", "peer=\(message.id.peerId.namespace._internalGetInt32Value())"]
        if let file = message.media.first as? TelegramMediaFile {
            let kinds: [(Bool, String)] = [(file.isMusic, "music"), (file.isVoice, "voice"), (file.isInstantVideo, "round"), (file.isVideo, "video"), (file.isAnimated, "gif"),
                                           (file.isSticker, "sticker"), (file.isAnimatedSticker, "animsticker"), (file.isVideoSticker, "videosticker"), (!file.previewRepresentations.isEmpty, "thumb")]
            fields.append("file=" + kinds.filter(\.0).map(\.1).joined(separator: "+"))
        }
        if message.media.count > 1 { fields.append("media=\(message.media.count)") }
        if !message.text.isEmpty { fields.append("text=\(message.text.count)") }
        if message.forwardInfo != nil { fields.append("fwd") }
        if message.groupingKey != nil { fields.append("grouped") }
        if (message.author as? TelegramUser)?.botInfo != nil { fields.append("bot") }
        if message.tags.contains(.pinned) { fields.append("pinned") }
        if !message.flags.isEmpty { fields.append("flags=\(message.flags.rawValue)") }
        fields.append("attrs=" + message.attributes.map { String(describing: type(of: $0)) }.joined(separator: "+"))
        return fields.joined(separator: " ")
    }

    static func noteLegacy(_ entry: ChatHistoryEntry, interaction: ChatInteraction) {
        let key = entry.message.map { kind($0, interaction: interaction) } ?? "entry:\(String(describing: entry).prefix(while: { $0 != "(" }))"
        lock.lock()
        legacyRows[key, default: 0] += 1
        lock.unlock()
    }

    static func kind(_ message: Message, interaction: ChatInteraction) -> String {
        let media = message.media.first.map { String(describing: type(of: $0)) } ?? (message.text.isEmpty ? "empty" : "text")
        return "\(interaction.mode):\(media)"
    }

    static var report: String {
        func line(_ values: [String: Int]) -> String {
            values.sorted { $0.value > $1.value }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
        }
        return "legacyRows=\(legacyRows.values.reduce(0, +)) [\(line(legacyRows))] unsupportedRows=\(unsupportedRows.values.reduce(0, +)) [\(line(unsupportedRows))]"
    }

    static func reset() {
        legacyRows.removeAll()
        unsupportedRows.removeAll()
    }
}
#endif
