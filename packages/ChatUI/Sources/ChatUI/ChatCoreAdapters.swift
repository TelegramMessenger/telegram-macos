import ChatCore
import ChatMessageContent
import Localization
import ChatHistoryModel
import ChatHistoryPosition
import HostedRows
import InputDataUI
import Postbox
import SwiftSignalKit
import LoomUI
import TelegramContext
import TelegramMedia
import TelegramTheme

private let installChatCoreHooksOnce: Void = {
    ChatCoreBundle.overrideBundle = Bundle.module
    ChatCoreHooks.reactionMenu = { ChatHistoryRowActions.makeReactionMenu(for: $0, entry: $1, interaction: $2) }
    ChatCoreHooks.makeShortcutsPanel = { ChatActionChipsLoom.popup(chips: $0, context: $1) }
}()

func installChatCoreHooksIfNeeded() {
    _ = installChatCoreHooksOnce
    installChatMessageContentHooksIfNeeded()
    installChatDrawnRowsHooksIfNeeded()
    installChatCompactRowsHooksIfNeeded()
}

extension ChatInteraction {
    typealias WarningLayouts = Atomic<[Bool: (CGFloat, TelegramPresentationTheme, TelegramLocalization, LoomFontFamily, ChatUnsupportedPapercutLayout)]>

    func warningLayout(width: CGFloat, presentation: TelegramPresentationTheme, bubbled: Bool) -> ChatUnsupportedPapercutLayout {
        installChatCoreHooksIfNeeded()
        let layouts = compactWarningLayoutsStorage as? WarningLayouts ?? WarningLayouts(value: [:])
        if compactWarningLayoutsStorage == nil { compactWarningLayoutsStorage = layouts }
        let language = appCurrentLanguage, fonts = PresentationTheme.current.fonts
        if let entry = layouts.with({ $0[bubbled] }), entry.0 == width, entry.1 === presentation, entry.2 === language, entry.3 == fonts { return entry.4 }
        let layout = ChatCompactUnsupportedItem.makeLayout(presentation: presentation, isBubbled: bubbled)
        layout.measure(width: width)
        let value = (width, presentation, language, fonts, layout)
        _ = layouts.modify { $0.merging([bubbled: value]) { _, current in current } }
        return layout
    }

    public var mediaSendFlight: ChatMediaSendFlight? {
        get { mediaSendFlightStorage as? ChatMediaSendFlight }
        set { mediaSendFlightStorage = newValue }
    }
}

extension ChatHistoryMessageRow {
    var message: Message? { firstMessage }
    var lastMessage: Message? { firstMessage }
    var messages: [Message] { firstMessage.map { [$0] } ?? [] }
    var context: any AccountContextProtocol { chatInteraction.interactionContext }
    var renderType: ChatItemRenderType { entry.renderType }
    var isSelectedMessage: Bool { message.map { chatInteraction.presentation.isSelectedMessageId($0.id) } ?? false }

    func toggleSelect() {
        guard let message, isSelectable else { return }
        chatInteraction.withToggledSelectedMessage { $0.withToggledSelectedMessage(message.id) }
    }
}

extension ChatInteraction {
    func toggleSelection(of targets: [Message], selected: Bool?) {
        withToggledSelectedMessage { current in
            let selected = selected ?? !targets.allSatisfy { current.isSelectedMessageId($0.id) }
            return targets.reduce(current) { current, message in
                current.isSelectedMessageId(message.id) == selected ? current : current.withToggledSelectedMessage(message.id)
            }
        }
    }
}

extension ChatItemType {
    var mergedSides: (above: Bool, below: Bool) {
        switch self {
        case let .Short(_, _, header): return (header == .short, true)
        case let .Full(_, _, header): return (header == .short, false)
        }
    }
}

extension ChatCompactMediaItem: ChatDrawnVisualRow {}
extension ChatCompactGroupedAudioItem: ChatDrawnAudioRow, ChatDrawnMediaGroup {}

extension ChatLoomHistorySeparatorItem: ChatHistorySeparatorEntryRow {}
extension ChatLoomHistoryServiceItem: ChatHistoryServiceEntryRow {}

extension ChatLoomHistoryListHost {
    public func surfaceScrollsHorizontally(atWindowPoint windowPoint: NSPoint) -> Bool {
        list.scrollsHorizontally(atWindowPoint: windowPoint)
    }

    public func surfaceHistoryDetached() {
        list.interaction.native?.historyDetached()
    }

    public func surfaceDrawnInteractionRegion(for item: HostedRowItem, innerId: AnyHashable) -> InteractionContentAnchor.Region? {
        list.drawnInteractionRegion(for: item, innerId: innerId)
    }

    public func surfaceDrawnFile(atWindow point: NSPoint) -> QuickPreviewTarget? {
        list.drawnFile(atWindow: point)
    }

    public var surfaceHasLoomScroll: Bool {
        true
    }

    public func surfaceLoomOffsets(scale: PixelScale, rowCount: Int) -> (model: Px, presented: Px)? {
        guard let loom = list.loomView, let scroll = list.scrollElement, rowCount > 0 else { return nil }
        let resting = loom.restingScrollOffset(of: scroll)
        let modelOffset = scale.px(Double(resting - scroll.contentInsetTop - scroll.contentLead))
        let residual = loom.visualScrollOffset(of: scroll).y - resting
        return (modelOffset, modelOffset + scale.px(Double(residual)))
    }

    public func surfaceLoomDistance(for target: Px, scale: PixelScale) -> CGFloat? {
        guard let scroll = list.scrollElement else { return nil }
        let loomTarget = CGFloat(scale.points(target)) + scroll.contentInsetTop + scroll.contentLead
        return max(0, scroll.maxScrollOffset - loomTarget)
    }
}
