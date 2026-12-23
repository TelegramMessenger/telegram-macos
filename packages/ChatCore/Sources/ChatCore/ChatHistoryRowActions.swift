import ColorPalette
import LoomUI
import AppAnalytics
import ChatHistoryModel
import ChatModeTypes
import Postbox
import InputDataUI
import SwiftSignalKit
import Foundation; import LoomCore; import PlatformServices
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils
import Quartz.ImageKit

public struct ChatHistoryRowActions {
    public var isSelectable: Bool
    public var sending: Bool
    public var isFailed: Bool
    public var resendFailed: (MessageId) -> Void
    public var reply: () -> Bool
    public var edit: () -> Bool
    public var forward: () -> Bool
    public var react: () -> Bool
    public var menuItems: (_ rowWidth: CGFloat, _ local: CGPoint) -> Signal<[ContextMenuItem], NoError>
    public var menuAdditionView: () -> Signal<PlatformWindow?, NoError>
    public var menuSideView: () -> Signal<PlatformWindow?, NoError>
    public var menuPresentation: ColorPalette

    public init(stableId _: AnyHashable, timeDifference _: TimeInterval, isSelectable: Bool, sending: Bool, isFailed: Bool, resendFailed: @escaping (MessageId) -> Void, reply: @escaping () -> Bool, edit: @escaping () -> Bool, forward: @escaping () -> Bool, react: @escaping () -> Bool, menuItems: @escaping (_ rowWidth: CGFloat, _ local: CGPoint) -> Signal<[ContextMenuItem], NoError>, menuAdditionView: @escaping () -> Signal<PlatformWindow?, NoError>, menuSideView: @escaping () -> Signal<PlatformWindow?, NoError>, menuPresentation: ColorPalette) {
        self.isSelectable = isSelectable
        self.sending = sending
        self.isFailed = isFailed
        self.resendFailed = resendFailed
        self.reply = reply
        self.edit = edit
        self.forward = forward
        self.react = react
        self.menuItems = menuItems
        self.menuAdditionView = menuAdditionView
        self.menuSideView = menuSideView
        self.menuPresentation = menuPresentation
    }

    public func selectMessage(in row: ChatHistoryMessageRow, selected: Bool? = nil) {
        guard isSelectable, let message = row.message else { return }
        row.chatInteraction.withToggledSelectedMessage { current in
            if let selected, selected == current.isSelectedMessageId(message.id) { return current }
            return current.withToggledSelectedMessage(message.id)
        }
    }
}

public extension ChatHistoryRowActions {
    static func resend(_ interaction: ChatInteraction) -> (MessageId) -> Void {
        { [weak interaction] id in interaction?.resendFailed(id) }
    }

    static func compactMedia(_ row: ChatHistoryMessageRow, message: Message, sending: Bool = false, isFailed: Bool = false) -> Self {
        compactActions(row, message: message, sending: sending, isFailed: isFailed, checksMessageRestrictions: false)
    }

    static func compactMessage(_ row: ChatHistoryMessageRow, message: Message, sending: Bool = false, isFailed: Bool = false) -> Self {
        compactActions(row, message: message, sending: sending, isFailed: isFailed, checksMessageRestrictions: true)
    }

    private static func compactActions(_ row: ChatHistoryMessageRow, message: Message, sending: Bool, isFailed: Bool, checksMessageRestrictions: Bool) -> Self {
        let interaction = row.chatInteraction
        return Self(
            stableId: row.stableId,
            timeDifference: row.context.timeDifference,
            isSelectable: row.isSelectable,
            sending: sending,
            isFailed: isFailed,
            resendFailed: resend(interaction),
            reply: { [weak interaction] in
                guard let interaction, interaction.presentation.canReplyInRestrictedMode,
                      !checksMessageRestrictions || ChatMessageEligibility.allowsPrivateReply(message, accountPeerId: interaction.interactionContext.peerId) else { return false }
                interaction.setupReplyMessage(message, .init(messageId: message.id, quote: nil, innerSubject: nil))
                return true
            },
            edit: { [weak interaction] in
                guard let interaction, interaction.presentation.state == .normal || interaction.presentation.state == .editing,
                      !checksMessageRestrictions || (!Namespaces.Message.allEphemeral.contains(message.id.namespace) && message.activeEphemeralReplacementMessage == nil),
                      canEditMessage(message, chatInteraction: interaction, context: interaction.interactionContext) else { return false }
                interaction.beginEditingMessage(message)
                return true
            },
            forward: { [weak interaction] in
                guard let interaction else { return false }
                let selecting = checksMessageRestrictions ? interaction.presentation.isSelecting : interaction.presentation.state == .selecting
                guard !selecting,
                      !checksMessageRestrictions || !ChatMessageEligibility.hasPrivateNamespace(message) || (!sending && !isFailed),
                      canForwardMessage(message, chatInteraction: interaction) else { return false }
                interaction.forwardMessagesObserved([message], analyticsContext: interaction.captureAnalyticsContext(sourcePeerId: message.id.peerId), entry: .rowAction)
                return true
            },
            react: { [weak row] in
                guard let row else { return false }
                return performQuickReaction(for: message, entry: row.entry, interaction: row.chatInteraction)
            },
            menuItems: { [weak row] _, local in row?.menuItems(in: local) ?? .single([]) },
            menuAdditionView: { [weak row] in
                guard let row else { return .single(nil) }
                return reactionMenu(for: message, entry: row.entry, interaction: row.chatInteraction)
            },
            menuSideView: { [weak interaction] in
                guard let interaction else { return .single(nil) }
                return shortcutsMenu(for: message, interaction: interaction)
            },
            menuPresentation: row.menuPresentation
        )
    }
}

extension ChatHistoryRowActions {
    public static func openReplyMessage(_ message: Message, interaction chatInteraction: ChatInteraction) {
        ChatHistoryReply.open(message, interaction: chatInteraction)
    }

    public static func share(_ message: Message, interaction: ChatInteraction) {
        let context = interaction.interactionContext
        let origin = interaction.captureAnalyticsContext(sourcePeerId: message.id.peerId)
        origin.withChatPresentation { ChatHistoryUIHooks.shared.showShareMessagesObserved(context, message, analyticsContext: origin) }
    }

    public static func authorIsChannel(message: Message, account: Account) -> Bool {
        guard message.isCrosspostFromChannel(account: account) else { return false }
        guard let peer = message.peers[message.id.peerId] as? TelegramChannel else {
            return message.forwardInfo?.source is TelegramChannel
        }
        if case .broadcast = peer.info { return false }
        let sourceReference = message.attributes.lazy.compactMap { $0 as? SourceReferenceMessageAttribute }.first
        return sourceReference.flatMap { message.peers[$0.messageId.peerId] } is TelegramChannel
    }

    public static func reactionPermission(for message: Message, interaction: ChatInteraction) -> () -> Bool {
        { [weak interaction] in
            guard let interaction, interaction.mode != .preview, !message.isScheduledMessage,
                  let peer = interaction.peer.flatMap({ $0.id == message.id.peerId ? $0 : nil }) ?? message.peers[message.id.peerId] else { return false }
            return interaction.presentation.canSendReactions(to: peer)
        }
    }

    public static func reactionIsEligible(for message: Message, entry: ChatHistoryEntry, isPeerSavedMessages: Bool) -> Bool {
        guard message.peers[message.id.peerId] != nil, message.activeEphemeralReplacementMessage == nil,
              !entry.isFakeMessage, !isPeerSavedMessages, message.id.namespace == Namespaces.Message.Cloud,
              message.id.peerId.namespace != Namespaces.Peer.SecretChat, message.adAttribute == nil,
              entry.additionalData.updatingMedia == nil, !message.flags.contains(.Unsent),
              !entry.messages.contains(where: { message in
                  message.flags.contains(.Failed) || message.attributes.contains {
                      ($0 as? EphemeralOutgoingMessageAttribute)?.state == .failed
                  }
              }) else { return false }
        if let action = message.media.lazy.compactMap({ $0 as? TelegramMediaAction }).first {
            return serviceReactionIsEligible(action.action, flags: message.flags)
        }
        return true
    }

    public static func reactionMessageAction(for messageId: MessageId, interaction chatInteraction: ChatInteraction, canApplyReaction: @escaping () -> Bool) -> (@escaping (Message) -> Void) -> Void {
        let updatingMedia = chatInteraction.interactionContext.account.pendingUpdateMessageManager.updatingMessageMedia
        return { [weak chatInteraction] action in
            guard let chatInteraction, canApplyReaction() else { return }
            _ = (combineLatest(chatInteraction.getMessages([messageId], false), updatingMedia)
            |> take(1)
            |> deliverOnMainQueue).startStandalone(next: { messages, updatingMedia in
                guard let current = messages.first,
                      canApplyReaction(), updatingMedia[messageId] == nil,
                      !current.flags.contains(.Unsent), !current.flags.contains(.Failed),
                      current.activeEphemeralReplacementMessage == nil,
                      current.adAttribute == nil, !current.containsSecretMedia,
                      !ChatMessageEligibility.isUnsupported(current) else { return }
                if current.extendedMedia is TelegramMediaAction, !current.flags.contains(.ReactionsArePossible) {
                    return
                }
                if let media = current.extendedMedia as? TelegramMediaStory, media.isMention {
                    return
                }
                action(current)
            })
        }
    }

    static func serviceReactionIsEligible(_ action: TelegramMediaActionType, flags: MessageFlags) -> Bool {
        if flags.contains(.ReactionsArePossible) { return true }
        switch action {
        case .unknown, .groupCreated, .channelMigratedFromGroup, .groupMigratedToChannel, .historyCleared, .customText, .botDomainAccessGranted, .botAppAccessGranted, .botSentSecureValues, .phoneNumberRequest, .webViewData, .topicCreated, .attachMenuBotAllowed, .requestedPeer, .giveawayLaunched, .suggestedPostApprovalStatus, .suggestedPostSuccess, .suggestedPostRefund:
            return false
        default:
            return true
        }
    }

    public static func performQuickReaction(for message: Message, entry: ChatHistoryEntry, interaction chatInteraction: ChatInteraction) -> Bool {
        guard chatInteraction.mode != .preview,
              reactionIsEligible(for: message, entry: entry, isPeerSavedMessages: chatInteraction.isPeerSavedMessages) else { return false }
        let context = chatInteraction.interactionContext
        let value = ChatHistoryUIHooks.shared.reactionSettings(context).quickReaction
        var reaction: MessageReaction.Reaction?
            
        let messageId = message.id
        let builtinEnabled = entry.additionalData.reactions?.enabledValues ?? []
        let allowed = chatInteraction.presentation.allowedReactions
        let isSelected = message.effectiveReactions(isTags: context.peerId == message.id.peerId)?.contains(where: { $0.value == value && $0.isSelected }) == true
        if isSelected, value != .stars {
            reaction = value
        } else {
            switch allowed {
            case .all, nil:
                switch value {
                case .builtin:
                    reaction = value
                case .custom:
                    reaction = context.isPremium ? value : builtinEnabled.first
                case .stars:
                    break
                }
            case let .limited(array):
                reaction = array.contains(value) ? value : builtinEnabled.first(where: { array.contains($0) })
            case .empty:
                break
            }
        }
        if let reaction = reaction {
            let isRemoving = message.effectiveReactions(isTags: context.peerId == message.id.peerId)?.contains(where: { $0.value == reaction && $0.isSelected }) == true
            guard isRemoving || reactionPermission(for: message, interaction: chatInteraction)() else {
                chatInteraction.showRestrictionToast(L.chat.sendReactionRestricted)
                return false
            }
            if context.isFrozen {
                AppActions.perform(.chatInterfaceFreezeAlert, context)
            } else {
                chatAnalyticsReact(reaction, message: message, isTags: context.peerId == message.id.peerId, via: .click)
                context.reactions.react(messageId, reaction: reaction, values: ChatHistoryUIHooks.shared.messageNewReactions(message, reaction.toUpdate(), context.peerId == message.id.peerId))
            }
        }
        return false
    }

    public static func reactionMenu(for message: Message, entry: ChatHistoryEntry, interaction chatInteraction: ChatInteraction) -> Signal<PlatformWindow?, NoError> {
        ChatCoreHooks.shared.reactionMenu(message, entry, chatInteraction)
    }


    public static func shortcutsMenu(for message: Message, interaction chatInteraction: ChatInteraction) -> Signal<PlatformWindow?, NoError> {
        let context = chatInteraction.interactionContext
        guard !context.isFrozen else { return .single(nil) }
        let found: [ChatCustomActionChip]?
        if let contents = chatInteraction.mode.customChatContents {
            found = contents.messageActionChips(message)
        } else {
            found = ChatAgentHooks.shared.messageShortcuts?(context, message)
        }
        guard let found, !found.isEmpty else { return .single(nil) }
        let chips = found.map { chip in
            ChatCustomActionChip(id: chip.id, title: chip.title, icon: chip.icon, iconFileId: chip.iconFileId, style: chip.style, isRunning: chip.isRunning, tap: { view in
                LoomMenuPresenter.closeAll()
                chip.tap(view)
            })
        }
        return .single(ChatCoreHooks.shared.makeShortcutsPanel(chips, context))
    }
}

extension ChatHistoryRowActions {
    public static func adminBadgeInteraction(morphRegion: (() -> ModalMorphRegion?)?, context: any AccountContextProtocol, chatInteraction: ChatInteraction, message: Message?, authorId adminBadgeAuthorId: PeerId?,
                                      canEdit adminBadgeCanEdit: Bool, tag: String, rankType adminBadgeRankType: AdminBadgeType) {
        let origin: AnalyticsContext
        if let message, !message.containsSecretMedia {
            origin = chatInteraction.captureAnalyticsContext(sourcePeerId: message.id.peerId).restricting(peerId: message.author?.id ?? message.id.peerId).restricting(peerId: adminBadgeAuthorId ?? message.id.peerId)
        } else {
            origin = Analytics.shared.unresolvedContext()
        }
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        if adminBadgeCanEdit, let authorId = adminBadgeAuthorId, let channel = chatInteraction.peer as? TelegramChannel {
            let peerId = channel.id
            let targetOrigin = origin.restricting(peerId: peerId).restricting(peerId: authorId)
            let presentation = targetOrigin.beginPresentation()
            defer { presentation.end() }
            let fetchParticipant = context.peerChannelMemberCategoriesContextsManager.fetchParticipant(peerId: peerId, participantId: authorId)
            let waiting = message.map { chatInteraction.messageWait(fetchParticipant, on: $0.id) } ?? withLoomSpinner(fetchParticipant, progress: LoomSpinnerBinding.current, window: context.window)
            guard let waiting else { return }
            _ = targetOrigin.preservingPresentation(waiting).start(next: { rendered in
                guard let rendered = rendered else { return }
                let deliveredOrigin = targetOrigin.restricting(peerId: rendered.peer.id).restricting(peerId: rendered.participant.peerId)
                let presentation = deliveredOrigin.beginPresentation()
                defer { presentation.end() }
                ChatHistoryUIHooks.shared.showChannelParticipantObserved(context, peerId, rendered, analyticsContext: deliveredOrigin, source: morphRegion.map { .region($0) } ?? .automatic)
            })
        } else {
            let authorName = message?.author?.compactDisplayTitle ?? ""
            let groupName = chatInteraction.peer?.compactDisplayTitle ?? ""
            ChatNavigationHooks.shared.showUserTagInfoObserved(context, tag, authorName, groupName, adminBadgeRankType, analyticsContext: origin)
        }
    }
}
