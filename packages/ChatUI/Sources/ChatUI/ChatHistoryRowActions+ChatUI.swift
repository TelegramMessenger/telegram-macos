import AppAnalytics
import ChatCore
import ChatHistoryModel
import ChatModeTypes
import InputDataUI
import LocalAnimations
import LoomApp
import SwiftSignalKit
import Foundation; import PlatformServices
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils

public enum ChatReactionSlot {
    private static var active: StickerFrameSource?

    static func reveal(_ source: StickerFrameSource, using show: (ObjectIdentifier) -> Void) {
        precondition(Thread.isMainThread)
        let previous = active
        active = source
        defer { active = previous }
        show(ObjectIdentifier(source.view))
    }

    public static func source(for slot: ObjectIdentifier) -> StickerFrameSource? {
        guard Thread.isMainThread, let active, ObjectIdentifier(active.view) == slot else { return nil }
        return active
    }
}

extension ChatHistoryRowActions {
    static func resend(_ interaction: ChatInteraction) -> (EngineMessage.Id) -> Void {
        { [weak interaction] id in interaction?.resendFailed(id) }
    }

    static func compactMedia(_ row: ChatHistoryMessageRow, message: EngineRawMessage, sending: Bool = false, isFailed: Bool = false) -> Self {
        compactActions(row, message: message, sending: sending, isFailed: isFailed, checksMessageRestrictions: false)
    }

    static func compactMessage(_ row: ChatHistoryMessageRow, message: EngineRawMessage, sending: Bool = false, isFailed: Bool = false) -> Self {
        compactActions(row, message: message, sending: sending, isFailed: isFailed, checksMessageRestrictions: true)
    }

    private static func compactActions(_ row: ChatHistoryMessageRow, message: EngineRawMessage, sending: Bool, isFailed: Bool, checksMessageRestrictions: Bool) -> Self {
        let interaction = row.chatInteraction
        return Self(
            isSelectable: row.isSelectable,
            sending: sending,
            isFailed: isFailed,
            resendFailed: resend(interaction),
            reply: { [weak interaction] in
                guard let interaction, interaction.presentation.canReplyInRestrictedMode,
                      !checksMessageRestrictions || ChatMessageEligibility.allowsPrivateReply(EngineMessage(message), accountPeerId: interaction.interactionContext.peerId) else { return false }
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
                      !checksMessageRestrictions || !ChatMessageEligibility.hasPrivateNamespace(message.id) || (!sending && !isFailed),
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

    static func openReplyMessage(_ message: EngineRawMessage, interaction chatInteraction: ChatInteraction) {
        ChatHistoryReply.open(EngineMessage(message), interaction: chatInteraction)
    }

    static func share(_ message: EngineRawMessage, interaction: ChatInteraction) {
        let context = interaction.interactionContext
        let origin = interaction.captureAnalyticsContext(sourcePeerId: message.id.peerId)
        origin.withChatPresentation { ChatHistoryUIHooks.showShareMessagesObserved(context, message, analyticsContext: origin) }
    }

    static func authorIsChannel(message: EngineRawMessage, account: Account) -> Bool {
        guard message.isCrosspostFromChannel(account: account) else { return false }
        guard let peer = message.peers[message.id.peerId] as? TelegramChannel else {
            return message.forwardInfo?.source is TelegramChannel
        }
        if case .broadcast = peer.info { return false }
        let sourceReference = message.attributes.lazy.compactMap { $0 as? SourceReferenceMessageAttribute }.first
        return sourceReference.flatMap { message.peers[$0.messageId.peerId] } is TelegramChannel
    }

    static func reactionPermission(for message: EngineRawMessage, interaction: ChatInteraction) -> () -> Bool {
        { [weak interaction] in
            guard let interaction, interaction.mode != .preview, !message.isScheduledMessage,
                  let peer = interaction.peer.flatMap({ $0.id == message.id.peerId ? $0 : nil }) ?? message.peers[message.id.peerId] else { return false }
            return interaction.presentation.canSendReactions(to: peer)
        }
    }

    static func reactionIsEligible(for message: EngineRawMessage, entry: ChatHistoryEntry, isPeerSavedMessages: Bool) -> Bool {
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

    static func reactionMessageAction(for messageId: EngineMessage.Id, interaction chatInteraction: ChatInteraction, canApplyReaction: @escaping () -> Bool) -> (@escaping (EngineRawMessage) -> Void) -> Void {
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
                      !ChatMessageEligibility.isUnsupported(EngineMessage(current)) else { return }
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

    static func serviceReactionIsEligible(_ action: TelegramMediaActionType, flags: EngineMessage.Flags) -> Bool {
        if flags.contains(.ReactionsArePossible) { return true }
        switch action {
        case .unknown, .groupCreated, .channelMigratedFromGroup, .groupMigratedToChannel, .historyCleared, .customText, .botDomainAccessGranted, .botAppAccessGranted, .botSentSecureValues, .phoneNumberRequest, .webViewData, .topicCreated, .attachMenuBotAllowed, .requestedPeer, .giveawayLaunched, .suggestedPostApprovalStatus, .suggestedPostSuccess, .suggestedPostRefund:
            return false
        default:
            return true
        }
    }

    static func performQuickReaction(for message: EngineRawMessage, entry: ChatHistoryEntry, interaction chatInteraction: ChatInteraction) -> Bool {
        guard chatInteraction.mode != .preview,
              reactionIsEligible(for: message, entry: entry, isPeerSavedMessages: chatInteraction.isPeerSavedMessages) else { return false }
        let context = chatInteraction.interactionContext
        let value = ((context as? ReactionsContextProviding)?.reactionSettings ?? .default).quickReaction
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
                context.freezeAlert()
            } else {
                chatAnalyticsReact(reaction, message: EngineMessage(message), isTags: context.peerId == message.id.peerId, via: .click)
                context.reactions.react(messageId, reaction: reaction, values: message.newReactions(with: reaction.toUpdate(), isTags: context.peerId == message.id.peerId))
            }
        }
        return false
    }

    static func shortcutsMenu(for message: EngineRawMessage, interaction chatInteraction: ChatInteraction) -> Signal<PlatformWindow?, NoError> {
        let context = chatInteraction.interactionContext
        guard !context.isFrozen else { return .single(nil) }
        let found: [ChatCustomActionChip]?
        if let contents = chatInteraction.mode.customChatContents {
            found = contents.messageActionChips(message)
        } else {
            found = ChatAgentHooks.messageShortcuts?(context, message)
        }
        guard let found, !found.isEmpty else { return .single(nil) }
        let chips = found.map { chip in
            ChatCustomActionChip(id: chip.id, title: chip.title, icon: chip.icon, iconFileId: chip.iconFileId, style: chip.style, isRunning: chip.isRunning, tap: { view in
                LoomMenuPresenter.closeAll()
                chip.tap(view)
            })
        }
        return .single(ChatActionChipsLoom.popup(chips: chips, context: context))
    }

    static func adminBadgeInteraction(morphRegion: (() -> ModalMorphRegion?)?, context: any AccountContextProtocol, chatInteraction: ChatInteraction, message: EngineRawMessage?, authorId adminBadgeAuthorId: EnginePeer.Id?,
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
                showChannelParticipant(context, peerId, rendered, analyticsContext: deliveredOrigin, source: morphRegion.map { .region($0) } ?? .automatic)
            })
        } else {
            let authorName = message?.author?.compactDisplayTitle ?? ""
            let groupName = chatInteraction.peer?.compactDisplayTitle ?? ""
            ChatNavigationHooks.showUserTagInfoObserved(context, tag, authorName, groupName, adminBadgeRankType, analyticsContext: origin)
        }
    }

    private struct ReactionRequest {
        enum Gesture: String {
            case quick
            case large
            case expanded
        }

        let gesture: Gesture
        let value: UpdateMessageReaction
        let sourceRect: NSRect?
        var isLarge = false
        var sticker: TelegramMediaFile?
    }

    private enum ReactionAction: String {
        case savedTagPremium
        case stickerPremium
        case stars
        case react
        case reactWithoutAnalytics
    }

    static func reactionMenu(for message: EngineRawMessage, entry: ChatHistoryEntry, interaction chatInteraction: ChatInteraction) -> Signal<PlatformWindow?, NoError> {
        guard reactionIsEligible(for: message, entry: entry, isPeerSavedMessages: chatInteraction.isPeerSavedMessages) else { return .single(nil) }
        let reactionPermission = self.reactionPermission(for: message, interaction: chatInteraction)
        guard reactionPermission(), let peer = chatInteraction.presentation.mainPeer else { return .single(nil) }
        let reactionMessageAction = self.reactionMessageAction(for: message.id, interaction: chatInteraction, canApplyReaction: reactionPermission)

        let context = chatInteraction.interactionContext
        let peerId = chatInteraction.peerId
        let isTags = context.peerId == peerId
        let inherited = message.containsSecretMedia ? Analytics.shared.unresolvedContext() : chatInteraction.captureAnalyticsContext(sourcePeerId: message.id.peerId)
        let origin = inherited.restricting(peerId: peer.id)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }

        let openSavedTagsPremium: () -> Void = {
            let origin = Analytics.shared.captureContext(engine: context.engine, peerId: message.id.peerId, inherited: origin)
            let presentation = origin.beginPresentation()
            defer { presentation.end() }
            context.showPremium(.saved_tags, features: true, analyticsContext: origin)
        }

        let settings = peerReactionSettings(peerId: peerId, engine: context.engine)
        let orderedReactions = orderedReactionItems(context: context, isTags: isTags, threadId: chatInteraction.chatLocation.threadId)
        let signal = combineLatest(queue: .mainQueue(), context.reactions.stateValue, settings, orderedReactions) |> take(1)

        let messageReactions = message.effectiveReactions(isTags: isTags)
        let selectedValues = Set((messageReactions ?? []).lazy.filter(\.isSelected).map(\.value))
        let canApplyReaction: (MessageReaction.Reaction) -> Bool = { ($0 != .stars && selectedValues.contains($0)) || reactionPermission() }
        let messageId = message.id
        let applyStarsReaction: (NSRect?) -> Void = { fromRect in
            reactionMessageAction { context.reactions.sendStarsReaction($0.id, count: 1, fromRect: fromRect) }
        }
        let applyReaction: (UpdateMessageReaction, NSRect?, Bool) -> Void = { [weak chatInteraction] value, fromRect, isLarge in
            guard let chatInteraction, isTags || canApplyReaction(value.reaction) else { return }
            _ = (chatInteraction.getMessages([messageId], false) |> take(1) |> deliverOnMainQueue).startStandalone(next: { messages in
                guard let current = messages.first else { return }
                let isRemoving = value.reaction != .stars && current.effectiveReactions(isTags: isTags)?.contains(where: { $0.value == value.reaction && $0.isSelected }) == true
                guard isTags || isRemoving || reactionPermission() else { return }
                let updated = current.newReactions(with: value, isTags: isTags)
                context.reactions.react(messageId, reaction: value.reaction, values: updated, fromRect: fromRect, storeAsRecentlyUsed: true, isLarge: isLarge)
            })
        }

        return origin.preservingPresentation(signal) |> map { builtin, settings, reactions in
            let (available, accessToAll) = resolveReactionList(builtin: builtin, peerAllowed: settings.allowed, reactions: reactions, maxLimit: settings.maxLimit, starsAllowed: settings.starsAllowed, peer: peer, message: message, messageReactions: messageReactions, isTags: isTags, context: context, selected: selectedValues)
            guard !available.isEmpty else { return nil }

            let compact = LoomSkinHost.token("messageMenuLayout", screen: "chat.message.menu") == 1
            let menuInput: Value = .record(["tags": .bool(isTags), "premium": .bool(context.isPremium)])
            guard case let .record(menu)? = reactionPalette.format(menuInput) else { return nil }

            let width = compact ? 269 : ContextAddReactionsListView.width(for: available.count, maxCount: 7, allowToAll: accessToAll) + 20
            let aboveText = menu["tagHint"]?.asString.map { ContextAddReactionsListView.premiumHint($0, width: width, compact: compact, openPremium: openSavedTagsPremium) }
            let rect = NSMakeRect(0, 0, width, 60 + (aboveText.map { $0.frame.height + (compact ? 5 : 4) } ?? 0))
            let recentCustomIds = reactions.compactMap { item -> Value? in
                guard case let .custom(file) = item.content else { return nil }
                return reactionMediaId(file.fileId)
            }
            let submit: (ReactionRequest) -> Void = { request in
                let reaction = request.value.reaction
                guard (request.gesture != .large && isTags) || canApplyReaction(reaction) else { return }
                let custom = if case .custom = reaction { true } else { false }
                let facts: Value = .record([
                    "source": .string(request.gesture.rawValue), "tags": .bool(isTags), "premium": .bool(context.isPremium),
                    "selected": .bool(selectedValues.contains(reaction)), "custom": .bool(custom), "stars": .bool(reaction == .stars),
                    "premiumEmoji": .bool(request.sticker?.isPremiumEmoji == true),
                    "stickerId": request.sticker.map { reactionMediaId($0.fileId) } ?? .null, "recent": .list(recentCustomIds)
                ])
                guard let result = reactionPresentation("action", [facts])?.asString, let action = ReactionAction(rawValue: result) else { return }
                switch action {
                case .savedTagPremium:
                    openSavedTagsPremium()
                case .stickerPremium:
                    guard let text = reactionPalette.format(.string("premiumSticker"))?.asString else { return }
                    LoomAppUI.toast(text, for: context.window, callback: { _ in
                        context.showPremium(.premium_stickers)
                    })
                case .stars:
                    chatAnalyticsReact(reaction, message: EngineMessage(message), isTags: isTags, via: .rightClick)
                    applyStarsReaction(request.sourceRect)
                case .react, .reactWithoutAnalytics:
                    if action == .react {
                        chatAnalyticsReact(reaction, message: EngineMessage(message), isTags: isTags, via: .rightClick)
                    }
                    applyReaction(request.value, request.sourceRect, request.isLarge)
                }
            }
            let revealHandlers = accessToAll ? makeRevealHandlers(context: context, message: message, isTags: isTags, reactions: reactions, messageReactions: messageReactions ?? [], submit: submit) : nil
            let allowLarge = menu["allowLarge"]?.isTruthy == true
            let page = ContextAddReactionsListView.make(frame: rect, context: context, list: available, add: { value, _, fromRect in
                submit(.init(gesture: .quick, value: value.toUpdate(), sourceRect: fromRect))
            }, addLarge: allowLarge ? { value, fromRect in
                submit(.init(gesture: .large, value: value.toUpdate(), sourceRect: fromRect, isLarge: true))
            } : nil, canSendReactions: reactionPermission, revealReactions: revealHandlers?.reveal, prepareReveal: revealHandlers?.prepare, aboveText: aboveText, message: EngineMessage(message)), view = page.platformView!
            let panel = Hosts.current.popupPanel(rect, holding: page)
            view.autoresizingMask = [.width, .height]
            panel.contentHost?.attachSlot(view, below: nil)
            return panel
        }
    }

    private static func peerReactionSettings(peerId: EnginePeer.Id, engine: TelegramEngine) -> Signal<(allowed: PeerAllowedReactions?, maxLimit: Int32?, starsAllowed: Bool?), NoError> {
        engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.CachedData(id: peerId)) |> map { cachedData in
            if let group = cachedData as? CachedGroupData {
                let settings = group.reactionSettings.knownValue
                return (settings?.allowedReactions, nil, settings?.starsAllowed)
            }
            if let channel = cachedData as? CachedChannelData {
                let settings = channel.reactionSettings.knownValue
                return (settings?.allowedReactions, settings?.maxReactionCount, settings?.starsAllowed)
            }
            return (nil, nil, nil)
        } |> take(1)
    }

    private static let reactionPalette = ChatPresentationDocument("chat.history.reaction-palette", bundle: .module)

    private static func reactionPresentation(_ handler: String, _ arguments: [Value]) -> Value? {
        reactionPalette.value(handler, arguments, slot: "output")
    }

    private static func reactionRecord(_ reaction: MessageReaction.Reaction, source: String, index: Int) -> LoomRecord {
        let fields: (kind: String, key: String, value: Value)
        switch reaction {
        case let .builtin(emoji): fields = ("builtin", "b" + emoji, .string(emoji))
        case let .custom(id): fields = ("custom", "c\(id)", .int(Int(id)))
        case .stars: fields = ("stars", "s", .null)
        }
        return LoomRecord(["kind": .string(fields.kind), "key": .string(fields.key), "value": fields.value,
                           "display": .string(reaction.string), "source": .string(source), "index": .int(index)])
    }

    private static func recentReaction(_ item: RecentReactionItem) -> MessageReaction.Reaction {
        switch item.content {
        case let .builtin(emoji): return .builtin(emoji)
        case let .custom(file): return .custom(file.fileId.id)
        case .stars: return .stars
        }
    }

    private static func reactionRecords(_ values: [MessageReaction.Reaction], source: String) -> Value {
        .list(values.enumerated().map { .record(reactionRecord($0.element, source: source, index: $0.offset)) })
    }

    private static func pick<T>(_ values: [T], at plan: Value?) -> [T] {
        plan?.asList?.compactMap { value in
            guard let index = value.asInt, values.indices.contains(index) else { return nil }
            return values[index]
        } ?? []
    }

    private static func orderedReactionItems(context: any AccountContextProtocol, isTags: Bool, threadId: Int64?) -> Signal<[RecentReactionItem], NoError> {
        let base: Signal<[RecentReactionItem], NoError> = context.reactions.emojiCollections(count: 100) |> map { view in
            let defaults = Reactions.recentItems(view.lists.first { $0.0 == Namespaces.OrderedItemList.CloudDefaultTagReactions })
            let top = Reactions.recentItems(view.lists.first { $0.0 == Namespaces.OrderedItemList.CloudTopReactions })
            let allItems = defaults + top
            let allRecords = allItems.enumerated().map { Value.record(reactionRecord(recentReaction($0.element), source: "recent", index: $0.offset)) }
            let raw: Value = .record(["tags": .bool(isTags), "premium": .bool(context.isPremium),
                                       "defaults": .list(Array(allRecords.prefix(defaults.count))), "top": .list(Array(allRecords.dropFirst(defaults.count)))])
            return pick(allItems, at: reactionPresentation("defaults", [raw]))
        }
        guard isTags else { return base }
        return base |> mapToSignal { defaults in
            context.engine.data.get(TelegramEngine.EngineData.Item.Messages.SavedMessageTagStats(peerId: context.peerId, threadId: threadId))
            |> mapToSignal { stats in
                let entries = Array(stats)
                let records: [Value] = entries.enumerated().map { index, entry in
                    var record = reactionRecord(entry.key, source: "used", index: index)
                    record["count"] = .int(Int(entry.value))
                    return .record(record)
                }
                let used = pick(entries, at: reactionPresentation("order", [.list(records)])).map(\.key)
                let fileIds = used.compactMap { reaction -> Int64? in
                    if case let .custom(fileId) = reaction { return fileId }
                    return nil
                }
                return EmojiFrames.files(for: context.engine).load(fileIds: fileIds) |> map { files in
                    let result: [RecentReactionItem] = used.compactMap { reaction in
                        switch reaction {
                        case let .builtin(emoji): return RecentReactionItem(.builtin(emoji))
                        case let .custom(fileId): return files[fileId].map { RecentReactionItem(.custom(.init($0))) }
                        case .stars: return nil
                        }
                    }
                    let usedKeys = result.map { reactionRecord(recentReaction($0), source: "used", index: 0)["key"] ?? .null }
                    let defaultRecords = reactionRecords(defaults.map(recentReaction), source: "recent")
                    return result + pick(defaults, at: reactionPresentation("merge", [.list(usedKeys), defaultRecords]))
                }
            }
        }
    }

    private static func contextBuiltin(_ item: AvailableReactions.Reaction, selected: Set<MessageReaction.Reaction>) -> ContextReaction {
        .builtin(value: item.value, staticFile: item.staticIcon._parse(), selectFile: item.selectAnimation._parse(), appearFile: item.appearAnimation._parse(), isSelected: selected.contains(item.value))
    }

    private static func resolveReactionList(builtin: AvailableReactions?, peerAllowed: PeerAllowedReactions?, reactions: [RecentReactionItem], maxLimit: Int32?, starsAllowed: Bool?, peer: EngineRawPeer, message: EngineRawMessage, messageReactions: [MessageReaction]?, isTags: Bool, context: any AccountContextProtocol, selected: Set<MessageReaction.Reaction>) -> ([ContextReaction], Bool) {
        let enabled = builtin?.enabled ?? []
        let (allowedKind, allowed): (Value, [MessageReaction.Reaction]) = switch peerAllowed {
        case .all?: (.string("all"), [])
        case let .limited(reactions)?: (.string("limited"), reactions)
        case .empty?: (.string("empty"), [])
        case nil: (.null, [])
        }
        let uniqueLimit = maxLimit.map(Int.init) ?? (context.appConfiguration.data?["reactions_uniq_max"] as? Double).map(Int.init)
        let raw: Value = .record([
            "tags": .bool(isTags), "channel": .bool(peer.isChannel), "premium": .bool(context.isPremium), "catalog": .bool(builtin != nil),
            "stars": .bool(starsAllowed == true), "allowedKind": allowedKind, "limit": uniqueLimit.map(Value.int) ?? .null,
            "enabled": .list(enabled.enumerated().map { index, item in
                .record(reactionRecord(item.value, source: "enabled", index: index).merging(["premium": .bool(item.isPremium)]))
            }), "recent": reactionRecords(reactions.map(recentReaction), source: "recent"),
            "allowed": reactionRecords(allowed, source: "allowed"), "onMessage": messageReactions.map { reactionRecords($0.map(\.value), source: "message") } ?? .null,
        ])
        guard case let .record(plan)? = reactionPresentation("palette", [raw]) else { return ([], false) }
        let available: [ContextReaction] = (plan["choices"]?.asList ?? []).compactMap { entry in
            guard case let .record(choice) = entry, let source = choice["source"]?.asString else { return nil }
            switch source {
            case "enabled":
                guard let index = choice["index"]?.asInt, enabled.indices.contains(index) else { return nil }
                return contextBuiltin(enabled[index], selected: selected)
            case "recent":
                guard let index = choice["index"]?.asInt, reactions.indices.contains(index), case let .custom(file) = reactions[index].content else { return nil }
                let reaction = MessageReaction.Reaction.custom(file.fileId.id)
                return .custom(value: reaction, fileId: file.fileId.id, file._parse(), isSelected: selected.contains(reaction))
            case "allowed", "message":
                guard let id = choice["value"]?.asInt else { return nil }
                let fileId = Int64(id)
                let reaction = MessageReaction.Reaction.custom(fileId)
                let mediaId = EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: fileId)
                let file = source == "message" ? message.associatedMedia[mediaId] as? TelegramMediaFile : nil
                return .custom(value: reaction, fileId: fileId, file, isSelected: selected.contains(reaction))
            case "stars":
                return .stars(file: LocalAnimatedSticker.premium_reaction_6.file, isSelected: selected.contains(.stars))
            default:
                return nil
            }
        }
        return (available, plan["more"]?.isTruthy == true)
    }

    private static func reactionMediaId(_ id: EngineMedia.Id) -> Value {
        .list([.int(Int(id.namespace)), .int(Int(id.id))])
    }

    private static func makeRevealHandlers(context: any AccountContextProtocol, message: EngineRawMessage, isTags: Bool, reactions: [RecentReactionItem], messageReactions: [MessageReaction], submit: @escaping (ReactionRequest) -> Void) -> (prepare: () -> Void, reveal: (StickerFrameSource) -> Void)? {
        let records: [Value] = messageReactions.enumerated().map { index, reaction in
            var record = reactionRecord(reaction.value, source: "message", index: index)
            record["selected"] = .bool(reaction.isSelected)
            return .record(record)
        }
        let facts: Value = .record(["tags": .bool(isTags), "reactions": .list(records)])
        guard case let .record(picker)? = reactionPresentation("picker", [facts]) else { return nil }
        let selectedItems: [ChatHistoryEmojiSelectedItem] = pick(messageReactions, at: picker["selected"]).compactMap { reaction in
            switch reaction.value {
            case let .builtin(emoji): return .init(source: .builtin(emoji), type: .transparent)
            case let .custom(fileId): return .init(source: .custom(fileId), type: .transparent)
            case .stars: return nil
            }
        }
        let orderedTagItems = picker["usesSavedTagDefaults"]?.isTruthy == true ? reactions : nil
        let allowLarge = picker["allowLarge"]?.isTruthy == true
        var preparedWindow: ((ObjectIdentifier) -> Void)?
        let prepareWindow: () -> (ObjectIdentifier) -> Void = {
            if let preparedWindow { return preparedWindow }
            let react: (StickerPackItem, NSRect?, Bool) -> Void = { sticker, fromRect, isLarge in
                let parsedFile = sticker.file._parse()
                let value: UpdateMessageReaction = parsedFile.stickerText.map { .builtin($0) } ?? .custom(fileId: parsedFile.fileId.id, file: parsedFile)
                submit(.init(gesture: .expanded, value: value, sourceRect: fromRect, isLarge: isLarge, sticker: parsedFile))
            }
            let window = ChatHistoryUIHooks.makeReactionsWindow(context, message.id.peerId, selectedItems, .reactions(orderedTagItems), { react($0, $1, false) }, allowLarge ? { react($0, $1, true) } : nil)
            preparedWindow = window
            return window
        }
        return (prepare: { _ = prepareWindow() }, reveal: { source in
            let show = prepareWindow()
            preparedWindow = nil
            ChatReactionSlot.reveal(source, using: show)
        })
    }
}
