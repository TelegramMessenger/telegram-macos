import ChatCore
import ChatMessageContent
import Localization
import ChatHistoryModel
import ChatHistoryPosition
import ChatInputPanel
import HostedRows
import InputDataUI
import LockdownDialogs
import Postbox
import SwiftSignalKit
import LoomAppKit
import LoomUI
import TelegramContext
import TelegramMedia
import TelegramTheme

func openEditPostSuggestion(_ interaction: ChatInteraction, _ data: ChatInterfaceState.ChannelSuggestPost) {
    let mode: String
    switch data.mode {
    case .new: mode = "new"
    case .edit: mode = "edit"
    case .suggest: mode = "suggest"
    }
    LoomScreens.open("chat.edit_post_suggestion", context: interaction.interactionContext, state: [
        "peerId": .string(String(interaction.peerId.toInt64())), "mode": .string(mode),
        "date": data.date.map { .int(Int($0)) } ?? .null,
        "opening": data.amount.map { .record(["currency": .string($0.currency.stringValue), "amount": .int(Int($0.amount.value)), "nanos": .int(Int($0.amount.nanos))]) } ?? .null,
    ], presentation: .modal, onResult: { [weak interaction] result in
        guard case let .record(fields) = result, let amount = fields["amount"]?.asInt,
              let nanos = fields["nanos"]?.asInt.flatMap(Int32.init(exactly:)), let currency = fields["currency"]?.asString else { return }
        let post = ChatInterfaceState.ChannelSuggestPost(
            amount: .init(amount: .init(value: Int64(amount), nanos: nanos), currency: .init(currency)),
            date: fields["date"]?.asInt.flatMap(Int32.init(exactly:)), mode: data.mode
        )
        interaction?.update { $0.updatedInterfaceState { $0.withUpdatedSuggestPost(post) } }
    })
}

private let installChatCoreHooksOnce: Void = {
    ChatCoreHooks.inlineResults = { context, bot, chat, text, offset in
        Signal { subscriber in
            let provider = ChatUIHooks.shared.inlineResults(context)
            let cancel = provider.request(.init(bot: bot.toInt64(), chat: chat.toInt64(), text: text, offset: offset), {
                subscriber.putNext($0?.attachment)
            }, subscriber.putCompletion)
            return ActionDisposable(action: cancel)
        }
    }
    ChatCoreBundle.overrideBundle = Bundle.module
    ChatCoreHooks.shared = ChatCoreHooks(
        openEditPostSuggestion: openEditPostSuggestion,
        richTextOutgoingMedia: { page in
            richTextOutgoing(from: page).media.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }.map(\.value)
        },
        reactionMenu: { message, entry, interaction in
            ChatHistoryRowActions.makeReactionMenu(for: message, entry: entry, interaction: interaction)
        },
        makeShortcutsPanel: { chips, context in
            ChatHistoryRowActions.makeShortcutsPanel(chips, context: context)
        },
        onMonoforumThreadRemoved: { context, peerId, threadId in
            if let threadId = threadId, peerId == context.peerId {
                SavedChatControllerRegistry.shared.remove(accountId: context.account.id, peerId: peerId, threadId: threadId)
                return true
            }
            if let threadId, let controller = (context.bindings.rootNavigation().controller as? LoomScreenController)?.pageSession as? ChatInterfaceController, controller.chatInteraction.chatLocation.peerId == peerId, controller.chatInteraction.presentation.monoforumState != nil {
                if controller.chatInteraction.chatLocation.threadId == threadId {
                    controller.chatInteraction.updateChatLocationThread(nil)
                }
                return true
            }
            return false
        },
        dismissVoiceTranscription: { ( $0 as? ChatVoiceTranscription)?.dismiss(animated: false) },
        isVoiceTranscriptionActive: { ($0 as? ChatVoiceTranscription)?.isActive ?? false },
        confirmLockdownDestructiveAction: { confirmLockdownDestructiveActionSignal(for: $0, scope: .extended, title: $1, information: $2, action: $3) }
    )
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

    var voiceSendFlight: ChatVoiceSendFlight? {
        get { voiceSendFlightStorage as? ChatVoiceSendFlight }
        set { voiceSendFlightStorage = newValue }
    }

    var voiceTranscription: ChatVoiceTranscription? {
        get { voiceTranscriptionStorage as? ChatVoiceTranscription }
        set { voiceTranscriptionStorage = newValue }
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
        list.interaction?.native?.historyDetached()
    }

    public func surfaceUpdateStickInset(_ inset: CGFloat, animated: Bool) {
        updateStickInset(inset, animated: animated)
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
        let modelOffset = scale.px(Double(scroll.scrollOffset.y - scroll.contentInsetTop - scroll.contentLead))
        let residual = loom.visualScrollOffset(of: scroll).y - scroll.scrollOffset.y
        return (modelOffset, modelOffset + scale.px(Double(residual)))
    }

    public func surfaceLoomDistance(for target: Px, scale: PixelScale) -> CGFloat? {
        guard let scroll = list.scrollElement else { return nil }
        let loomTarget = CGFloat(scale.points(target)) + scroll.contentInsetTop + scroll.contentLead
        return max(0, scroll.maxScrollOffset - loomTarget)
    }

    public func surfaceTraceRow(_ item: HostedRowItem, seconds: Double) {
        #if DEBUG
        traceRow(item, seconds: seconds)
        #endif
    }
}
